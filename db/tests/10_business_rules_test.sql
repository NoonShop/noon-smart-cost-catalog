-- =====================================================================
-- Database tests — the scenarios listed in the requirements (Phase 4)
-- Run with psql -v ON_ERROR_STOP=1 ; any failed assertion stops the run.
-- =====================================================================
\set ON_ERROR_STOP 1
delete from public.hr_holidays;   -- the 2027 calendar comes with 0119; the tests count days by themselves
set client_min_messages = warning;

create schema test;
grant usage on schema test to authenticated, anon;

-- These scenarios test the import rules themselves, including barcodes coming from the file.
-- (Owner decision 2026-11-30: by default the barcode is NOT taken from Noon — see 14_product_history_test.)
update public.app_settings set value = 'true' where key = 'import_barcode_from_noon';

-- Runs a statement and checks that it fails with a message matching p_pattern
create function test.expect_error(p_sql text, p_pattern text) returns void language plpgsql as $$
begin
  begin
    execute p_sql;
  exception when others then
    if sqlerrm !~ p_pattern then
      raise exception 'Expected error matching "%" but got: %', p_pattern, sqlerrm;
    end if;
    return;
  end;
  raise exception 'Expected an error matching "%" but the statement succeeded: %', p_pattern, p_sql;
end $$;
grant execute on function test.expect_error(text, text) to authenticated, anon;

create function test.p(p_sku text) returns public.products language sql as $$
  select * from public.products where sku = p_sku
$$;
grant execute on function test.p(text) to authenticated;

-- ---------- Users ----------
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'admin@test'),
  ('00000000-0000-0000-0000-0000000000e1', 'editor@test'),
  ('00000000-0000-0000-0000-0000000000f1', 'viewer@test'),
  ('00000000-0000-0000-0000-0000000000b1', 'inactive@test');

do $$ begin
  assert (select count(*) from public.profiles where not active and role = 'viewer') = 4,
    'new sign-ups must get an inactive viewer profile';
end $$;

update public.profiles set role = 'admin',  active = true where email = 'admin@test';
update public.profiles set role = 'editor', active = true where email = 'editor@test';
update public.profiles set role = 'viewer', active = true where email = 'viewer@test';

-- =====================================================================
-- 1) Import as editor: shared barcode, missing barcode, duplicate SKU, bad price
-- =====================================================================
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e1', false);
set role authenticated;

do $$
declare rep jsonb;
begin
  rep := public.import_noon_catalog('excel', 'catalog_v1.xlsx', 'imports/catalog_v1.xlsx',
    '{"sku":"SKU","barcode":"Barcode"}',
    '[
      {"row_no":2, "sku":"N100A", "partner_sku":"P-100", "product_name":"Shampoo 400ml",  "barcode":"6281000000011",   "category":"Beauty", "noon_url":"https://noon.com/a", "noon_price":"49.00"},
      {"row_no":3, "sku":"N100B", "partner_sku":"P-101", "product_name":"Shampoo 400ml x2","barcode":"6281000000011.0", "category":"Beauty", "noon_url":"https://noon.com/b", "noon_price":"89.5"},
      {"row_no":4, "sku":"N200",  "partner_sku":"P-200", "product_name":"No barcode item", "barcode":"",                "category":"Home",   "noon_price":"10"},
      {"row_no":5, "sku":"N300",  "product_name":"Dup 1", "barcode":"111"},
      {"row_no":6, "sku":"n300",  "product_name":"Dup 2", "barcode":"222"},
      {"row_no":7, "sku":"N400",  "product_name":"Bad price", "barcode":"333", "noon_price":"abc"},
      {"row_no":8, "sku":"",      "product_name":"No SKU"},
      {"row_no":9, "sku":"N500",  "product_name":"Sci barcode", "barcode":"6.28E+12"}
    ]');
  assert rep->>'total' = '8', 'total rows';
  assert rep->>'new' = '3', format('new should be 3, got %s', rep);
  assert rep->>'errors' = '4', format('errors should be 4 (repeated SKU with different data + bad price + empty sku + sci barcode), got %s', rep);
  assert rep->>'merged' = '1', 'the second N300 row is folded into the first';
  assert (select error from public.import_row_results where sku = 'N300' and action = 'error') ~ 'ببيانات مختلفة.*الباركود: 111 / 222',
    'conflicting repeated SKU names the field and both values';
  assert rep->>'needs_cost' = '3', 'all new products need cost';

  assert (select count(*) from public.products) = 3, 'only valid rows inserted';
  assert (select count(*) from public.products where barcode = '6281000000011') = 2,
    'two SKUs share one barcode and stay separate records';
  assert (select match_status from public.products where sku = 'N200') = 'no_barcode', 'missing barcode → no_barcode';
  assert (select match_status from public.products where sku = 'N100A') = 'not_checked', 'new with barcode → not_checked';
  assert (select quantity from public.products where sku = 'N100A') = 1, 'default quantity = 1';
  assert (select noon_price from public.products where sku = 'N100B') = 89.50, 'price parsed';
  assert (select count(*) from public.noon_price_history) = 3, 'initial noon prices logged';
end $$;

-- =====================================================================
-- 2) Re-import the same file → nothing duplicated, all unchanged
-- =====================================================================
do $$
declare rep jsonb;
begin
  rep := public.import_noon_catalog('excel', 'catalog_v1.xlsx', null, '{}',
    '[
      {"sku":"N100A", "partner_sku":"P-100", "product_name":"Shampoo 400ml",  "barcode":"6281000000011", "category":"Beauty", "noon_url":"https://noon.com/a", "noon_price":"49.00"},
      {"sku":"N100B", "partner_sku":"P-101", "product_name":"Shampoo 400ml x2","barcode":"6281000000011", "category":"Beauty", "noon_url":"https://noon.com/b", "noon_price":"89.50"},
      {"sku":"N200",  "partner_sku":"P-200", "product_name":"No barcode item", "category":"Home", "noon_price":"10"}
    ]');
  assert rep->>'new' = '0' and rep->>'updated' = '0' and rep->>'unchanged' = '3' and rep->>'errors' = '0',
    format('re-import must be all unchanged, got %s', rep);
  assert (select count(*) from public.products) = 3, 'no duplicates after re-import';
  assert (select count(*) from public.noon_price_history) = 3, 'no price history when price unchanged';
end $$;

reset role;
select set_config('request.jwt.claim.role', '', false);

-- =====================================================================
-- 3) Cost refresh (engine / system): first match
-- =====================================================================
do $$
declare v_run bigint; v_res text; p public.products;
begin
  v_run := public.start_cost_run('manual');

  v_res := public.apply_cost_result(v_run, 'N100A', 'matched', null, 10.00, 'Units',
            'P00010', 10, 101, 'Osama Gendy', 7, '2026-10-01 10:00+00', 555, '[628100] Shampoo', '{}');
  assert v_res = 'cost_updated', 'first match updates cost';
  p := test.p('N100A');
  assert p.unit_price = 10 and p.gross_cost = 10 and p.final_cost = 10 and p.match_status = 'matched', 'cost set';
  assert p.cost_source_po = 'P00010' and p.cost_buyer_name = 'Osama Gendy', 'source stored';

  v_res := public.apply_cost_result(v_run, 'N200', 'no_barcode');
  assert v_res = 'review', 'no barcode → review';
  assert (test.p('N200')).unit_price is null and (test.p('N200')).review_reason is not null, 'no invented cost, reason shown';

  v_res := public.apply_cost_result(v_run, 'N100B', 'no_team_po');
  assert (test.p('N100B')).match_status = 'no_team_po' and (test.p('N100B')).unit_price is null, 'first run without PO → empty cost';

  perform public.finish_cost_run(v_run, 'completed');
  assert (select count(*) from public.cost_history where sku = 'N100A') = 1, 'one history row';
  assert (select counts->>'cost_updated' from public.cost_runs where id = v_run) = '1', 'run counts';
end $$;

-- =====================================================================
-- 4) Manual quantity + discount as editor (logged, unit price untouched)
-- =====================================================================
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e1', false);
set role authenticated;

do $$
declare p public.products;
begin
  p := public.set_product_quantity('N100A', 3);
  assert p.unit_price = 10 and p.gross_cost = 30 and p.final_cost = 30, 'gross = unit × quantity';

  p := public.set_product_discount('N100A', 10, 'percent');
  assert p.final_cost = 27, 'percent discount';
  assert p.unit_price = 10 and p.gross_cost = 30, 'discount never changes unit price / gross';

  p := public.set_product_discount('N100A', 5, 'fixed');
  assert p.final_cost = 25, 'fixed discount';

  perform test.expect_error($q$ select public.set_product_discount('N100A', 31, 'fixed') $q$, 'أكبر من إجمالي التكلفة');
  perform test.expect_error($q$ select public.set_product_discount('N100A', 101, 'percent') $q$, 'بين 0 و 100');
  perform test.expect_error($q$ select public.set_product_quantity('N100A', 0) $q$, '1 أو أكثر');
  perform test.expect_error($q$ select public.set_product_discount('N100A', 5, null) $q$, 'مع بعض');

  assert (select count(*) from public.cost_history where sku = 'N100A' and change_type = 'manual_quantity') = 1, 'qty logged';
  assert (select count(*) from public.cost_history where sku = 'N100A' and change_type = 'manual_discount') = 2, 'discounts logged';
  assert (select changed_by from public.cost_history where sku = 'N100A' order by id desc limit 1)
         = '00000000-0000-0000-0000-0000000000e1', 'who changed it';

  -- Manual Noon price does not touch cost or cost history
  perform public.set_noon_price('N100A', 55);
  assert (test.p('N100A')).noon_price = 55 and (test.p('N100A')).final_cost = 25, 'noon price independent of cost';
  assert (select count(*) from public.cost_history where sku = 'N100A') = 4, 'cost history unchanged by price edit';
  assert (select source from public.noon_price_history where sku = 'N100A' order by id desc limit 1) = 'manual', 'price history';
end $$;

-- =====================================================================
-- 5) Import again: cost / quantity / discount preserved; barcode change → review
-- =====================================================================
do $$
declare rep jsonb; p public.products;
begin
  rep := public.import_noon_catalog('excel', 'catalog_v2.xlsx', null, '{}',
    '[ {"sku":"N100A", "product_name":"Shampoo 400ml NEW", "barcode":"6281000000099", "noon_price":"52"},
       {"sku":"N200",  "barcode":"6281000000200"} ]');
  assert rep->>'updated' = '2', format('two updated, got %s', rep);
  p := test.p('N100A');
  assert p.product_name = 'Shampoo 400ml NEW' and p.barcode = '6281000000099' and p.noon_price = 52, 'catalog fields updated';
  assert p.unit_price = 10 and p.quantity = 3 and p.discount_type = 'fixed' and p.final_cost = 25, 'import never touches cost/qty/discount';
  assert p.match_status = 'barcode_changed', 'barcode change → review';
  assert p.category = 'Beauty', 'empty / missing cell does not erase stored value';
  assert (test.p('N200')).match_status = 'not_checked', 'barcode added → ready to check';
  assert (select count(*) from public.products) = 3, 'missing SKUs are not deleted';
  assert (select count(*) from public.cost_history where sku = 'N100A') = 4, 'import adds no cost history';
end $$;

-- =====================================================================
-- 6) Permissions
-- =====================================================================
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);  -- viewer
do $$ begin
  assert (select count(*) from public.products) = 3, 'viewer can read';
  perform test.expect_error($q$ select public.set_product_quantity('N100A', 2) $q$, 'صلاحية');
  perform test.expect_error($q$ select public.import_noon_catalog('excel', null, null, '{}', '[]') $q$, 'صلاحية');
  perform test.expect_error($q$ update public.products set unit_price = 1 $q$, 'permission denied');
  perform test.expect_error($q$ select public.start_cost_run('manual') $q$, 'permission denied');
end $$;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e1', false);  -- editor
do $$ begin
  perform test.expect_error($q$ select public.apply_cost_result(1, 'N100A', 'matched', null, 1, null, 'X', 1, 999) $q$, 'permission denied');
  perform test.expect_error($q$ insert into public.cost_history (product_id, sku, change_type, quantity) values (1, 'x', 'manual_quantity', 1) $q$, 'permission denied');
  perform test.expect_error($q$ insert into public.noon_buyers (display_name_ar) values ('x') $q$, 'row-level security');
end $$;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000b1', false);  -- inactive
do $$ begin
  assert (select count(*) from public.products) = 0, 'inactive user sees nothing';
  perform test.expect_error($q$ select public.set_product_quantity('N100A', 2) $q$, 'صلاحية');
end $$;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);  -- admin
do $$ begin
  insert into public.noon_buyers (display_name_ar) values ('مشتري تجريبي');
  perform public.set_user_role('00000000-0000-0000-0000-0000000000b1', 'viewer', true);
  perform test.expect_error($q$ select public.set_user_role('00000000-0000-0000-0000-0000000000a1', 'viewer', true) $q$, 'بنفسه');
end $$;

reset role;
select set_config('request.jwt.claim.role', 'anon', false);
set role anon;
do $$ begin
  perform test.expect_error($q$ select count(*) from public.products $q$, 'permission denied');
end $$;
reset role;
select set_config('request.jwt.claim.role', '', false);

-- =====================================================================
-- 7) Later refreshes: newer PO at same price, same PO again, price drop vs fixed discount,
--    failed search keeps old cost
-- =====================================================================
do $$
declare v_run bigint; v_res text; p public.products;
begin
  v_run := public.start_cost_run('scheduled');

  -- newer PO, same price → logged (owner decision)
  v_res := public.apply_cost_result(v_run, 'N100A', 'matched', null, 10.00, 'Units',
            'P00020', 20, 201, 'Hussein Shawky', 8, '2026-11-01 10:00+00', 555, '[628100] Shampoo');
  assert v_res = 'cost_updated', 'newer PO same price is a logged update';
  p := test.p('N100A');
  assert p.match_status = 'matched' and p.final_cost = 25 and p.cost_source_po = 'P00020', 'barcode_changed cleared by successful refresh; qty/discount kept';
  assert (select count(*) from public.cost_history where sku = 'N100A' and change_type = 'odoo_refresh') = 2, 'second refresh row';
  perform public.finish_cost_run(v_run, 'completed');

  -- same PO line again → no new history row
  v_run := public.start_cost_run('scheduled');
  v_res := public.apply_cost_result(v_run, 'N100A', 'matched', null, 10.00, 'Units',
            'P00020', 20, 201, 'Hussein Shawky', 8, '2026-11-01 10:00+00', 555, '[628100] Shampoo');
  assert v_res = 'cost_unchanged', 'same PO line → unchanged';
  assert (select count(*) from public.cost_history where sku = 'N100A' and change_type = 'odoo_refresh') = 2, 'no duplicate history';
  perform public.finish_cost_run(v_run, 'completed');

  -- price drops: unit 6 × qty 3 = 18 < fixed 25? fixed discount is 5 → still fine
  -- make it exceed: unit 1 × 3 = 3 < 5
  v_run := public.start_cost_run('scheduled');
  v_res := public.apply_cost_result(v_run, 'N100A', 'matched', null, 1.00, 'Carton',
            'P00030', 30, 301, 'Hussein Shawky', 8, '2026-11-20 10:00+00', 555, '[628100] Shampoo');
  p := test.p('N100A');
  assert p.unit_price = 1 and p.uom_name = 'Carton' and p.gross_cost = 3, 'new unit price + UoM stored as-is';
  assert p.final_cost is null and p.match_status = 'discount_exceeds_cost', 'no negative final cost → review';
  assert p.discount_value = 5 and p.quantity = 3, 'manual discount and quantity preserved';

  -- failed search afterwards keeps the stored cost
  v_res := public.apply_cost_result(v_run, 'N100B', 'barcode_not_in_odoo', 'custom reason');
  perform public.finish_cost_run(v_run, 'completed');
end $$;

-- Editor resolves the discount problem manually
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e1', false);
set role authenticated;
do $$
declare p public.products;
begin
  p := public.set_product_discount('N100A', 1, 'fixed');
  assert p.final_cost = 2 and p.match_status = 'matched', 'fixing the discount clears the review status';
  assert (select count(*) from public.v_review_products) = 1, 'review view lists remaining items';
  assert (public.dashboard_stats()->>'total_products') = '3', 'dashboard';
  assert (public.dashboard_stats()->>'with_cost') = '1', 'dashboard with cost';
end $$;
reset role;
select set_config('request.jwt.claim.role', '', false);

do $$
declare v_run bigint;
begin
  -- a matched product whose next search fails keeps its cost
  v_run := public.start_cost_run('scheduled');
  perform public.apply_cost_result(v_run, 'N100A', 'no_team_po');
  assert (test.p('N100A')).final_cost = 2 and (test.p('N100A')).unit_price = 1, 'failed search never erases cost';
  assert (test.p('N100A')).match_status = 'no_team_po', 'but it is flagged with the reason';
  perform public.finish_cost_run(v_run, 'completed');
  perform test.expect_error(format($q$ select public.apply_cost_result(%s, 'N100A', 'no_team_po') $q$, v_run), 'منتهية');
end $$;

-- =====================================================================
-- 8) Audit tables are append-only, products cannot be deleted (even by the owner role)
-- =====================================================================
do $$ begin
  perform test.expect_error($q$ update public.cost_history set new_final_cost = 0 $q$, 'سجل تدقيق');
  perform test.expect_error($q$ delete from public.cost_history $q$, 'سجل تدقيق');
  perform test.expect_error($q$ truncate public.cost_history cascade $q$, 'سجل تدقيق');
  perform test.expect_error($q$ delete from public.noon_price_history $q$, 'سجل تدقيق');
  perform test.expect_error($q$ delete from public.products where sku = 'N200' $q$, 'سجل تدقيق');
  perform test.expect_error($q$ delete from public.cost_run_results $q$, 'سجل تدقيق');
end $$;

-- =====================================================================
-- 9) Noon API price by partner_sku
-- =====================================================================
do $$ begin
  assert public.apply_noon_api_price('P-101', 91) = 'updated', 'api price';
  assert public.apply_noon_api_price('P-101', 91) = 'unchanged', 'same api price';
  assert public.apply_noon_api_price('NOPE', 1) = 'not_found', 'unknown partner sku';
  assert (select source from public.noon_price_history where sku = 'N100B' order by id desc limit 1) = 'api', 'api source logged';
end $$;

-- =====================================================================
-- 10) calc_final_cost edge cases
-- =====================================================================
do $$
declare c record;
begin
  select * into c from public.calc_final_cost(null, 2, 10, 'percent');
  assert c.gross_cost is null and c.final_cost is null and c.error_code is null, 'no cost yet is not an error';
  select * into c from public.calc_final_cost(12.3456, 2, 100, 'percent');
  assert c.gross_cost = 24.6912 and c.final_cost = 0, '100% discount allowed';
  select * into c from public.calc_final_cost(10, 2, 20, 'fixed');
  assert c.final_cost = 0 and c.error_code is null, 'fixed discount equal to gross allowed';
end $$;

\echo 'ALL DATABASE TESTS PASSED'
