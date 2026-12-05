-- =====================================================================
-- Tests for 0010: editing product details + manual (locked) cost
-- Runs after 10_business_rules_test.sql (reuses its users, products and test helpers).
-- =====================================================================
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;

insert into public.products (sku, product_name, barcode, quantity, discount_value, discount_type)
values ('E100', 'Cream', '6281000000999', 2, 10, 'percent'),
       ('E200', 'Soap',  '6281000000888', 1, 5,  'fixed');

-- ---------- as viewer: everything refused ----------
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
set role authenticated;
select test.expect_error($$select public.update_product_details('E100', null, 'X', '6281000000999', null, null)$$, 'صلاحية');
select test.expect_error($$select public.set_manual_cost('E100', 5)$$, 'صلاحية');
select test.expect_error($$select public.unlock_manual_cost('E100')$$, 'صلاحية');
select test.expect_error($$insert into public.product_edits (product_id, sku, changes) values (1, 'x', '{}')$$, 'permission denied');

-- ---------- as editor ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e1', false);

do $$
declare p public.products;
begin
  -- details edit, logged
  p := public.update_product_details('e100', 'PS-1', '  Cream   200ml ', '6281000000999', 'Skin', 'https://noon.com/x');
  assert p.product_name = 'Cream 200ml' and p.partner_sku = 'PS-1' and p.category = 'Skin' and p.sku = 'E100', 'details saved, SKU unchanged';
  assert (select count(*) from public.product_edits where sku = 'E100') = 1, 'edit logged';
  assert (select changes ? 'product_name' and not changes ? 'barcode' from public.product_edits where sku = 'E100'), 'only changed fields logged';

  -- no change → no new log row
  perform public.update_product_details('E100', 'PS-1', 'Cream 200ml', '6281000000999', 'Skin', 'https://noon.com/x');
  assert (select count(*) from public.product_edits where sku = 'E100') = 1, 'no-op edit not logged';

  -- manual cost: 12.5 x 2 pieces - 10% = 22.5, locked, logged
  p := public.set_manual_cost('E100', 12.5, 'سعر من المورد');
  assert p.unit_price = 12.5 and p.gross_cost = 25 and p.final_cost = 22.5, 'manual cost computed with qty + discount';
  assert p.cost_locked and p.match_status = 'manual_cost' and p.review_reason is null, 'locked, own status';
  assert not public.is_review_status(p.match_status), 'manual cost is not a review item';
  assert (select count(*) from public.cost_history where sku = 'E100' and change_type = 'manual_cost' and note = 'سعر من المورد') = 1, 'manual cost logged';

  -- quantity change still recalculates the locked cost
  p := public.set_product_quantity('E100', 4);
  assert p.final_cost = 45 and p.unit_price = 12.5 and p.cost_locked, 'quantity works on manual cost';

  -- barcode change on a locked product keeps it locked (no review)
  p := public.update_product_details('E100', 'PS-1', 'Cream 200ml', '6281000000777', 'Skin', 'https://noon.com/x');
  assert p.match_status = 'manual_cost' and p.cost_locked and p.unit_price = 12.5, 'barcode change does not unlock';

  -- fixed discount larger than the manual cost → refused
  perform test.expect_error($q$select public.set_manual_cost('E200', 3)$q$, 'الخصم الثابت');
  assert (test.p('E200')).unit_price is null and not (test.p('E200')).cost_locked, 'nothing saved on refusal';

  perform test.expect_error($q$select public.set_manual_cost('E200', -1)$q$, '0 أو أكبر');
  perform test.expect_error($q$select public.update_product_details('E200', null, 'Soap', null, null, 'noon.com/x')$q$, 'http');
  perform test.expect_error($q$select public.update_product_details('E200', null, 'Soap', '6.28E+12', null, null)$q$, 'علمية|E\+|باركود');

  -- clearing the barcode of an unlocked product → no_barcode
  p := public.update_product_details('E200', null, 'Soap', '', null, null);
  assert p.barcode is null and p.match_status = 'no_barcode', 'cleared barcode → no_barcode';
end $$;

reset role;
select set_config('request.jwt.claim.role', '', false);

-- ---------- cost refresh never changes a locked cost ----------
do $$
declare v_run bigint; v_res text; p public.products;
begin
  v_run := public.start_cost_run('manual');
  v_res := public.apply_cost_result(v_run, 'E100', 'matched', null, 99.00, 'Units',
            'P09999', 99, 9901, 'Osama Gendy', 7, '2026-11-01 10:00+00', 777, '[x] Cream', '{}');
  assert v_res = 'skipped_locked', 'locked product skipped';
  p := test.p('E100');
  assert p.unit_price = 12.5 and p.final_cost = 45 and p.cost_source_po is null and p.match_status = 'manual_cost', 'manual cost untouched';
  assert (select details->>'odoo_unit_price' from public.cost_run_results where cost_run_id = v_run and sku = 'E100') = '99.00', 'what Odoo said is kept for reference';

  v_res := public.apply_cost_result(v_run, 'E200', 'no_barcode');
  assert v_res = 'review', 'unlocked products go through the normal rules';
  perform public.finish_cost_run(v_run, 'completed');
  assert (select count(*) from public.cost_history where sku = 'E100' and change_type = 'odoo_refresh') = 0, 'no odoo history for locked';
end $$;

-- ---------- unlock: Odoo takes over at the next refresh ----------
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare p public.products;
begin
  p := public.unlock_manual_cost('E100');
  assert not p.cost_locked and p.match_status = 'not_checked' and p.unit_price = 12.5, 'unlocked, cost kept until refresh';
  assert (select count(*) from public.cost_history where sku = 'E100' and change_type = 'manual_cost_unlock') = 1, 'unlock logged';
end $$;
reset role;
select set_config('request.jwt.claim.role', '', false);

do $$
declare v_run bigint; v_res text; p public.products;
begin
  v_run := public.start_cost_run('manual');
  v_res := public.apply_cost_result(v_run, 'E100', 'matched', null, 99.00, 'Units',
            'P09999', 99, 9901, 'Osama Gendy', 7, '2026-11-01 10:00+00', 777, '[x] Cream', '{}');
  assert v_res = 'cost_updated', 'after unlock Odoo updates the cost';
  p := test.p('E100');
  assert p.unit_price = 99 and p.match_status = 'matched' and p.cost_source_po = 'P09999', 'Odoo cost applied';
  perform public.finish_cost_run(v_run, 'completed');
end $$;

-- history is still append-only
select test.expect_error($$delete from public.product_edits$$, '.');
select test.expect_error($$select app_private.apply_cost_result_core(1, 'E100', 'matched')$$, '.');

\echo 'PRODUCT EDIT TESTS PASSED'
