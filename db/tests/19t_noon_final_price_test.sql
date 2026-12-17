-- Tests for 0075: «سعر Noon» = the storefront price (Offer API) when it is newer than the last base-price change
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
select set_config('request.jwt.claim.role', '', false);
insert into public.products (sku, partner_sku, product_name, unit_price, gross_cost, final_cost, noon_price) values
  ('ZFP1', 'ZFP-1', 'noon-funded promo', 10, 10, 10, 30),
  ('ZFP2', 'ZFP-2', 'no promo', 10, 10, 10, 50);
do $$
declare j jsonb;
begin
  -- the base price is read first (as at 02:00), then the storefront price (the listing step)
  j := public.apply_noon_live_prices(null, '[{"partner_sku": "ZFP-1", "price": 30, "status": "OK"}, {"partner_sku": "ZFP-2", "price": 50, "status": "OK"}]');
  assert (select noon_price = 30 and noon_base_price = 30 and noon_price_basis = 'live' from public.products where sku = 'ZFP1'), 'base first';
  insert into public.noon_listing_status (partner_sku, sku, live, price, checked_at) values
    ('ZFP-1', 'ZFP1', true, 23, clock_timestamp()), ('ZFP-2', 'ZFP2', true, 50, clock_timestamp());
  assert (select noon_price = 23 and noon_price_basis = 'final' and noon_base_price = 30 from public.products where sku = 'ZFP1'), 'storefront price wins';
  assert (select current_price from public.product_prices pp join public.products p on p.id = pp.product_id where p.sku = 'ZFP1') = 23, 'profit on the price the customer pays';
  assert (select noon_price = 50 from public.products where sku = 'ZFP2'), 'no promo: same';
  -- the same base read again later (12:00): nothing changed → the storefront price stays
  perform public.apply_noon_live_prices(null, '[{"partner_sku": "ZFP-1", "price": 30, "status": "OK"}]');
  assert (select noon_price from public.products where sku = 'ZFP1') = 23, 'unchanged base keeps the promo price';
  -- the seller changes the base after the storefront read → the new base shows until the storefront is read again
  perform public.apply_noon_live_prices(null, '[{"partner_sku": "ZFP-1", "price": 35, "status": "OK"}]');
  assert (select noon_price = 35 and noon_price_basis = 'live' from public.products where sku = 'ZFP1'), 'newer base wins over an older storefront read';
  update public.noon_listing_status set price = 27, checked_at = clock_timestamp() where partner_sku = 'ZFP-1';
  assert (select noon_price = 27 and noon_price_basis = 'final' from public.products where sku = 'ZFP1'), 'fresh storefront read wins again';
  -- a stale storefront read (over 30 hours) never wins
  update public.noon_listing_status set checked_at = now() - interval '31 hours' where partner_sku = 'ZFP-1';
  perform app_private.settle_noon_price((select id from public.products where sku = 'ZFP1'));
  assert (select noon_price from public.products where sku = 'ZFP1') = 35, 'stale storefront → base';
end $$;
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$ begin
  update public.noon_listing_status set checked_at = now() where partner_sku = 'ZFP-1';
exception when others then null; end $$;
do $$ declare j jsonb; begin
  j := public.product_noon_prices('zfp2');
  assert (j->>'final')::numeric = 50 and not (j->>'promo')::boolean, j::text;
end $$;
select set_config('request.jwt.claim.role', '', false);
reset role;
\echo 'noon final price tests passed'
-- 0077: stock split by inventory type
select set_config('request.jwt.claim.role', 'service_role', false);
insert into public.noon_daily_stock (sku, day, qty) values ('ZFP1', '2026-12-16', 7);
do $$ begin
  assert public.apply_noon_stock_types('2026-12-16', '[{"sku":"zfp1","types":{"Sellable":5,"Unsellable - Brand":2}}]') = 1;
  assert (select (types->>'Unsellable - Brand')::int from public.noon_daily_stock where sku = 'ZFP1' and day = '2026-12-16') = 2;
end $$;
select set_config('request.jwt.claim.role', '', false);
\echo 'stock types tests passed'
