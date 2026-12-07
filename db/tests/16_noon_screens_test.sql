-- =====================================================================
-- Tests for 0022: Noon numbers per product, catalog filters/sorts, one product's Noon page, history search.
-- Runs after 15 (reuses its Noon data: N100A sold 2+1+3 units 2026-11-27..29, Buy Box 100 → 40, FBN stock 4).
-- =====================================================================
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;

-- the Noon numbers per product are computed after every sync (0035); the tests wrote data directly
reset role;
select app_private.refresh_noon_stats();

select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);   -- viewer
set role authenticated;

do $$
declare s record; r record; j jsonb; n int;
begin
  select * into s from public.v_noon_product_stats where k = 'N100A';
  assert s.sales_last_day = '2026-11-29' and s.units_30 = 6 and s.units_prev_30 = 0, format('sales %s', s);
  assert s.buy_box_state = 'partial' and s.buy_box_pct = 40, format('buy box %s', s);
  assert s.stock_day = '2026-11-29' and s.stock_qty = 4 and s.listed, format('stock %s', s);
  assert (select stock_qty from public.v_noon_product_stats where k = 'N200') = 0, 'missing from the stock day = 0';

  -- catalog: Noon filters combine with the others
  select * into r from public.search_products('{"buy_box":"partial"}') where sku = 'N100A';
  assert found and r.units_30 = 6 and r.buy_box_state = 'partial' and r.stock_qty = 4 and r.noon_listed, format('row %s', r);
  assert exists (select 1 from public.search_products('{"noon_sales":"up"}') where sku = 'N100A'), 'sales up';
  assert not exists (select 1 from public.search_products('{"noon_sales":"none"}') where sku = 'N100A'), 'it sells';
  assert not exists (select 1 from public.search_products('{"fbn_stock":"out"}') where sku = 'N100A'), 'has stock';
  assert exists (select 1 from public.search_products('{"fbn_stock":"in","buy_box":"partial","noon_listing":"listed"}') where sku = 'N100A'), 'combined';
  assert exists (select 1 from public.search_products('{"noon_listing":"not_on_noon"}') where sku = 'H100'), 'not on Noon';
  assert not exists (select 1 from public.search_products('{"noon_listing":"not_on_noon"}') where sku = 'N100A'), 'on Noon';
  assert not exists (select 1 from public.search_products('{"buy_box":"winning"}') where sku = 'N100A'), 'not winning';
  assert exists (select 1 from public.search_products('{"buy_box":"not_winning"}') where sku = 'N100A'), 'not the Buy Box owner';
  select sku into r from public.search_products('{}', 1, 0, 'units_30');
  assert r.sku = 'N100A', format('best seller first, got %s', r);
  select total_count into n from public.search_products('{}', 1, 0, 'sku');
  assert n = (select count(*) from public.products), 'no filter = every product';

  -- one product on Noon
  j := public.noon_product('n100a');
  assert j->'offer'->>'sku' = 'N100A' and (j->'stats'->>'units_30')::int = 6, format('offer/stats %s', j->'stats');
  assert jsonb_array_length(j->'daily') = 90, 'last 90 days, one row a day';
  assert (j->'daily'->89->>'day') = '2026-11-29' and (j->'daily'->89->>'stock')::int = 4 and (j->'daily'->89->>'units')::int = 3, format('last day %s', j->'daily'->89);
  assert (j->'daily'->87->>'stock') is null, 'no stock report that day → unknown, not 0';
  assert jsonb_array_length(j->'changes') >= 4 and (j->'changes'->0->>'day') >= (j->'changes'->-1->>'day'), 'history newest first';
  assert public.noon_product('NOPE')->'offer' = 'null'::jsonb, 'unknown SKU';

  -- history of many products (reports)
  select count(*) into n from public.search_noon_changes('{"fields":["buy_box"]}');
  assert n = 1, format('one Buy Box line, got %s', n);
  select count(*) into n from public.search_noon_changes('{"q":"z9","day_from":"2026-11-30","day_to":"2026-11-30"}');
  assert n = 1, format('Z9 unlisted that day, got %s', n);
end $$;
reset role;

-- not signed in: nothing
set role anon;
do $$
begin
  perform test.expect_error($q$select public.noon_product('N100A')$q$, 'permission denied');
  perform test.expect_error($q$select * from public.v_noon_product_stats$q$, 'permission denied');
end $$;
reset role;

-- signed in but not an active member (0036: the functions check it themselves): nothing comes back
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000dead', false);
set role authenticated;
do $$
begin
  assert public.noon_product('N100A') is null, 'a non-member read a Noon page';
  assert not exists (select 1 from public.search_products('{}')), 'a non-member searched the catalog';
end $$;
reset role;
select set_config('request.jwt.claim.role', '', false);

\echo 'NOON SCREENS TESTS PASSED'
