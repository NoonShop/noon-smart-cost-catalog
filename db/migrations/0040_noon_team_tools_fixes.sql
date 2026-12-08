-- =====================================================================
-- Noon Smart Cost Catalog — 0040: Noon team tools after the first look at the live numbers (2026-12-08)
--
-- 1. Daily rate: Noon's daily stock history is still short (the old-data reading fills it), so the
--    "sales over the days in stock" rate could not be used and every product fell back to its 1-year average —
--    too low for products selling more now. Now, until the history is long enough:
--      in stock now and selling → the faster of the last 30 / 90 days;
--      out of stock now (recent sales held back by it) → the faster of the last 90 days / last year.
-- 2. Shortage: the start day was the last stock report ≥ 90 days back, which today is February 2024 —
--    before Odoo's Noon store existed (April 2025) → impossible gaps. Now the start is the first stock report
--    inside the window and at least 14 days before the latest; no such day → no result yet. Also written so the
--    dates are fixed first (it took 22 s), with an index on the order date.
-- 3. Ads list: products that are not live on Noon are left out (an ad can't run on them).
-- =====================================================================

create index if not exists noon_orders_placed_idx on public.noon_orders (order_placed_at);

create or replace function app_private.refresh_supply_stats()
returns integer language plpgsql security definer set search_path = public, app_private as $$
declare n int; v_days int; v_last date;
begin
  select count(distinct day) into v_days from public.noon_daily_stock where day > current_date - 90;
  select max(day) into v_last from public.noon_daily_stock;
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
  ),
  now_st as (select upper(sku) as k, sum(qty) as qty from public.noon_daily_stock where day = v_last group by 1),
  x as (
    select p.id, coalesce(o.u30, 0) as u30, coalesce(o.u90, 0) as u90, coalesce(o.u365, 0) as u365,
           coalesce(o.u730, 0) as u730, o.last_at, coalesce(st.instock, 0) as instock, coalesce(ns.qty, 0) as stock_now
      from public.products p
      left join o on o.k = upper(p.sku)
      left join st on st.k = upper(p.sku)
      left join now_st ns on ns.k = upper(p.sku)
  )
  insert into public.product_supply_stats (product_id, units_30, units_90, units_365, units_730, last_order_at,
                                           stock_days_90, instock_days_90, daily_rate, rate_basis)
  select x.id, x.u30, x.u90, x.u365, x.u730, x.last_at, v_days, x.instock,
         case when v_days >= 45 and x.instock >= 7 then x.u90 / (90.0 * x.instock / v_days)
              when x.stock_now > 0 and x.u30 > 0 then greatest(x.u30 / 30.0, x.u90 / 90.0)
              when x.u90 > 0 or x.u365 > 0 then greatest(x.u90 / 90.0, x.u365 / 365.0)
              when x.u730 > 0 then x.u730 / 730.0
              else 0 end,
         case when v_days >= 45 and x.instock >= 7 then 'instock_90'
              when x.stock_now > 0 and x.u30 > 0 then 'recent'
              when x.u90 > 0 or x.u365 > 0 then 'year'
              when x.u730 > 0 then 'two_years'
              else 'none' end
    from x;
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function app_private.refresh_supply_stats() from public, anon, authenticated;

drop function if exists public.noon_shortage();
create function public.noon_shortage()
returns table (
  barcode text, skus text, product_name text, from_day date, to_day date,
  stock_start numeric, sent numeric, returned numeric, sold numeric, expected numeric, stock_now numeric,
  gap numeric, gap_pct numeric, cost_per_piece numeric, gap_value numeric
) language plpgsql stable security definer set search_path = public, app_private as $$
declare
  v_win int := app_private.setting_int('shortage', 'window_days', 90);
  v_transit int := app_private.setting_int('shortage', 'transit_days', 14);
  v_min int := app_private.setting_int('shortage', 'min_gap', 2);
  v_t1 date; v_t0 date; v_from timestamptz; v_to timestamptz;
begin
  if not app_private.is_active_member() then return; end if;
  select max(day) into v_t1 from public.noon_daily_stock;
  select min(day) into v_t0 from public.noon_daily_stock where day >= v_t1 - v_win and day <= v_t1 - 14;
  if v_t0 is null then return; end if;
  v_from := (v_t0 + 1)::timestamp at time zone 'Asia/Riyadh';
  v_to := (v_t1 + 1)::timestamp at time zone 'Asia/Riyadh';
  return query
  with prod as (   -- only real barcodes: those are the ones transfers can be matched to
    select upper(p.sku) as k, p.sku, p.product_name, p.quantity as q, p.final_cost, btrim(p.barcode) as b
      from public.products p where btrim(p.barcode) ~ '^[0-9]{6,}$'
  ),
  s0 as (select upper(x.sku) as k, sum(x.qty) as qty from public.noon_daily_stock x where x.day = v_t0 group by 1),
  s1 as (select upper(x.sku) as k, sum(x.qty) as qty from public.noon_daily_stock x where x.day = v_t1 group by 1),
  so as (
    select upper(o.sku) as k, count(*) as n from public.noon_orders o
     where o.order_placed_at >= v_from and o.order_placed_at < v_to
       and o.is_fbn and o.item_status in ('delivered', 'shipped', 'exported')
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
             and (o.done_at at time zone 'Asia/Riyadh')::date >  v_t0 - v_transit
             and (o.done_at at time zone 'Asia/Riyadh')::date <= v_t1 - v_transit) as sent,
           sum(o.qty) filter (where o.direction = 'out'
             and (o.done_at at time zone 'Asia/Riyadh')::date > v_t0
             and (o.done_at at time zone 'Asia/Riyadh')::date <= v_t1) as back
      from public.odoo_noon_transfers o
     where o.source = 'showroom' and o.barcode is not null and o.done_at > v_from - make_interval(days => v_transit + 2)
     group by 1
  ),
  r as (
    select g.b, g.skus, g.name, g.st0, coalesce(tf.sent, 0) as sent, coalesce(tf.back, 0) as back, g.sold, g.st1, g.cpp,
           g.st0 + coalesce(tf.sent, 0) - coalesce(tf.back, 0) - g.sold as expected
      from g left join tf on tf.b = g.b
     where (g.st0 + coalesce(tf.sent, 0) + g.st1) > 0
  )
  select r.b, r.skus, r.name, v_t0, v_t1,
         round(r.st0, 1), round(r.sent, 1), round(r.back, 1), round(r.sold, 1), round(r.expected, 1), round(r.st1, 1),
         round(r.st1 - r.expected, 1),
         case when r.st0 + r.sent > 0 then round((r.st1 - r.expected) / (r.st0 + r.sent) * 100, 1) end,
         round(r.cpp, 4),
         case when r.st1 < r.expected then round((r.expected - r.st1) * r.cpp, 2) end
    from r
   where abs(r.st1 - r.expected) >= v_min;
end $$;
revoke all on function public.noon_shortage() from public, anon;
grant execute on function public.noon_shortage() to authenticated;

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
     where coalesce(m.stock_qty, 0) > 0 and ls.live is not false and (select app_private.is_active_member())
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
