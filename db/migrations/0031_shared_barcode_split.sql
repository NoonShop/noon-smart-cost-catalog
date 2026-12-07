-- =====================================================================
-- Noon Smart Cost Catalog — 0031: inbound transfers split between SKUs that share a barcode (owner rule 2026-12-07)
--
-- Goods sent showroom → Noon Shop Store under one barcode are shared by every Noon SKU with that barcode.
-- Before: each SKU counted the whole transfer. Now each SKU gets a share in proportion to its own Noon sales
-- in the 90 days before the transfer day (gross units). If none of them sold in those 90 days, the transfer is
-- split equally. A SKU that sold nothing while its siblings sold gets no share of that transfer, so it is judged
-- by an older transfer it did share in (or "مايتحكمش عليه" when there is none).
-- One barcode = one SKU: nothing changes.
-- =====================================================================

-- per product and transfer day: the whole inbound quantity of its barcode and the product's share of it
create or replace function app_private.inbound_shares(p_bc text default null)
returns table (product_id bigint, day date, total_qty numeric, share_qty numeric, sold_90 integer)
language sql stable security definer set search_path = public, app_private as $$
  with t as (
    select btrim(barcode) as bc, (done_at at time zone 'Asia/Riyadh')::date as day, sum(qty) as qty
      from public.odoo_noon_transfers where direction = 'in' and nullif(btrim(barcode), '') is not null
       and (p_bc is null or btrim(barcode) = p_bc)
     group by 1, 2
  ),
  g as (
    select t.bc, t.day, t.qty, p.id,
           coalesce((select sum(x.gross_units) from public.noon_daily_sales x
                      where upper(x.sku) = upper(p.sku) and x.day >= t.day - 90 and x.day < t.day), 0)::int as sold
      from t join public.products p on nullif(btrim(p.barcode), '') = t.bc
  ),
  w as (
    select g.*, sum(g.sold) over (partition by g.bc, g.day) as group_sold, count(*) over (partition by g.bc, g.day) as n
      from g
  )
  select id, day, qty,
         case when n = 1 then qty
              when group_sold > 0 then case when sold > 0 then greatest(round(qty * sold / group_sold), 1) else 0 end
              else round(qty / n, 1) end,
         sold
    from w
$$;
revoke all on function app_private.inbound_shares(text) from public, anon, authenticated;

create or replace function app_private.refresh_movement()
returns integer language plpgsql security definer set search_path = public, app_private as $$
declare v_ref date; v_start date; v_stock_day date; v_track date; n int;
begin
  select max(day), min(day) into v_ref, v_start from public.noon_daily_sales;
  select max(day) into v_stock_day from public.noon_daily_stock;
  select min(started_at)::date into v_track from public.noon_sync_runs
   where trigger <> 'backfill' and counts ? 'listing' and not (counts->'listing' ? 'error');

  insert into public.product_movement as t (product_id, ref_day, units_30, units_prev_30, growth_pct, growth_status,
      usual_monthly, below_usual, not_live_days, stock_qty, last_in_day, last_in_qty, last_out_day, days_since_in,
      sold_since_in, sales_partial, daily_rate, cover_days, last_sale_day, days_no_sale, resumed, stag_status, action,
      computed_at)
  with p as (
    select id, upper(sku) as k, nullif(btrim(barcode), '') as bc from public.products
  ),
  s as (
    select upper(x.sku) as k,
           coalesce(sum(x.gross_units) filter (where x.day > v_ref - 30), 0)::int as u30,
           coalesce(sum(x.gross_units) filter (where x.day <= v_ref - 30 and x.day > v_ref - 60), 0)::int as up30,
           coalesce(sum(x.gross_units) filter (where x.day <= v_ref - 60 and x.day > v_ref - 180), 0)::int as uhist,
           max(x.day) filter (where x.gross_units > 0) as last_sale,
           min(x.day) filter (where x.gross_units > 0 and x.day > v_ref - 30) as first_recent
      from public.noon_daily_sales x
     group by 1
  ),
  st as (
    select upper(sku) as k, sum(qty)::int as qty from public.noon_daily_stock where day = v_stock_day group by 1
  ),
  sh as materialized (
    -- each product's own share of the inbound transfers (split between SKUs that share a barcode)
    select * from app_private.inbound_shares()
  ),
  tin as (
    select product_id, max(day) as last_in from sh where share_qty > 0 group by 1
  ),
  tout as (
    select btrim(barcode) as bc, max(done_at at time zone 'Asia/Riyadh')::date as last_out
      from public.odoo_noon_transfers where direction = 'out' and barcode is not null group by 1
  ),
  ls as (
    select distinct on (upper(l.sku)) upper(l.sku) as k,
           case when l.error is not null then 'false' else l.live::text end as v
      from public.noon_listing_status l where l.sku is not null
     order by upper(l.sku), l.checked_at desc nulls last
  ),
  lc as (select upper(sku) as k, day, id, old_value from public.noon_product_changes where field = 'live'),
  base as (
    select p.id, p.k, p.bc,
           coalesce(s.u30, 0) as u30, coalesce(s.up30, 0) as up30, coalesce(s.uhist, 0) as uhist,
           s.last_sale, s.first_recent,
           case when v_stock_day is null then null else coalesce(st.qty, 0) end as stock,
           tin.last_in, tout.last_out, ls.v as cur_live,
           case when v_ref - 60 - greatest(v_start, v_ref - 179) + 1 >= 30
                then coalesce(s.uhist, 0) / ((v_ref - 60 - greatest(v_start, v_ref - 179) + 1) / 30.0) end as usual
      from p
      left join s on s.k = p.k
      left join st on st.k = p.k
      left join tin on tin.product_id = p.id
      left join tout on tout.bc = p.bc
      left join ls on ls.k = p.k
  ),
  sl as (
    select b.id,
           sum(x.gross_units) filter (where x.day >= b.last_in and x.day <= v_ref) as sold_in,
           max(x.day) filter (where x.day < b.first_recent) as prev_sale
      from base b
      join public.noon_daily_sales x on upper(x.sku) = b.k and x.gross_units > 0
     group by b.id
  ),
  inq as (
    select b.id, sum(a.share_qty) as qty
      from base b join sh a on a.product_id = b.id and a.day = b.last_in
     group by b.id
  ),
  calc as (
    select b.*, inq.qty as last_in_qty, sl.prev_sale,
           b.first_recent is not null and sl.prev_sale is not null and b.first_recent - sl.prev_sale > 30 as resumed,
           case when b.up30 > 0 then round((b.u30 - b.up30) * 100.0 / b.up30, 2) end as pct,
           v_ref - b.last_in as days_in,
           case when b.last_in is not null then coalesce(sl.sold_in, 0) end as sold_in,
           b.last_in < v_start as partial,
           v_ref - b.last_sale as no_sale,
           case when v_track is null then 0
                when b.cur_live is distinct from 'false' and not exists (select 1 from lc where lc.k = b.k) then 0
                else (select count(*) from generate_series(greatest(v_ref - 29, v_track), v_ref, interval '1 day') g(d)
                       where coalesce((select lc.old_value from lc where lc.k = b.k and lc.day > g.d::date
                                        order by lc.day, lc.id limit 1), b.cur_live) = 'false')::int
           end as not_live
      from base b
      left join sl on sl.id = b.id
      left join inq on inq.id = b.id
  ),
  calc2 as (
    select c.*,
           case when c.sold_in is not null then
             round(c.sold_in::numeric / greatest(v_ref - greatest(c.last_in, v_start) + 1, 1), 3) end as rate
      from calc c
  ),
  res as (
    select c.*,
           case when c.rate > 0 then round(c.stock / c.rate, 1) end as cover,
           case
             when c.stock = 0 and c.u30 + c.up30 > 0 and (c.u30 < c.up30 or c.u30 = 0) then 'out_of_stock'
             when c.u30 = 0 and c.up30 = 0 then 'no_sales'
             when c.resumed then 'resumed'
             when c.up30 = 0 then 'started'
             when c.u30 = 0 then 'stopped'
             when c.pct >= 50 then 'strong_growth'
             when c.pct >= 15 then 'growth'
             when c.pct >= 5 then 'stable'
             when c.pct >= 0 then 'unstable'
             when c.pct >= -50 then 'decline'
             else 'strong_decline'
           end as growth,
           c.usual is not null and (c.u30 + c.up30) / 2.0 < c.usual as below
      from calc2 c
  ),
  stag as (
    select r.*,
           case
             when r.stock is null or r.stock = 0 then 'no_stock'
             when r.bc is null then 'no_barcode'
             when r.last_in is null then 'no_transfer'
             when r.days_in >= 90 then case
               when r.sold_in = 0 then 'high'
               when r.no_sale > 60 then 'high'
               when r.no_sale >= 30 then 'medium'
               when r.resumed then 'resumed'
               when r.cover <= 60 then 'good'
               else 'mild' end
             else case
               when r.sold_in = 0 and r.days_in >= 30 then 'mild'
               when r.sold_in = 0 then 'recent'
               when r.no_sale >= 30 then 'mild'
               when r.resumed then 'resumed'
               when r.cover <= 60 then 'good'
               else 'mild' end
           end as stag
      from res r
  )
  select x.id, v_ref, x.u30, x.up30, x.pct, x.growth, round(x.usual, 2), x.below, x.not_live, x.stock, x.last_in,
         x.last_in_qty, x.last_out, x.days_in, x.sold_in, x.partial, x.rate, x.cover, x.last_sale, x.no_sale, x.resumed,
         x.stag,
         case x.stag
           when 'high' then 'راجع السعر أو اعمل عرض، وماتوردش تاني'
           when 'medium' then 'راجع السعر والـ Buy Box'
           when 'mild' then 'تابعه'
           when 'resumed' then 'تابعه'
           when 'good' then 'كمّل'
           when 'no_stock' then 'راجع التوريد'
           when 'recent' then 'استنى — وارد حديثًا'
           when 'no_barcode' then 'ضيف الباركود عشان يتربط بتحويلات Odoo'
           else 'مفيش تحويل متسجل — مايتحكمش عليه' end,
         now()
    from stag x
  on conflict (product_id) do update set ref_day = excluded.ref_day, units_30 = excluded.units_30,
    units_prev_30 = excluded.units_prev_30, growth_pct = excluded.growth_pct, growth_status = excluded.growth_status,
    usual_monthly = excluded.usual_monthly, below_usual = excluded.below_usual, not_live_days = excluded.not_live_days,
    stock_qty = excluded.stock_qty, last_in_day = excluded.last_in_day, last_in_qty = excluded.last_in_qty,
    last_out_day = excluded.last_out_day, days_since_in = excluded.days_since_in, sold_since_in = excluded.sold_since_in,
    sales_partial = excluded.sales_partial, daily_rate = excluded.daily_rate, cover_days = excluded.cover_days,
    last_sale_day = excluded.last_sale_day, days_no_sale = excluded.days_no_sale, resumed = excluded.resumed,
    stag_status = excluded.stag_status, action = excluded.action, computed_at = excluded.computed_at;
  get diagnostics n = row_count;
  return n;
end $$;

create or replace function public.product_movement(p_sku text)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_id bigint; v_bc text; j jsonb;
begin
  if not app_private.is_active_member() then raise exception 'غير مصرح' using errcode = '42501'; end if;
  select id, nullif(btrim(barcode), '') into v_id, v_bc from public.products where sku = p_sku;
  if v_id is null then return null; end if;
  select to_jsonb(m) || jsonb_build_object(
           'growth_label', app_private.movement_label('growth', m.growth_status),
           'stag_label', app_private.movement_label('stag', m.stag_status))
    into j from public.product_movement m where m.product_id = v_id;
  return coalesce(j, '{}'::jsonb) || jsonb_build_object(
    'barcode', v_bc,
    'same_barcode_skus', (select coalesce(jsonb_agg(p.sku order by p.sku), '[]') from public.products p
                           where v_bc is not null and btrim(p.barcode) = v_bc and p.id <> v_id),
    'transfers', (select coalesce(jsonb_agg(jsonb_build_object('day', (t.done_at at time zone 'Asia/Riyadh')::date,
                                                               'direction', t.direction, 'picking', t.picking_name,
                                                               'qty', t.qty, 'uom', t.uom,
                                                               'my_qty', case when t.direction = 'in' then sh.share_qty end)
                                                     order by t.done_at desc), '[]')
                    from (select * from public.odoo_noon_transfers o where v_bc is not null and btrim(o.barcode) = v_bc
                          order by o.done_at desc limit 20) t
                    left join (select a.day, a.share_qty from app_private.inbound_shares(v_bc) a where a.product_id = v_id) sh
                      on sh.day = (t.done_at at time zone 'Asia/Riyadh')::date));
end $$;
revoke all on function public.product_movement(text) from public, anon;
grant execute on function public.product_movement(text) to authenticated;

-- recompute now with the new rule
select app_private.refresh_movement();
