-- =====================================================================
-- Tests for 0012: files where a SKU repeats (Noon FBN inventory: one row per warehouse/batch)
-- =====================================================================
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;

select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e1', false);
set role authenticated;

do $$
declare rep jsonb; p public.products;
begin
  rep := public.import_noon_catalog('excel', 'fbn_inventory.csv', null, '{}',
    '[
      {"row_no":2,  "sku":"F100", "product_name":"Perfume", "barcode":"6299000000001", "category":"Beauty", "noon_price":"120"},
      {"row_no":3,  "sku":"F100", "product_name":"Perfume", "barcode":"6299000000001", "category":"Beauty", "noon_price":"120.00"},
      {"row_no":4,  "sku":"f100", "product_name":"",        "barcode":"6299000000001", "category":"",       "noon_price":"#N/A"},
      {"row_no":5,  "sku":"F200", "product_name":"Soap",    "barcode":"6299000000002", "noon_price":"#N/A"},
      {"row_no":6,  "sku":"F200", "product_name":"Soap",    "barcode":"6299000000002", "noon_price":"#N/A"},
      {"row_no":7,  "sku":"F300", "product_name":"Mixed",   "barcode":"6299000000003"},
      {"row_no":8,  "sku":"F300", "product_name":"Mixed",   "barcode":"6299000000099"},
      {"row_no":9,  "sku":"F400", "product_name":"Single",  "barcode":"6299000000004", "noon_price":"#VALUE!"},
      {"row_no":10, "sku":"F500", "product_name":"Price differs", "barcode":"6299000000005", "noon_price":"10"},
      {"row_no":11, "sku":"F500", "product_name":"Price differs", "barcode":"6299000000005", "noon_price":"12"}
    ]');
  assert rep->>'total' = '10', format('total = rows in file, got %s', rep);
  assert rep->>'new' = '3', format('F100, F200, F400 created, got %s', rep);
  assert rep->>'errors' = '2', format('F300 and F500 rejected (different barcode / price), got %s', rep);
  assert rep->>'merged' = '5', format('2 + 1 + 1 + 1 extra rows merged, got %s', rep);
  assert rep->>'price_ignored' = '4', format('#N/A ×3 and #VALUE! ×1 ignored, got %s', rep);

  p := test.p('F100');
  assert p.product_name = 'Perfume' and p.category = 'Beauty' and p.noon_price = 120, 'merged row keeps the agreed values';
  assert (select count(*) from public.products where upper(sku) = 'F100') = 1, 'one product for the repeated SKU';
  assert (select count(*) from public.import_row_results r join public.import_runs i on i.id = r.import_run_id
           where i.file_name = 'fbn_inventory.csv' and r.sku ilike 'F100') = 1, 'one result row per merged SKU';
  p := test.p('F200');
  assert p.noon_price is null and p.barcode = '6299000000002', '#N/A price → imported without a price';
  assert (test.p('F400')).noon_price is null, 'single row with Excel error price still imported';
  assert test.p('F300') is null or (test.p('F300')).sku is null, 'conflicting barcodes → not imported';
  assert (select error from public.import_row_results where sku = 'F300') ~ 'متكرر 2 مرة.*الباركود',
    'error explains the conflicting field';
  assert (select error from public.import_row_results where sku = 'F500') ~ 'السعر: 10.00 / 12.00', 'price conflict shown';

  -- same file again → nothing new, all unchanged, nothing duplicated
  rep := public.import_noon_catalog('excel', 'fbn_inventory.csv', null, '{}',
    '[
      {"row_no":2, "sku":"F100", "product_name":"Perfume", "barcode":"6299000000001", "noon_price":"120"},
      {"row_no":3, "sku":"F100", "product_name":"Perfume", "barcode":"6299000000001", "noon_price":"120"}
    ]');
  assert rep->>'new' = '0' and rep->>'unchanged' = '1' and rep->>'merged' = '1', format('re-import, got %s', rep);
end $$;

reset role;
select set_config('request.jwt.claim.role', '', false);

\echo 'REPEATED SKU IMPORT TESTS PASSED'
