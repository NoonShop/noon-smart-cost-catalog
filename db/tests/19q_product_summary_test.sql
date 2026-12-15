-- Tests for 0073: the product page summary
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
select set_config('request.jwt.claim.role', '', false);
insert into public.products (sku, partner_sku, product_name, unit_price, gross_cost, final_cost, noon_price) values ('ZPS1', 'ZPS-1', 'summary', 20, 20, 20, 90);
insert into public.noon_offers (sku, partner_sku, price, active_price) values ('ZPS1', 'ZPS-1', 100, 90);
insert into public.noon_daily_sales (sku, day, shipped_units, revenue_shipped, buy_box_pct)
select 'ZPS1', (select max(day) from public.noon_daily_sales) - k, 2, 180, 80 from generate_series(0, 4) k;
select app_private.refresh_product_price(id) from public.products where sku = 'ZPS1';
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
set role authenticated;
do $$
declare j jsonb;
begin
  j := public.product_summary('zps1');
  assert (j->>'final_price')::numeric = 90 and (j->>'own_price')::numeric = 100 and (j->>'discount_pct')::numeric = 10, j::text;
  assert (j->>'units_30')::int = 10 and (j->>'buy_box_pct')::int = 80 and jsonb_array_length(j->'daily') = 30, j::text;
  assert (j->>'profit') is not null and (j->>'target_pct') is not null, j::text;
  assert public.product_summary('nope') is null, 'unknown product';
end $$;
select set_config('request.jwt.claim.role', '', false);
reset role;
\echo 'product summary tests passed'
