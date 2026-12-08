-- Read-only: 0052 on live data (counts and timings only)
\pset footer off
\timing on
begin read only;
select null from (select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', (select id::text from public.profiles where role = 'admin' and active limit 1), false)) x;
set role authenticated;
select 'pinned', jsonb_array_length(public.pinned_costs()),
       (select count(*) from jsonb_array_elements(public.pinned_costs()) x where abs(coalesce((x->>'diff_pct')::numeric, 0)) >= 5) far;
select 'store_daily', jsonb_array_length(public.store_daily(60));
select 'sales 365', jsonb_array_length(public.noon_product_sales((select sku from public.noon_daily_sales group by sku order by sum(gross_units) desc limit 1), current_date - 364, current_date)->'rows');
rollback;
