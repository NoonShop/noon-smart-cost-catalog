-- Tests for 0067: the Noon price read from Noon's Pricing API (sale price while a sale runs)
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
select set_config('request.jwt.claim.role', '', false);
insert into public.products (sku, partner_sku, product_name, unit_price, gross_cost, final_cost, noon_price) values
  ('ZLP1', 'zlp-1', 'changed on Noon', 10, 10, 10, 32.95),
  ('ZLP2', 'ZLP-2', 'on sale', 10, 10, 10, 30),
  ('ZLP3', 'ZLP-3', 'sale over', 10, 10, 10, 25),
  ('ZLP4', 'ZLP-4', 'unknown on Noon', 10, 10, 10, 40);
insert into public.noon_offers (sku, partner_sku, price, sale_price, sale_start, sale_end, active_price) values
  ('ZLP2', 'ZLP-2', 50, 30, current_date - 3, current_date + 3, 30),
  ('ZLP3', 'ZLP-3', 50, 25, current_date - 9, current_date - 1, 25);
do $$
declare j jsonb;
begin
  j := public.apply_noon_live_prices(null, '[
    {"partner_sku": "ZLP-1", "price": 47, "is_active": true, "status": "OK"},
    {"partner_sku": "ZLP-2", "price": 50, "is_active": true, "status": "OK"},
    {"partner_sku": "ZLP-3", "price": 50, "is_active": true, "status": "OK"},
    {"partner_sku": "ZLP-4", "price": null, "status": "InvalidArgument", "message": "Invalid partner_sku"}]');
  assert (j->>'changed')::int = 2 and (j->>'same')::int = 1 and (j->>'no_price')::int = 1, j::text;
  assert (select noon_price = 47 and noon_price_basis = 'live' and noon_price_checked_at is not null and noon_price_source = 'api'
            from public.products where sku = 'ZLP1'), 'price changed on Noon is taken';
  assert (select noon_price = 30 and noon_price_basis = 'sale' from public.products where sku = 'ZLP2'), 'running sale wins';
  assert (select noon_price from public.products where sku = 'ZLP3') = 50, 'ended sale → the live price';
  assert (select noon_price = 40 and noon_price_checked_at is null from public.products where sku = 'ZLP4'), 'no price from Noon → untouched';
  assert (select count(*) from public.noon_price_history h join public.products p on p.id = h.product_id where p.sku = 'ZLP1' and h.new_price = 47) = 1, 'history';
  assert (select current_price from public.product_prices pp join public.products p on p.id = pp.product_id where p.sku = 'ZLP1') = 47, 'pricing redone';
end $$;
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$ begin
  begin perform public.apply_noon_live_prices(null, '[]'); assert false, 'only the system';
  exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claim.role', '', false);
reset role;
\echo 'noon live price tests passed'
