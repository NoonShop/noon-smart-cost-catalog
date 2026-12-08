-- Read-only: timing of each part of manager_overview (counts only)
\pset footer off
\pset tuples_only on
\timing on
set role postgres;
select null from (select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', (select id::text from public.profiles where role = 'admin' and active limit 1), false)) x;
\echo restock
select count(*) from public.restock_list(false) where status in ('out', 'soon');
\echo cost_alerts
select count(*) from public.cost_alerts(90);
\echo not_live
select count(*) from public.product_movement m join public.products p on p.id = m.product_id join public.noon_listing_status ls on upper(ls.sku) = upper(p.sku) where ls.live is false and coalesce(m.stock_qty, 0) > 0;
\echo stock
select count(*) from (select upper(sku) as k, sum(qty) as qty from public.noon_daily_stock where day = (select max(day) from public.noon_daily_stock) group by 1) s left join public.products p on upper(p.sku) = s.k;
\echo sales
select count(*) from public.noon_daily_sales where day > (select max(day) from public.noon_daily_sales) - 30;
\echo movers
select count(*) from public.product_movement m join public.products p on p.id = m.product_id where greatest(m.units_30, m.units_prev_30) >= 10;
