-- Noon Smart Cost Catalog — 0125: the restock list on the owner's rule (2026-12-26)
--
-- How much to order, per product, in PIECES (Noon's stock is counted in pieces, Noon's sales in codes: a code of
-- 2 pieces sold once = 2 pieces):
--   1. the daily speed comes from the latest stretch of 30-day blocks (ending on the last day of Noon's sales
--      report) in which the product was in stock EVERY day and sold:
--        step 1  the last 30 days                                   → speed × 60
--        step 2  2 blocks in a row  (days 1–60, else 31–90)         → speed × 60
--        step 3  3 blocks in a row within the last 180 days         → speed × 60
--        step 4  3 blocks in a row further back                     → speed × 30
--      none → «مفيش بيانات كفاية» (the owner decides).
--      In stock on a day = Noon's stock snapshot that day > 0. For the days with no snapshot (the history has a gap),
--      a day counts as out of stock when Noon's report shows people on the page, no sale and no Buy Box for us.
--   2. the showroom keeps what it needs for 60 days (its Odoo point-of-sale speed over the last 30 days × 60);
--      only what it has above that goes to Noon; when it has less, the missing pieces are added to the order.
--   3. order from the supplier = Noon's need − Noon's stock − sent lately and not in Noon's stock yet
--      − the showroom's spare − open purchase orders, + the showroom's shortfall.
--   The list shows what ran out on Noon or lasts no more than the products check's «قرب يخلص» days (check_rules
--   low_days). The old settings (lead time, cover min/max, the second transit box) are gone; one stays: the days
--   goods sent to Noon take to show in Noon's stock.
-- Also: the products check's «يكفي كام يوم» now divides the stock (pieces) by the speed in pieces.

-- ------------------------------------------------------------------ the showroom's sales, from Odoo (read-only)
create table if not exists public.odoo_showroom_sales (
  barcode  text primary key,
  qty      numeric(14,3) not null,           -- pieces sold to customers from the showroom in the window (returns taken off)
  days     integer not null,                 -- the window (30)
  read_at  timestamptz not null default now()
);
alter table public.odoo_showroom_sales enable row level security;
do $$ begin
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'odoo_showroom_sales' and policyname = 'members_read') then
    create policy members_read on public.odoo_showroom_sales for select to authenticated using ((select app_private.is_active_member()));
  end if;
end $$;
revoke all on public.odoo_showroom_sales from anon, authenticated;
grant select on public.odoo_showroom_sales to authenticated;

create or replace function public.apply_odoo_showroom_sales(p_rows jsonb, p_days integer)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare n int;
begin
  perform app_private.require_system();
  delete from public.odoo_showroom_sales;
  insert into public.odoo_showroom_sales (barcode, qty, days)
  select btrim(r->>'barcode'), greatest(sum((r->>'qty')::numeric), 0), p_days
    from jsonb_array_elements(coalesce(p_rows, '[]')) r
   where nullif(btrim(r->>'barcode'), '') is not null
   group by 1;
  get diagnostics n = row_count;
  return jsonb_build_object('barcodes', n);
end $$;
revoke all on function public.apply_odoo_showroom_sales(jsonb, integer) from public, anon, authenticated;
grant execute on function public.apply_odoo_showroom_sales(jsonb, integer) to service_role;

-- ------------------------------------------------------------------ which stretch of blocks gives the speed
-- clean[i] = block i (1 = the last 30 days) was in stock every day; units[i] = codes sold in it
create or replace function app_private.restock_pick(clean boolean[], units integer[], out step integer, out b_from integer,
                                                    out b_to integer, out sold integer, out mult integer)
language plpgsql immutable as $$
declare i int; n int := coalesce(array_length(clean, 1), 0);
begin
  if n >= 1 and clean[1] and units[1] > 0 then
    step := 1; b_from := 1; b_to := 1; sold := units[1]; mult := 60; return;
  end if;
  for i in 1..2 loop
    if i + 1 <= n and clean[i] and clean[i + 1] and units[i] + units[i + 1] > 0 then
      step := 2; b_from := i; b_to := i + 1; sold := units[i] + units[i + 1]; mult := 60; return;
    end if;
  end loop;
  for i in 1..n - 2 loop
    if clean[i] and clean[i + 1] and clean[i + 2] and units[i] + units[i + 1] + units[i + 2] > 0 then
      step := case when i + 2 <= 6 then 3 else 4 end;
      b_from := i; b_to := i + 2; sold := units[i] + units[i + 1] + units[i + 2];
      mult := case when step = 3 then 60 else 30 end;
      return;
    end if;
  end loop;
end $$;

-- ------------------------------------------------------------------ the list
drop function if exists public.restock_list(boolean);
drop function if exists app_private.restock_list_live(boolean);
drop type if exists app_private.restock_list_row;
create type app_private.restock_list_row as (
  product_id bigint, sku text, product_name text, barcode text, category text, live boolean,
  quantity integer, final_cost numeric, noon_price numeric,
  stock integer, in_transit integer, units_30 integer, units_90 integer, last_order_at timestamptz,
  daily_rate numeric, rate_step integer, rate_from date, rate_to date, rate_mult integer, rate_units integer,
  cover_days numeric, status text,
  need_qty integer, noon_short integer,
  showroom_qty integer, showroom_rate numeric, showroom_need integer, showroom_spare integer, showroom_short integer,
  shared_barcode boolean,
  po_qty integer, po_next_date timestamptz, po_names text, po_used integer,
  transfer_qty integer, buy_qty integer, buy_codes integer, need_value numeric, buy_value numeric,
  growth_status text, stag_status text);

create or replace function app_private.restock_list_live(p_all boolean default false)
returns setof app_private.restock_list_row language sql stable security definer set search_path = public, app_private as $$
  with cfg as (
    select e.e, f.f, app_private.setting_int('restock', 'booking_days', 7) as transit,
           coalesce((app_private.check_rules()->>'low_days')::numeric, 10) as low_days
      from (select max(day) as e from public.noon_daily_sales) e, (select min(day) as f from public.noon_daily_sales) f
  ),
  base as materialized (
    select p.id, upper(p.sku) as k, p.sku, p.product_name, nullif(btrim(p.barcode), '') as bc, p.category, ls.live,
           greatest(coalesce(p.quantity, 1), 1) as q, p.final_cost, coalesce(pp.current_price, p.noon_price) as noon_price,
           greatest(coalesce(m.stock_qty, 0), 0) as stock, s.units_30, s.units_90, s.last_order_at, m.growth_status, m.stag_status
      from public.products p
      join public.product_supply_stats s on s.product_id = p.id
      left join public.product_movement m on m.product_id = p.id
      left join public.product_prices pp on pp.product_id = p.id
      left join public.noon_listing_status ls on upper(ls.sku) = upper(p.sku)
     where s.units_730 > 0 and (select app_private.is_active_member())
  ),
  keys as (select array_agg(k) as ks from base),
  sales as (
    select upper(x.sku) as k, x.day, sum(x.gross_units) as u, max(x.total_visitors) as tv, max(x.buy_box_pct) as bb
      from public.noon_daily_sales x, cfg, keys
     where x.day > cfg.e - 270 and x.day <= cfg.e and upper(x.sku) = any(keys.ks)
     group by 1, 2
  ),
  snap as (select distinct st.day from public.noon_daily_stock st, cfg where st.day > cfg.e - 270 and st.day <= cfg.e),
  stock as (
    select upper(st.sku) as k, st.day, sum(st.qty) as qty
      from public.noon_daily_stock st, cfg, keys
     where st.day > cfg.e - 270 and st.day <= cfg.e and upper(st.sku) = any(keys.ks)
     group by 1, 2
  ),
  grid as (   -- one row per product per day, 9 blocks of 30 days back from the last report day
    select b.id, d.day, ((cfg.e - d.day) / 30) + 1 as blk, coalesce(x.u, 0) as u,
           (coalesce(x.u, 0) > 0
            or case when sn.day is not null then coalesce(st.qty, 0) > 0
                    else not (coalesce(x.tv, 0) > 0 and coalesce(x.bb, 0) = 0) end) as in_stock
      from base b cross join cfg
      cross join lateral (select (cfg.e - g)::date as day from generate_series(0, 269) g) d
      left join sales x on x.k = b.k and x.day = d.day
      left join snap sn on sn.day = d.day
      left join stock st on st.k = b.k and st.day = d.day
  ),
  blocks as (
    select g.id, g.blk, sum(g.u)::int as u,
           (bool_and(g.in_stock) and min(g.day) >= cfg.f) as clean
      from grid g, cfg group by g.id, g.blk, cfg.f
  ),
  picked as (
    select bl.id, (app_private.restock_pick(array_agg(bl.clean order by bl.blk), array_agg(bl.u order by bl.blk))).*
      from blocks bl group by bl.id
  ),
  tr as (
    select a.product_id, sum(a.share_qty) as pcs
      from app_private.inbound_shares() a, cfg where a.day > current_date - cfg.transit group by 1
  ),
  po as (
    select btrim(barcode) as bc, sum(qty_ordered - qty_received) as pcs, min(date_planned) as next_date,
           string_agg(distinct po_name, '، ') as names
      from public.odoo_open_po_lines where barcode is not null and qty_ordered > qty_received group by 1
  ),
  one as (
    select b.*, cfg.low_days, pk.step, pk.mult, pk.sold,
           case when pk.step is not null then cfg.e - (pk.b_to * 30) + 1 end as r_from,
           case when pk.step is not null then cfg.e - ((pk.b_from - 1) * 30) end as r_to,
           case when pk.step is not null then pk.sold::numeric * b.q / ((pk.b_to - pk.b_from + 1) * 30) end as rate,
           floor(coalesce(tr.pcs, 0))::int as transit,
           floor(greatest(coalesce(ss.qty, 0) - coalesce(ss.reserved, 0), 0))::int as show_qty,
           case when sv.days > 0 then sv.qty / sv.days else 0 end as show_rate,
           floor(coalesce(po.pcs, 0))::int as po_pcs, po.next_date, po.names,
           count(*) over (partition by coalesce(b.bc, b.id::text)) > 1 as shared
      from base b cross join cfg
      left join picked pk on pk.id = b.id
      left join tr on tr.product_id = b.id
      left join public.odoo_showroom_stock ss on ss.barcode = b.bc
      left join public.odoo_showroom_sales sv on sv.barcode = b.bc
      left join po on po.bc = b.bc
  ),
  need as (
    select o.*,
           case when o.rate is not null then ceil(o.rate * o.mult)::int end as need_qty,
           greatest(coalesce(ceil(o.rate * o.mult)::int, 0) - o.stock - o.transit, 0) as rem,
           ceil(o.show_rate * 60)::int as show_need
      from one o
  ),
  alloc1 as (   -- the showroom's spare and the open orders are shared by the codes of one barcode: the biggest need first
    select n.*,
           greatest(n.show_qty - n.show_need, 0) as spare,
           greatest(n.show_need - n.show_qty, 0) as short,
           coalesce(sum(n.rem) over (partition by coalesce(n.bc, n.id::text) order by n.rem desc, n.id
                                     rows between unbounded preceding and 1 preceding), 0) as before1,
           row_number() over (partition by coalesce(n.bc, n.id::text) order by n.rem desc, n.id) as rn
      from need n
  ),
  alloc2 as (
    select a.*, least(a.rem, greatest(a.spare - a.before1, 0))::int as transfer
      from alloc1 a
  ),
  alloc3 as (
    select a.*,
           coalesce(sum(a.rem - a.transfer) over (partition by coalesce(a.bc, a.id::text) order by a.rem desc, a.id
                                                  rows between unbounded preceding and 1 preceding), 0) as before2,
           sum(a.rem - a.transfer) over (partition by coalesce(a.bc, a.id::text)) as left_all
      from alloc2 a
  ),
  done as (
    select a.*,
           least(a.rem - a.transfer, greatest(a.po_pcs - a.before2, 0))::int as po_used,
           case when a.rn = 1 then greatest(a.short - greatest(a.po_pcs - a.left_all, 0), 0)::int else 0 end as short_buy
      from alloc3 a
  ),
  fin as (
    select d.*,
           (d.rem - d.transfer - d.po_used) as buy_noon,
           case when d.rate > 0 then round(d.stock / d.rate, 1) end as cover,
           case when d.rate is null then case when coalesce(d.units_90, 0) > 0 then 'no_data' else 'no_rate' end
                when d.rate <= 0 then 'no_rate'
                when d.stock <= 0 then 'out'
                when d.stock / d.rate <= d.low_days then 'soon'
                else 'ok' end as status
      from done d
  )
  select f.id, f.sku, f.product_name, f.bc, f.category, f.live, f.q, f.final_cost, f.noon_price,
         f.stock, f.transit, f.units_30, f.units_90, f.last_order_at,
         round(f.rate, 3), f.step, f.r_from, f.r_to, f.mult, f.sold, f.cover, f.status,
         f.need_qty, f.rem, f.show_qty, round(f.show_rate, 3), f.show_need, f.spare, f.short_buy, f.shared,
         f.po_pcs, f.next_date, f.names, f.po_used,
         f.transfer, (f.buy_noon + f.short_buy)::int, ceil(f.buy_noon::numeric / f.q)::int,
         round((f.transfer + f.buy_noon + f.short_buy) * f.final_cost / f.q, 2),
         round((f.buy_noon + f.short_buy) * f.final_cost / f.q, 2),
         f.growth_status, f.stag_status
    from fin f
   where p_all
      or (f.status in ('out', 'soon') and (f.rem > 0 or f.short_buy > 0))
      or (f.status = 'no_data' and f.stock <= 0)
$$;
revoke all on function app_private.restock_list_live(boolean) from public, anon, authenticated;

create or replace function public.restock_list(p_all boolean default false)
returns setof app_private.restock_list_row language plpgsql stable security definer set search_path = public, app_private as $$
declare v jsonb;
begin
  v := case when app_private.is_active_member() then app_private.cache_get('restock_list:' || p_all) end;
  if v is null then
    return query select * from app_private.restock_list_live(p_all);
  else
    return query select * from jsonb_populate_recordset(null::app_private.restock_list_row, v);
  end if;
end $$;
revoke all on function public.restock_list(boolean) from public, anon;
grant execute on function public.restock_list(boolean) to authenticated;

-- the kept copies were made with the old row shape: drop them (the next refresh makes them again)
delete from app_private.page_cache where k like 'restock_list:%';

-- ------------------------------------------------------------------ settings: one left on the restock tab
create or replace function public.noon_tool_settings()
returns jsonb language sql stable security definer set search_path = public, app_private as $$
  select jsonb_build_object(
    'restock', jsonb_build_object(
      'booking_days', app_private.setting_int('restock', 'booking_days', 7),
      'low_days', coalesce((app_private.check_rules()->>'low_days')::int, 10),
      'showroom_days', (select max(days) from public.odoo_showroom_sales),
      'showroom_read_at', (select max(read_at) from public.odoo_showroom_sales),
      'sales_until', (select max(day) from public.noon_daily_sales)),
    'shortage', jsonb_build_object(
      'window_days', app_private.setting_int('shortage', 'window_days', 90),
      'transit_days', app_private.setting_int('shortage', 'transit_days', 14),
      'min_gap', app_private.setting_int('shortage', 'min_gap', 2)))
  where (select app_private.is_active_member())
$$;

create or replace function public.set_noon_tool_settings(p_key text, p_value jsonb)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare k text; v int;
  allowed jsonb := '{"restock": {"booking_days": [0, 90]},
                     "shortage": {"window_days": [14, 365], "transit_days": [0, 60], "min_gap": [1, 1000]}}';
begin
  if not app_private.has_role(array['admin']::public.app_role[]) then
    raise exception 'الإعدادات دي للمدير بس' using errcode = '42501';
  end if;
  if not allowed ? p_key then raise exception 'إعداد غير معروف' using errcode = '22023'; end if;
  for k in select jsonb_object_keys(p_value) loop
    if not (allowed->p_key) ? k then raise exception 'خانة غير معروفة: %', k using errcode = '22023'; end if;
    v := (p_value->>k)::int;
    if v < ((allowed->p_key->k->>0)::int) or v > ((allowed->p_key->k->>1)::int) then
      raise exception 'قيمة % لازم تكون بين % و %', k, allowed->p_key->k->>0, allowed->p_key->k->>1 using errcode = '22023';
    end if;
  end loop;
  insert into public.app_settings (key, value) values (p_key, p_value)
    on conflict (key) do update set value = public.app_settings.value || excluded.value;
  return public.noon_tool_settings();
end $$;
revoke all on function public.set_noon_tool_settings(text, jsonb) from public, anon;
grant execute on function public.set_noon_tool_settings(text, jsonb) to authenticated;

-- ------------------------------------------------------------------ products check: days of stock in pieces
do $$
declare src text; old_rate text := 'case when coalesce(b.in30, 0) > 0 then b.u30::numeric / b.in30
                when b.u30 > 0 then b.u30::numeric / 30 end as rate,';
  new_rate text := 'case when coalesce(b.in30, 0) > 0 then b.u30::numeric / b.in30
                when b.u30 > 0 then b.u30::numeric / 30 end * greatest(coalesce(b.quantity, 1), 1) as rate,   -- pieces a day (0125)';
begin
  select pg_get_functiondef('public.products_check(text[])'::regprocedure) into src;
  if position(old_rate in src) = 0 then raise exception 'products_check: the speed line was not found'; end if;
  execute replace(src, old_rate, new_rate);
end $$;
