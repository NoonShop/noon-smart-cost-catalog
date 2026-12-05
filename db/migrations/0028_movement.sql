-- =====================================================================
-- Noon Smart Cost Catalog — 0028: each product's movement — growth and stagnation (owner rules 2026-12-01)
--
-- Rules: project doc 06-growth-and-stagnation-rules.md (the owner's ChatGPT summary + what was agreed in chat).
--   * Growth: units sold in the last 30 days vs the 30 days before (Noon's sales report, gross units).
--   * Stagnation: only with stock on Noon now AND a recorded inbound transfer (Odoo: showroom → Noon Shop Store);
--     zero stock is never stagnant; under 90 days since the last inbound the most is "mild".
-- Inbound transfers are read from Odoo by the engine (read-only) into odoo_noon_transfers; nothing is deleted.
-- The result is kept per product in product_movement and refreshed after every sync.
-- =====================================================================

-- ---------------------------------------------------------------------------- transfers read from Odoo
create table public.odoo_noon_transfers (
  move_id          bigint primary key,                 -- Odoo stock.move id
  picking_id       bigint,
  picking_name     text,
  direction        text not null check (direction in ('in', 'out')),  -- in = showroom → Noon, out = Noon → showroom
  done_at          timestamptz not null,
  odoo_product_id  bigint,
  barcode          text,                               -- the product's barcode in Odoo (= products.barcode)
  product_name     text,
  qty              numeric(14,3),                      -- done quantity (Odoo unit of the line)
  uom              text,
  read_at          timestamptz not null default now()
);
create index odoo_noon_transfers_bc_idx on public.odoo_noon_transfers (btrim(barcode), direction, done_at desc);

alter table public.odoo_noon_transfers enable row level security;
create policy members_read on public.odoo_noon_transfers for select to authenticated
  using ((select app_private.is_active_member()));
revoke all on public.odoo_noon_transfers from anon, authenticated;
grant select on public.odoo_noon_transfers to authenticated;

create or replace function public.apply_odoo_noon_transfers(p_rows jsonb)
returns integer language plpgsql security definer set search_path = public, app_private as $$
declare n int;
begin
  perform app_private.require_system();
  insert into public.odoo_noon_transfers as t (move_id, picking_id, picking_name, direction, done_at, odoo_product_id,
                                               barcode, product_name, qty, uom)
  select (r->>'move_id')::bigint, (r->>'picking_id')::bigint, r->>'picking_name', r->>'direction',
         (r->>'done_at')::timestamptz, (r->>'odoo_product_id')::bigint, nullif(btrim(r->>'barcode'), ''),
         r->>'product_name', (r->>'qty')::numeric, r->>'uom'
    from jsonb_array_elements(coalesce(p_rows, '[]')) r
   where r->>'move_id' is not null and r->>'done_at' is not null and r->>'direction' in ('in', 'out')
  on conflict (move_id) do update set picking_name = excluded.picking_name, done_at = excluded.done_at,
    barcode = excluded.barcode, product_name = excluded.product_name, qty = excluded.qty, uom = excluded.uom,
    read_at = now();
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.apply_odoo_noon_transfers(jsonb) from public, anon, authenticated;

-- ---------------------------------------------------------------------------- each product's movement
create table public.product_movement (
  product_id       bigint primary key references public.products (id),
  ref_day          date,               -- last day of Noon's sales report used
  units_30         integer,
  units_prev_30    integer,
  growth_pct       numeric(10,2),      -- (last 30 − previous 30) / previous 30 × 100
  growth_status    text,
  usual_monthly    numeric(10,2),      -- the product's own monthly average before the last 60 days
  below_usual      boolean,
  not_live_days    integer,            -- days of the last 30 the product was not live on Noon (since tracking began)
  stock_qty        integer,
  last_in_day      date,               -- last inbound transfer showroom → Noon Shop Store
  last_in_qty      numeric(14,3),
  last_out_day     date,               -- last transfer back from Noon to the showroom
  days_since_in    integer,
  sold_since_in    integer,
  sales_partial    boolean,            -- the last inbound is older than the sales history we have
  daily_rate       numeric(10,3),
  cover_days       numeric(10,1),      -- current stock ÷ daily rate since the last inbound
  last_sale_day    date,
  days_no_sale     integer,
  resumed          boolean,            -- sold again after 30+ days without a sale
  stag_status      text,
  action           text,
  computed_at      timestamptz not null default now()
);
create index product_movement_growth_idx on public.product_movement (growth_status);
create index product_movement_stag_idx on public.product_movement (stag_status);

alter table public.product_movement enable row level security;
create policy members_read on public.product_movement for select to authenticated
  using ((select app_private.is_active_member()));
revoke all on public.product_movement from anon, authenticated;
grant select on public.product_movement to authenticated;

-- labels shown on the screens (one place)
create or replace function app_private.movement_label(p_kind text, p_code text)
returns text language sql immutable as $$
  select case p_kind
    when 'growth' then case p_code
      when 'strong_growth' then 'نمو قوي' when 'growth' then 'نمو' when 'stable' then 'مستقر'
      when 'unstable' then 'غير مستقر' when 'decline' then 'تراجع' when 'strong_decline' then 'تراجع قوي'
      when 'started' then 'بدأ يبيع' when 'resumed' then 'باع بعد توقف' when 'stopped' then 'وقف بيع'
      when 'out_of_stock' then 'نفد المخزون' when 'no_sales' then 'مافيش مبيعات' end
    else case p_code
      when 'good' then 'حركة جيدة' when 'mild' then 'ركود بسيط' when 'medium' then 'ركود متوسط'
      when 'high' then 'ركود عالي' when 'resumed' then 'باع بعد توقف' when 'recent' then 'وارد حديثًا'
      when 'no_stock' then 'مافيش مخزون' when 'no_transfer' then 'مايتحكمش عليه' when 'no_barcode' then 'مايتحكمش عليه' end
  end
$$;

-- v_track = first day the daily "on Noon" check ran (before it, live / not live is unknown → not counted);
-- usual = the product's own monthly average over the months before the last 60 days (up to 4 months)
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
  tin as (
    select btrim(barcode) as bc, max(done_at at time zone 'Asia/Riyadh')::date as last_in
      from public.odoo_noon_transfers where direction = 'in' and barcode is not null group by 1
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
      left join tin on tin.bc = p.bc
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
    select b.id, sum(o.qty) as qty
      from base b join public.odoo_noon_transfers o
        on o.direction = 'in' and btrim(o.barcode) = b.bc and (o.done_at at time zone 'Asia/Riyadh')::date = b.last_in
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

-- the engine refreshes it after each sync / transfers read
create or replace function public.refresh_movement()
returns integer language plpgsql security definer set search_path = public, app_private as $$
begin
  perform app_private.require_system();
  return app_private.refresh_movement();
end $$;
revoke all on function public.refresh_movement() from public, anon, authenticated;

-- one product's movement for its page: numbers + labels + its transfers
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
                                                               'qty', t.qty, 'uom', t.uom) order by t.done_at desc), '[]')
                    from (select * from public.odoo_noon_transfers o where v_bc is not null and btrim(o.barcode) = v_bc
                          order by o.done_at desc limit 20) t));
end $$;
revoke all on function public.product_movement(text) from public, anon;
grant execute on function public.product_movement(text) to authenticated;

-- counts per status (reports / dashboard)
create or replace function public.movement_summary()
returns jsonb language sql stable security invoker set search_path = public, app_private as $$
  select jsonb_build_object(
    'growth', (select coalesce(jsonb_object_agg(growth_status, n), '{}') from
                (select growth_status, count(*) n from public.product_movement group by 1) g),
    'stagnation', (select coalesce(jsonb_object_agg(stag_status, n), '{}') from
                    (select stag_status, count(*) n from public.product_movement group by 1) s),
    'below_usual', (select count(*) from public.product_movement where below_usual),
    'ref_day', (select max(ref_day) from public.product_movement),
    'transfers_last', (select max(done_at) from public.odoo_noon_transfers))
$$;
revoke all on function public.movement_summary() from public, anon;
grant execute on function public.movement_summary() to authenticated;
