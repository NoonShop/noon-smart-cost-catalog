-- Tests for 0070: «سعر Noon» = Noon's final price (Pricing API)
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
select set_config('request.jwt.claim.role', '', false);
insert into public.products (sku, partner_sku, product_name, unit_price, gross_cost, final_cost, noon_price) values
  ('ZLP1', 'zlp-1', 'campaign ended', 10, 10, 10, 96.03),
  ('ZLP2', 'ZLP-2', 'same', 10, 10, 10, 30),
  ('ZLP4', 'ZLP-4', 'unknown on Noon', 10, 10, 10, 40);
insert into public.noon_offers (sku, partner_sku, price, active_price) values ('ZLP1', 'zlp-1', 109.9, 96.03);  -- report still on the ended campaign
do $$
declare j jsonb;
begin
  j := public.apply_noon_live_prices(null, '[
    {"partner_sku": "ZLP-1", "price": 109.9, "is_active": true, "status": "OK"},
    {"partner_sku": "ZLP-2", "price": 30, "is_active": true, "status": "OK"},
    {"partner_sku": "ZLP-4", "price": null, "status": "InvalidArgument", "message": "Invalid partner_sku"}]');
  assert (j->>'changed')::int = 1 and (j->>'same')::int = 1 and (j->>'no_price')::int = 1, j::text;
  assert (select noon_price = 109.9 and noon_price_basis = 'live' and noon_price_checked_at is not null from public.products where sku = 'ZLP1'), 'final price taken';
  assert (select noon_price = 40 and noon_price_checked_at is null from public.products where sku = 'ZLP4'), 'no price from Noon → untouched';
  assert (select current_price from public.product_prices pp join public.products p on p.id = pp.product_id where p.sku = 'ZLP1') = 109.9, 'pricing uses the final price, not the report''s active price (0071)';
end $$;
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$ begin
  assert (select price from public.product_noon_base_price('ZLP1')) = 109.9, 'readable by members';
  begin perform public.apply_noon_live_prices(null, '[]'); assert false, 'only the system';
  exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claim.role', '', false);
reset role;
\echo 'noon live price tests passed'
