-- Read-only timing of the site's heavy reads, as a signed-in member (RLS on). Prints times and table sizes only.
\set ON_ERROR_STOP 0
\timing on
set statement_timeout = '60s';
select 'sizes' as what,
  (select count(*) from public.noon_daily_sales) sales, (select count(*) from public.noon_daily_stock) stock,
  (select count(*) from public.noon_orders) orders, (select count(*) from public.noon_item_fees) fees,
  (select count(*) from public.noon_product_changes) changes, (select count(*) from public.products) products;
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', (select id::text from public.profiles where role = 'admin' and active limit 1), false),
       set_config('request.jwt.claims', json_build_object('role', 'authenticated',
         'sub', (select id::text from public.profiles where role = 'admin' and active limit 1))::text, false);
set role authenticated;
\echo == noon_product (whole)
select length(public.noon_product(:'sku')::text);
\echo == part: stats
select count(*) from public.v_noon_product_stats where k = upper(:'sku');
\echo == part: daily 90
explain (analyze, costs off, timing off, summary on)
with last as (select max(day) as d from public.noon_daily_sales),
  days as (select g::date as day from last, generate_series(last.d - 89, last.d, interval '1 day') g),
  stock_days as (select distinct day from public.noon_daily_stock where day >= (select d - 89 from last))
select count(*) from days
  left join public.noon_daily_sales s on upper(s.sku) = upper(:'sku') and s.day = days.day
  left join stock_days sd on sd.day = days.day
  left join public.noon_daily_stock st on upper(st.sku) = upper(:'sku') and st.day = days.day;
\echo == part: changes
select count(*) from (select id from public.noon_product_changes where upper(sku) = upper(:'sku') order by day desc, id desc limit 2000) c;
\echo == part: orders 90
select count(*) from public.noon_orders where upper(sku) = upper(:'sku') and order_placed_at > now() - interval '90 days';
\echo == part: fees 90
select count(*) from public.noon_item_fees where upper(sku) = upper(:'sku') and coalesce(transaction_date, order_date) > current_date - 90;
\echo == part: listing
select count(*) from public.noon_listing_status where upper(sku) = upper(:'sku');
\echo == search_products (catalog first page)
select count(*) from public.search_products('{}'::jsonb, 50, 0, 'sku');
\echo == product_movement
select length(public.product_movement(:'sku')::text);
\echo == catalog: sorted by sales / stagnant filter / search text
select count(*) from public.search_products('{}'::jsonb, 50, 0, 'units_30');
select count(*) from public.search_products('{"stagnation":"stagnant"}'::jsonb, 50, 0, 'stagnation');
select count(*) from public.search_products('{"q":"shampoo"}'::jsonb, 50, 0, 'sku');
\echo == product row / cost history / pricing
select count(*) from public.products where sku = :'sku';
select count(*) from public.cost_history where product_id = (select id from public.products where sku = :'sku');
select length(public.product_pricing(:'sku')::text);
\echo == review list / categories
select count(*) from (select * from public.v_review_products limit 200) r;
select count(*) from public.v_categories;
\echo == Noon history search (reports)
select count(*) from public.search_noon_changes('{}'::jsonb, 1000, 0);
\echo == dashboard_stats / status_counts / movement_summary
select length(public.dashboard_stats()::text);
select count(*) from public.status_counts();
select length(public.movement_summary()::text);
reset role;
