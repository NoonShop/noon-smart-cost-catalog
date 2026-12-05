-- =====================================================================
-- Tests for 0016 + 0017: barcode not taken from Noon, combined product search, problem flags.
-- (0017: the site no longer records product history — that history will come from Noon.)
-- Runs after 10..13 (reuses their users: admin a1, editor e1, editor2 e2 (quantity/discount only)).
-- =====================================================================
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;

-- owner decision: the barcode is never taken from the Noon API; files uploaded by hand do set it (0019)

select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e1', false);
set role authenticated;

do $$
declare rep jsonb; p public.products;
begin
  -- 1) Noon API sync: product added without the Noon barcode
  rep := public.import_noon_catalog('api', 'noon-api', null, '{"sku":"sku","barcode":"Barcode"}',
    '[{"row_no":2, "sku":"H100", "product_name":"History item", "barcode":"6299990000001", "category":"Beauty", "noon_price":"30"}]');
  assert rep->>'new' = '1', format('imported, got %s', rep);
  p := test.p('H100');
  assert p.barcode is null, 'barcode from Noon is ignored';
  assert p.match_status = 'no_barcode', 'no barcode until typed in by hand';
  assert (select column_mapping ? 'barcode' from public.import_runs where id = (rep->>'import_run_id')::bigint) = false,
    'barcode mapping dropped';

  -- 2) next API sync changes the name; the barcode is still not taken
  rep := public.import_noon_catalog('api', 'noon-api', null, '{}',
    '[{"row_no":2, "sku":"H100", "product_name":"History item v2", "barcode":"6299990000009", "noon_price":"30"}]');
  assert (test.p('H100')).product_name = 'History item v2' and (test.p('H100')).barcode is null, 'name updated, no barcode';

  -- 3) the user types the barcode in
  perform public.update_product_details('H100', null, 'History item v2', '6299990000777', 'Beauty', null);
  assert (test.p('H100')).barcode = '6299990000777' and (test.p('H100')).match_status = 'not_checked', 'manual barcode';
  perform public.set_noon_price('H100', 35);

  -- 3b) the team's own file (catalog exported from the site + barcodes typed in) sets the barcode
  rep := public.import_noon_catalog('excel', 'catalog-with-barcodes.xlsx', null, '{"sku":"SKU","barcode":"Barcode"}',
    '[{"row_no":2, "sku":"H200", "product_name":"Own file item", "barcode":"6299990000200"}]');
  assert (test.p('H200')).barcode = '6299990000200' and (test.p('H200')).match_status = 'not_checked', 'barcode from own file';
end $$;

-- 4) the cost engine (Odoo)
reset role;
select set_config('request.jwt.claim.role', '', false);
do $$
declare v_run bigint;
begin
  v_run := public.start_cost_run('manual');
  perform public.apply_cost_result(v_run, 'H100', 'matched', null, 12.5, 'Units', 'P0900', 900, 9001,
                                   'Islam', 27, '2026-11-01 10:00+00', 77, '[629] History', '{}', 'Vendor X', 3, 40);
  perform public.finish_cost_run(v_run, 'completed');
  assert (test.p('H100')).cost_vendor_name = 'Vendor X', 'cost + vendor stored';
end $$;

-- 5) editor2 changes the quantity; combined search
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e2', false);
set role authenticated;
do $$
declare r record; n int;
begin
  perform public.set_product_quantity('H100', 2);

  select * into r from public.search_products('{"q":"H100"}') limit 1;
  assert r.total_count = 1 and r.final_cost = 25 and r.noon_price_source = 'manual', 'final cost + price source';
  assert (r.cost_po_qty)::numeric = 40, 'PO quantity';
  assert not ('no_barcode' = any (r.problems)) and not ('no_cost' = any (r.problems)), 'no problems for H100';
  select count(*) into n from public.search_products('{"problems":["no_noon_price"],"q":"H100"}');
  assert n = 0, 'H100 has a Noon price';
  select count(*) into n from public.search_products('{"cost":"with","cost_source":"team","q":"H100"}');
  assert n = 1, 'cost from a team PO';
  select count(*) into n from public.search_products('{"cost_source":"manual","q":"H100"}');
  assert n = 0, 'not a manual cost';
  select count(*) into n from public.search_products(format('{"added_from":"%s","q":"H100"}', current_date)::jsonb);
  assert n = 1, 'added today';
  select count(*) into n from public.search_products('{"added_to":"2000-01-01"}');
  assert n = 0, 'nothing added before 2000';
  select count(*) into n from public.search_products(format('{"cost_updated_from":"%s","q":"H100"}', current_date)::jsonb);
  assert n = 1, 'cost updated today';
  select count(*) into n from public.search_products('{"cost_updated_to":"2000-01-01","q":"H100"}');
  assert n = 0, 'cost not updated before 2000';
  select count(*) into n from public.search_products('{"has_problem":true,"q":"H100"}');
  assert n = 0, 'no problem';
  select sku into r from public.search_products('{}', 1, 0, 'cost_updated') limit 1;
  assert r.sku is not null, 'sort by cost update';
end $$;

-- 6) the site no longer records product history (it will come from Noon); old rows are kept
reset role;
select set_config('request.jwt.claim.role', '', false);
do $$
begin
  assert not exists (select 1 from pg_trigger where tgname = 'products_history'), 'history trigger removed';
  assert not exists (select 1 from public.product_events e join public.products p on p.id = e.product_id where p.sku = 'H100'),
    'nothing recorded for a new product';
  perform test.expect_error($q$truncate public.product_events$q$, 'سجل تدقيق');
end $$;

-- 7) anonymous users cannot search
set role anon;
do $$
begin
  perform test.expect_error($q$select * from public.search_products('{}')$q$, 'permission denied');
end $$;
reset role;

\echo 'PRODUCT SEARCH TESTS PASSED'
