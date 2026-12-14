-- Tests for 0067/0068: Noon's base price (Pricing API) is kept apart and never replaces the customer price
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
select set_config('request.jwt.claim.role', '', false);
insert into public.products (sku, partner_sku, product_name, unit_price, gross_cost, final_cost, noon_price) values
  ('ZLP1', 'zlp-1', 'base price differs', 10, 10, 10, 32.95),
  ('ZLP4', 'ZLP-4', 'unknown on Noon', 10, 10, 10, 40);
do $$
declare j jsonb;
begin
  j := public.apply_noon_live_prices(null, '[
    {"partner_sku": "ZLP-1", "price": 47, "is_active": true, "status": "OK"},
    {"partner_sku": "ZLP-4", "price": null, "status": "InvalidArgument", "message": "Invalid partner_sku"}]');
  assert (j->>'read')::int = 2 and (j->>'differs_from_customer_price')::int >= 1, j::text;
  assert (select noon_price from public.products where sku = 'ZLP1') = 32.95, 'the customer price is not replaced';
  assert (select price from public.noon_live_prices where partner_sku = 'ZLP-1') = 47, 'kept apart';
end $$;
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$ begin
  assert (select price from public.product_noon_base_price('ZLP1')) = 47, 'shown on the product page';
  begin perform public.apply_noon_live_prices(null, '[]'); assert false, 'only the system';
  exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claim.role', '', false);
reset role;
\echo 'noon live price tests passed'
