-- =====================================================================
-- Noon Smart Cost Catalog — 0039: tools for the Noon team (owner request 2026-12-08)
--
--   1. Restock list   — products that sold in the last 2 years and whose Noon (FBN) stock is out or will run out
--                       before new goods can arrive; suggested quantity for 30–45 days; what the showroom has
--                       (transfer) and what must be bought, with the open purchase orders already in Odoo.
--   2. Noon stock     — quantity and value (× current final cost) in Noon's warehouses: per day, per month,
--                       per category, biggest products.
--   3. Shortage       — per barcode: stock at the start + sent − returned to showroom − sold (FBN orders)
--                       = expected, against Noon's actual stock. A gap means units possibly missing.
--   4. Ads list       — new (never sold), slow (declining) and stagnant products with stock, to ask for ads.
-- Owner's numbers: supply takes about 2 weeks + waiting for a storage appointment at Noon; cover 30–45 days.
-- They are settings (app_settings 'restock' / 'shortage') the manager can change on the page.
-- =====================================================================

-- ------------------------------------------------------------------ settings
insert into public.app_settings (key, value) values
  ('restock',  '{"lead_days": 14, "booking_days": 7, "cover_min": 30, "cover_max": 45, "transit_days": 14}'),
  ('shortage', '{"window_days": 90, "transit_days": 14, "min_gap": 2}')
on conflict (key) do nothing;

create or replace function app_private.setting_int(p_key text, p_field text, p_default int)
returns int language sql stable security definer set search_path = public as $$
  select coalesce((select (value->>p_field)::int from public.app_settings where key = p_key), p_default)
$$;

create or replace function public.noon_tool_settings()
returns jsonb language sql stable security definer set search_path = public, app_private as $$
  select jsonb_build_object(
    'restock', jsonb_build_object(
      'lead_days', app_private.setting_int('restock', 'lead_days', 14),
      'booking_days', app_private.setting_int('restock', 'booking_days', 7),
      'cover_min', app_private.setting_int('restock', 'cover_min', 30),
      'cover_max', app_private.setting_int('restock', 'cover_max', 45),
      'transit_days', app_private.setting_int('restock', 'transit_days', 14)),
    'shortage', jsonb_build_object(
      'window_days', app_private.setting_int('shortage', 'window_days', 90),
      'transit_days', app_private.setting_int('shortage', 'transit_days', 14),
      'min_gap', app_private.setting_int('shortage', 'min_gap', 2)))
  where (select app_private.is_active_member())
$$;
revoke all on function public.noon_tool_settings() from public, anon;
grant execute on function public.noon_tool_settings() to authenticated;

create or replace function public.set_noon_tool_settings(p_key text, p_value jsonb)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare k text; v int;
  allowed jsonb := '{"restock": {"lead_days": [1, 120], "booking_days": [0, 90], "cover_min": [7, 180],
                                 "cover_max": [7, 240], "transit_days": [0, 60]},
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
  if p_key = 'restock' and coalesce((p_value->>'cover_min')::int, 0) > coalesce((p_value->>'cover_max')::int, 9999) then
    raise exception 'أقل تغطية لازم تكون أصغر من أكبر تغطية' using errcode = '22023';
  end if;
  insert into public.app_settings (key, value) values (p_key, p_value)
    on conflict (key) do update set value = public.app_settings.value || excluded.value;
  return public.noon_tool_settings();
end $$;
revoke all on function public.set_noon_tool_settings(text, jsonb) from public, anon;
grant execute on function public.set_noon_tool_settings(text, jsonb) to authenticated;

-- ------------------------------------------------------------------ Odoo: showroom stock + open purchase orders
create table if not exists public.odoo_showroom_stock (
  barcode   text primary key,
  qty       numeric(14,3) not null,       -- Odoo units (pieces) on hand in the showroom
  reserved  numeric(14,3) not null default 0,
  read_at   timestamptz not null default now()
);
create table if not exists public.odoo_open_po_lines (
  line_id       bigint primary key,
  po_name       text,
  state         text,
  vendor        text,
  date_order    timestamptz,
  date_planned  timestamptz,
  barcode       text,
  product_name  text,
  qty_ordered   numeric(14,3),
  qty_received  numeric(14,3),
  uom           text,
  read_at       timestamptz not null default now()
);
create index if not exists odoo_open_po_lines_bc_idx on public.odoo_open_po_lines (btrim(barcode));

do $$
declare t text;
begin
  foreach t in array array['odoo_showroom_stock', 'odoo_open_po_lines'] loop
    execute format('alter table public.%I enable row level security', t);
    if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = t and policyname = 'members_read') then
      execute format('create policy members_read on public.%I for select to authenticated '
                     'using ((select app_private.is_active_member()))', t);
    end if;
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
  end loop;
end $$;

-- the engine sends everything it read; the tables are replaced (one transaction)
create or replace function public.apply_odoo_supply(p_stock jsonb, p_lines jsonb)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare n_stock int; n_lines int;
begin
  perform app_private.require_system();
  delete from public.odoo_showroom_stock;
  insert into public.odoo_showroom_stock (barcode, qty, reserved)
  select btrim(r->>'barcode'), sum((r->>'qty')::numeric), sum(coalesce((r->>'reserved')::numeric, 0))
    from jsonb_array_elements(coalesce(p_stock, '[]')) r
   where nullif(btrim(r->>'barcode'), '') is not null
   group by 1;
  get diagnostics n_stock = row_count;
  delete from public.odoo_open_po_lines;
  insert into public.odoo_open_po_lines (line_id, po_name, state, vendor, date_order, date_planned, barcode, product_name,
                                         qty_ordered, qty_received, uom)
  select (r->>'line_id')::bigint, r->>'po_name', r->>'state', r->>'vendor', (r->>'date_order')::timestamptz,
         (r->>'date_planned')::timestamptz, nullif(btrim(r->>'barcode'), ''), r->>'product_name',
         (r->>'qty_ordered')::numeric, coalesce((r->>'qty_received')::numeric, 0), r->>'uom'
    from jsonb_array_elements(coalesce(p_lines, '[]')) r
   where r->>'line_id' is not null
  on conflict (line_id) do nothing;
  get diagnostics n_lines = row_count;
  return jsonb_build_object('showroom', n_stock, 'po_lines', n_lines);
end $$;
revoke all on function public.apply_odoo_supply(jsonb, jsonb) from public, anon, authenticated;

-- ------------------------------------------------------------------ sales per product for supply (computed after every sync)
create table if not exists public.product_supply_stats (
  product_id      bigint primary key references public.products (id),
  units_30        integer not null default 0,     -- Noon orders not cancelled / undeliverable
  units_90        integer not null default 0,
  units_365       integer not null default 0,
  units_730       integer not null default 0,     -- "sold in the last 2 years"
  last_order_at   timestamptz,
  stock_days_90   integer,                         -- days of the last 90 with a Noon stock report
  instock_days_90 integer,                         -- of those, days the product had stock
  daily_rate      numeric(12,4) not null default 0,
  rate_basis      text,                            -- 'instock_90' | 'year' | 'two_years' | 'none'
  computed_at     timestamptz not null default now()
);
alter table public.product_supply_stats enable row level security;
do $$ begin
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'product_supply_stats'
                 and policyname = 'members_read') then
    create policy members_read on public.product_supply_stats for select to authenticated
      using ((select app_private.is_active_member()));
  end if;
end $$;
revoke all on public.product_supply_stats from anon, authenticated;
grant select on public.product_supply_stats to authenticated;

-- daily rate: last 90 days of orders spread over the days the product actually had stock (a product that was
-- out of stock half the time sells twice as fast as its plain average); not enough stock days → last year,
-- then 2 years
create or replace function app_private.refresh_supply_stats()
returns integer language plpgsql security definer set search_path = public, app_private as $$
declare n int; v_days int;
begin
  select count(distinct day) into v_days from public.noon_daily_stock where day > current_date - 90;
  delete from public.product_supply_stats;
  with o as (
    select upper(sku) as k,
           count(*) filter (where order_placed_at > now() - interval '30 days')  as u30,
           count(*) filter (where order_placed_at > now() - interval '90 days')  as u90,
           count(*) filter (where order_placed_at > now() - interval '365 days') as u365,
           count(*) as u730, max(order_placed_at) as last_at
      from public.noon_orders
     where item_status not in ('cancelled', 'undeliverable') and order_placed_at > now() - interval '730 days'
     group by 1
  ),
  st as (
    select upper(sku) as k, count(distinct day) filter (where qty > 0) as instock
      from public.noon_daily_stock where day > current_date - 90 group by 1
  )
  insert into public.product_supply_stats (product_id, units_30, units_90, units_365, units_730, last_order_at,
                                           stock_days_90, instock_days_90, daily_rate, rate_basis)
  select p.id, coalesce(o.u30, 0), coalesce(o.u90, 0), coalesce(o.u365, 0), coalesce(o.u730, 0), o.last_at,
         v_days, coalesce(st.instock, 0),
         case when v_days >= 14 and coalesce(st.instock, 0) >= 7
                then coalesce(o.u90, 0) / (90.0 * st.instock / v_days)
              when coalesce(o.u365, 0) > 0 then o.u365 / 365.0
              when coalesce(o.u730, 0) > 0 then o.u730 / 730.0
              else 0 end,
         case when v_days >= 14 and coalesce(st.instock, 0) >= 7 then 'instock_90'
              when coalesce(o.u365, 0) > 0 then 'year'
              when coalesce(o.u730, 0) > 0 then 'two_years'
              else 'none' end
    from public.products p
    left join o on o.k = upper(p.sku)
    left join st on st.k = upper(p.sku);
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function app_private.refresh_supply_stats() from public, anon, authenticated;

create or replace function public.refresh_movement()
returns integer language plpgsql security definer set search_path = public, app_private as $$
begin
  perform app_private.require_system();
  perform app_private.refresh_noon_stats();
  perform app_private.refresh_supply_stats();
  return app_private.refresh_movement();
end $$;
revoke all on function public.refresh_movement() from public, anon, authenticated;

-- ------------------------------------------------------------------ 1. restock list
create or replace function public.restock_list(p_all boolean default false)
returns table (
  product_id bigint, sku text, product_name text, barcode text, category text, live boolean,
  quantity integer, final_cost numeric, noon_price numeric,
  stock integer, in_transit integer, units_30 integer, units_90 integer, units_730 integer, last_order_at timestamptz,
  daily_rate numeric, rate_basis text, cover_days numeric, status text,
  need_min integer, need_max integer, showroom_packs integer, shared_barcode boolean,
  po_packs integer, po_next_date timestamptz, po_names text,
  transfer_qty integer, buy_qty integer, need_value numeric, buy_value numeric,
  growth_status text, stag_status text
) language sql stable security definer set search_path = public, app_private as $$
  with cfg as (
    select app_private.setting_int('restock', 'lead_days', 14) + app_private.setting_int('restock', 'booking_days', 7) as lead,
           app_private.setting_int('restock', 'cover_min', 30) as cmin,
           app_private.setting_int('restock', 'cover_max', 45) as cmax,
           app_private.setting_int('restock', 'transit_days', 14) as transit
  ),
  tr as (   -- goods sent to Noon lately, maybe not in Noon's stock yet (this SKU's share, in pieces)
    select a.product_id, sum(a.share_qty) as pcs
      from app_private.inbound_shares() a, cfg where a.day > current_date - cfg.transit group by 1
  ),
  bc as (select btrim(barcode) as b, count(*) as n from public.products
          where nullif(btrim(barcode), '') is not null group by 1),
  po as (
    select btrim(barcode) as b, sum(qty_ordered - qty_received) as pcs, min(date_planned) as next_date,
           string_agg(distinct po_name, '، ') as names
      from public.odoo_open_po_lines where barcode is not null and qty_ordered > qty_received group by 1
  ),
  base as (
    select p.id, p.sku, p.product_name, nullif(btrim(p.barcode), '') as barcode, p.category,
           ls.live, p.quantity as q, p.final_cost, coalesce(pp.current_price, p.noon_price) as noon_price,
           coalesce(m.stock_qty, 0) as stock, floor(coalesce(tr.pcs, 0) / p.quantity)::int as transit_packs,
           s.units_30, s.units_90, s.units_730, s.last_order_at, s.daily_rate, s.rate_basis,
           floor(greatest(coalesce(ss.qty, 0) - coalesce(ss.reserved, 0), 0) / p.quantity)::int as showroom_packs,
           coalesce(bc.n, 1) > 1 as shared,
           floor(coalesce(po.pcs, 0) / p.quantity)::int as po_packs, po.next_date, po.names,
           m.growth_status, m.stag_status
      from public.products p
      join public.product_supply_stats s on s.product_id = p.id
      left join public.product_movement m on m.product_id = p.id
      left join public.product_prices pp on pp.product_id = p.id
      left join public.noon_listing_status ls on upper(ls.sku) = upper(p.sku)
      left join tr on tr.product_id = p.id
      left join public.odoo_showroom_stock ss on ss.barcode = btrim(p.barcode)
      left join po on po.b = btrim(p.barcode)
      left join bc on bc.b = btrim(p.barcode)
     where s.units_730 > 0 and (select app_private.is_active_member())
  ),
  calc as (
    select b.*, cfg.lead,
           case when b.daily_rate > 0 then round(b.stock / b.daily_rate, 1) end as cover,
           greatest(ceil(b.daily_rate * (cfg.lead + cfg.cmin) - b.stock - b.transit_packs), 0)::int as nmin,
           greatest(ceil(b.daily_rate * (cfg.lead + cfg.cmax) - b.stock - b.transit_packs), 0)::int as nmax
      from base b, cfg
  )
  select c.id, c.sku, c.product_name, c.barcode, c.category, c.live, c.q, c.final_cost, c.noon_price,
         c.stock, c.transit_packs, c.units_30, c.units_90, c.units_730, c.last_order_at,
         round(c.daily_rate, 3), c.rate_basis, c.cover,
         case when c.daily_rate <= 0 then 'no_rate'
              when c.stock <= 0 then 'out'
              when c.stock / c.daily_rate < c.lead then 'soon'
              else 'ok' end,
         c.nmin, c.nmax, c.showroom_packs, c.shared, c.po_packs, c.next_date, c.names,
         least(c.nmax, c.showroom_packs),
         greatest(c.nmax - c.showroom_packs - c.po_packs, 0),
         round(c.nmax * c.final_cost, 2),
         round(greatest(c.nmax - c.showroom_packs - c.po_packs, 0) * c.final_cost, 2),
         c.growth_status, c.stag_status
    from calc c
   where p_all or (c.daily_rate > 0 and c.nmax > 0 and (c.stock <= 0 or c.stock / c.daily_rate < c.lead))
$$;
revoke all on function public.restock_list(boolean) from public, anon;
grant execute on function public.restock_list(boolean) to authenticated;

-- ------------------------------------------------------------------ 2. Noon stock: quantity and value
create or replace function public.noon_inventory(p_days integer default 90)
returns jsonb language sql stable security definer set search_path = public, app_private as $$
  with c as (
    select upper(sku) as k, sku, product_name, final_cost, coalesce(nullif(btrim(category), ''), 'بدون تصنيف') as cat
      from public.products
  ),
  last as (select max(day) as d from public.noon_daily_stock),
  s as (
    select x.day, x.qty, c.final_cost, c.cat, c.sku, c.product_name, upper(x.sku) as k
      from public.noon_daily_stock x left join c on c.k = upper(x.sku)
  ),
  daily as (
    select day, sum(qty)::bigint as units, round(sum(qty * final_cost), 2) as value,
           count(*) filter (where qty > 0) as skus, coalesce(sum(qty) filter (where final_cost is null), 0)::bigint as units_no_cost
      from s where day > (select d from last) - greatest(p_days, 7) group by day
  ),
  month_last as (
    select max(day) as day from public.noon_daily_stock
     where day > (select d from last) - interval '24 months' group by date_trunc('month', day)
  ),
  monthly as (
    select to_char(s.day, 'YYYY-MM') as month, s.day, sum(qty)::bigint as units, round(sum(qty * final_cost), 2) as value,
           count(*) filter (where qty > 0) as skus
      from s join month_last ml on ml.day = s.day group by s.day
  ),
  today as (select * from s where day = (select d from last) and qty > 0),
  cats as (
    select cat, count(*) as skus, sum(qty)::bigint as units, round(sum(qty * final_cost), 2) as value,
           coalesce(sum(qty) filter (where final_cost is null), 0)::bigint as units_no_cost
      from today group by cat
  ),
  top as (
    select coalesce(sku, k) as sku, product_name, qty, final_cost, round(qty * final_cost, 2) as value, cat
      from today order by qty * coalesce(final_cost, 0) desc, qty desc limit 30
  )
  select jsonb_build_object(
    'day', (select d from last),
    'summary', (select jsonb_build_object('units', units, 'value', value, 'skus', skus, 'units_no_cost', units_no_cost,
                                          'skus_no_cost', (select count(*) from today where final_cost is null))
                  from daily where day = (select d from last)),
    'daily', (select coalesce(jsonb_agg(to_jsonb(d) order by d.day), '[]') from daily d),
    'monthly', (select coalesce(jsonb_agg(to_jsonb(m) order by m.day), '[]') from monthly m),
    'categories', (select coalesce(jsonb_agg(to_jsonb(x) order by x.value desc nulls last), '[]') from cats x),
    'top', (select coalesce(jsonb_agg(to_jsonb(t) order by t.value desc nulls last, t.qty desc), '[]') from top t))
  where (select app_private.is_active_member())
$$;
revoke all on function public.noon_inventory(integer) from public, anon;
grant execute on function public.noon_inventory(integer) to authenticated;

-- ------------------------------------------------------------------ 3. shortage (per barcode, in pieces)
create or replace function public.noon_shortage()
returns table (
  barcode text, skus text, product_name text, from_day date, to_day date,
  stock_start numeric, sent numeric, returned numeric, sold numeric, expected numeric, stock_now numeric,
  gap numeric, gap_pct numeric, cost_per_piece numeric, gap_value numeric
) language sql stable security definer set search_path = public, app_private as $$
  with cfg as (
    select app_private.setting_int('shortage', 'window_days', 90) as win,
           app_private.setting_int('shortage', 'transit_days', 14) as transit,
           app_private.setting_int('shortage', 'min_gap', 2) as min_gap
  ),
  t1 as (select max(day) as d from public.noon_daily_stock),
  t0 as (select max(x.day) as d from public.noon_daily_stock x, t1, cfg where x.day <= t1.d - cfg.win),
  prod as (   -- only real barcodes: those are the ones transfers can be matched to
    select p.id, upper(p.sku) as k, p.sku, p.product_name, p.quantity as q, p.final_cost, btrim(p.barcode) as b
      from public.products p where btrim(p.barcode) ~ '^[0-9]{6,}$'
  ),
  s0 as (select upper(sku) as k, sum(qty) as qty from public.noon_daily_stock where day = (select d from t0) group by 1),
  s1 as (select upper(sku) as k, sum(qty) as qty from public.noon_daily_stock where day = (select d from t1) group by 1),
  so as (
    select upper(o.sku) as k, count(*) as n
      from public.noon_orders o, t0, t1
     where o.is_fbn and o.item_status in ('delivered', 'shipped', 'exported')
       and o.order_placed_at >= ((t0.d + 1)::timestamp at time zone 'Asia/Riyadh')
       and o.order_placed_at <  ((t1.d + 1)::timestamp at time zone 'Asia/Riyadh')
     group by 1
  ),
  g as (
    select pr.b, string_agg(pr.sku, '، ' order by pr.sku) as skus, min(pr.product_name) as name,
           sum(coalesce(s0.qty, 0) * pr.q) as st0, sum(coalesce(s1.qty, 0) * pr.q) as st1,
           sum(coalesce(so.n, 0) * pr.q) as sold, avg(pr.final_cost / pr.q) as cpp
      from prod pr left join s0 on s0.k = pr.k left join s1 on s1.k = pr.k left join so on so.k = pr.k
     group by pr.b
  ),
  tf as (
    select btrim(o.barcode) as b,
           sum(o.qty) filter (where o.direction = 'in'
             and (o.done_at at time zone 'Asia/Riyadh')::date >  t0.d - cfg.transit
             and (o.done_at at time zone 'Asia/Riyadh')::date <= t1.d - cfg.transit) as sent,
           sum(o.qty) filter (where o.direction = 'out'
             and (o.done_at at time zone 'Asia/Riyadh')::date > t0.d
             and (o.done_at at time zone 'Asia/Riyadh')::date <= t1.d) as back
      from public.odoo_noon_transfers o, t0, t1, cfg
     where o.source = 'showroom' and o.barcode is not null
     group by 1
  ),
  r as (
    select g.b, g.skus, g.name, g.st0, coalesce(tf.sent, 0) as sent, coalesce(tf.back, 0) as back, g.sold, g.st1, g.cpp,
           g.st0 + coalesce(tf.sent, 0) - coalesce(tf.back, 0) - g.sold as expected
      from g left join tf on tf.b = g.b
     where (g.st0 + coalesce(tf.sent, 0) + g.st1) > 0
  )
  select r.b, r.skus, r.name, (select d from t0), (select d from t1),
         round(r.st0, 1), round(r.sent, 1), round(r.back, 1), round(r.sold, 1), round(r.expected, 1), round(r.st1, 1),
         round(r.st1 - r.expected, 1),
         case when r.st0 + r.sent > 0 then round((r.st1 - r.expected) / (r.st0 + r.sent) * 100, 1) end,
         round(r.cpp, 4),
         case when r.st1 < r.expected then round((r.expected - r.st1) * r.cpp, 2) end
    from r, cfg
   where (select app_private.is_active_member()) and abs(r.st1 - r.expected) >= cfg.min_gap
$$;
revoke all on function public.noon_shortage() from public, anon;
grant execute on function public.noon_shortage() to authenticated;

-- ------------------------------------------------------------------ 4. ads list
create or replace function public.ad_candidates()
returns table (
  grp text, product_id bigint, sku text, product_name text, category text, live boolean,
  stock integer, stock_value numeric, units_30 integer, units_prev_30 integer, buy_box_pct numeric,
  noon_price numeric, margin_now numeric, growth_status text, stag_status text, days_no_sale integer, reason text
) language sql stable security definer set search_path = public, app_private as $$
  with b as (
    select p.id, p.sku, p.product_name, p.category, ls.live, coalesce(m.stock_qty, 0) as stock, p.final_cost,
           m.units_30, m.units_prev_30, st.buy_box_pct, coalesce(pp.current_price, p.noon_price) as price, pp.margin_now,
           m.growth_status, m.stag_status, m.days_no_sale, m.below_usual, coalesce(s.units_730, 0) as u730
      from public.products p
      join public.product_movement m on m.product_id = p.id
      left join public.product_supply_stats s on s.product_id = p.id
      left join public.noon_product_stats_cache st on st.k = upper(p.sku)
      left join public.product_prices pp on pp.product_id = p.id
      left join public.noon_listing_status ls on upper(ls.sku) = upper(p.sku)
     where coalesce(m.stock_qty, 0) > 0 and (select app_private.is_active_member())
  ),
  g as (
    select b.*,
           case when b.u730 = 0 then 'new'
                when b.stag_status in ('mild', 'medium', 'high') then 'stagnant'
                when b.growth_status in ('decline', 'strong_decline') or b.below_usual then 'slow' end as grp
      from b
  )
  select g.grp, g.id, g.sku, g.product_name, g.category, g.live, g.stock, round(g.stock * g.final_cost, 2),
         g.units_30, g.units_prev_30, g.buy_box_pct, g.price, g.margin_now, g.growth_status, g.stag_status, g.days_no_sale,
         case g.grp
           when 'new' then 'عليه مخزون على نون وعمره ما باع'
           when 'stagnant' then app_private.movement_label('stag', g.stag_status)
             || coalesce(' — آخر بيع من ' || g.days_no_sale || ' يوم', '')
           else coalesce(app_private.movement_label('growth', g.growth_status), 'أقل من معدله المعتاد')
             || ' — ' || coalesce(g.units_30, 0) || ' قطعة آخر 30 يوم مقابل ' || coalesce(g.units_prev_30, 0) end
    from g where g.grp is not null
$$;
revoke all on function public.ad_candidates() from public, anon;
grant execute on function public.ad_candidates() to authenticated;

select app_private.refresh_supply_stats();
