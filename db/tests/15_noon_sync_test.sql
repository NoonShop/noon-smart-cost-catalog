-- =====================================================================
-- Tests for 0020: daily Noon sync — offers + history lines, sales/Buy Box, stock, orders, fees.
-- Runs after 10..14 (system role = no JWT).
-- =====================================================================
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
select set_config('request.jwt.claim.role', '', false);

do $$
declare v_run bigint; res jsonb; n int; c record;
begin
  v_run := public.start_noon_sync('manual');
  perform test.expect_error($q$select public.start_noon_sync('manual')$q$, 'شغالة بالفعل');

  -- day 1: first time seen → stored, no history lines
  res := public.apply_noon_offers(v_run, '2026-11-29',
    '[{"sku":"N100A","partner_sku":"P-100","title":"Shampoo","price":"25","sale_price":"21.4","sale_start":"2026-11-30","sale_end":"2032-01-01","active_price":"21.4","is_active":"true","noon_status":"live","stock_fbn_net":"5"},
      {"sku":"Z9","title":"Only on Noon","price":"10","is_active":"1"}]', true);
  assert res->>'new' = '2' and res->>'history_lines' = '0', format('first sight: %s', res);
  assert (select count(*) from public.noon_product_changes) = 0, 'no history on first sight';

  -- day 2: sale price changed, Z9 gone from the live catalog
  res := public.apply_noon_offers(v_run, '2026-11-30',
    '[{"sku":"n100a","partner_sku":"P-100","title":"","price":"25","sale_price":"22","sale_start":"2026-11-30","sale_end":"2032-01-02","active_price":"22","is_active":"true","noon_status":"live","stock_fbn_net":"5"}]', true);
  assert res->>'changed' = '1' and res->>'unlisted' = '1', format('day 2: %s', res);
  select * into c from public.noon_product_changes where sku = 'N100A' and field = 'sale_price';
  assert c.old_value = '21.40' and c.new_value = '22.00' and c.day = '2026-11-30' and c.product_id is not null, format('sale price line %s', c);
  assert exists (select 1 from public.noon_product_changes where sku = 'N100A' and field = 'sale_end' and new_value = '2032-01-02'), 'sale end';
  assert not exists (select 1 from public.noon_product_changes where field = 'title'), 'empty title from Noon keeps the old one';
  assert (select title from public.noon_offers where sku = 'N100A') = 'Shampoo', 'title kept';
  assert exists (select 1 from public.noon_product_changes where sku = 'Z9' and field = 'listed' and new_value = 'false' and product_id is null), 'unlisted';

  -- same data again → nothing new
  select count(*) into n from public.noon_product_changes;
  res := public.apply_noon_offers(v_run, '2026-11-30',
    '[{"sku":"N100A","partner_sku":"P-100","title":"Shampoo","price":"25","sale_price":"22","sale_start":"2026-11-30","sale_end":"2032-01-02","active_price":"22","is_active":"true","noon_status":"live","stock_fbn_net":"5"}]', true);
  assert (select count(*) from public.noon_product_changes) = n, 'no duplicate lines';

  -- sales + Buy Box: history line only when the state changes
  res := public.apply_noon_sales(v_run, '[
    {"sku":"N100A","day":"2026-11-27","your_visitors":"10","gross_units":"2","buy_box_pct":"100"},
    {"sku":"N100A","day":"2026-11-28","your_visitors":"12","gross_units":"1","buy_box_pct":"100"},
    {"sku":"N100A","day":"2026-11-29","your_visitors":"9","gross_units":"","buy_box_pct":"40"}]');
  assert res->>'rows' = '3', 'sales rows';
  assert (select count(*) from public.noon_product_changes where field = 'buy_box') = 1, 'one Buy Box change';
  assert exists (select 1 from public.noon_product_changes where field = 'buy_box' and old_value = 'winning' and new_value = 'partial' and day = '2026-11-29'), 'winning → partial';
  -- re-reading a day replaces its numbers, no duplicate row
  perform public.apply_noon_sales(v_run, '[{"sku":"N100A","day":"2026-11-29","your_visitors":"11","gross_units":"3","buy_box_pct":"40"}]');
  assert (select gross_units from public.noon_daily_sales where sku = 'N100A' and day = '2026-11-29') = 3, 'day re-read';
  assert (select count(*) from public.noon_product_changes where field = 'buy_box') = 1, 'still one Buy Box change';
  -- old history read in without lines
  perform public.apply_noon_sales(v_run, '[{"sku":"N100A","day":"2026-06-01","buy_box_pct":"0"}]', false);
  assert (select count(*) from public.noon_product_changes where field = 'buy_box') = 1, 'backfill writes no lines';

  -- stock
  perform public.apply_noon_stock(v_run, '2026-11-28', '[{"sku":"N100A","qty":5,"warehouses":2},{"sku":"N200","qty":3}]');
  perform public.apply_noon_stock(v_run, '2026-11-29', '[{"sku":"N100A","qty":4,"warehouses":2}]');
  assert exists (select 1 from public.noon_product_changes where sku = 'N100A' and field = 'stock' and old_value = '5' and new_value = '4'), 'stock change';
  assert exists (select 1 from public.noon_product_changes where sku = 'N200' and field = 'stock' and new_value = '0'), 'missing → 0';
  assert (select qty from public.noon_daily_stock where sku = 'N200' and day = '2026-11-29') = 0, 'stored 0';

  -- orders + fees
  res := public.apply_noon_orders(v_run, '[{"item_nr":"I1","order_nr":"O1","sku":"N100A","item_status":"shipped","order_placed_at":"2026-11-29 10:00:00","is_fulfilled_by_noon":"true"}]');
  perform public.apply_noon_orders(v_run, '[{"item_nr":"I1","order_nr":"O1","sku":"N100A","item_status":"delivered","delivered_at":"2026-11-30 12:00:00"}]');
  assert (select item_status from public.noon_orders where item_nr = 'I1') = 'delivered', 'order status updated';
  res := public.apply_noon_fees(v_run, '[{"reference_nr":"R1","item_nr":"I1","transaction_type":"Order","sku":"N100A","net_proceeds":"15.5","referral_fee":"-3.2","total":"15.5"}]');
  perform public.apply_noon_fees(v_run, '[{"reference_nr":"R1","item_nr":"I1","transaction_type":"Order","sku":"N100A","net_proceeds":"99"}]');
  assert (select net_proceeds from public.noon_item_fees where item_nr = 'I1') = 15.5, 'fee lines are not overwritten';

  perform public.finish_noon_sync(v_run, 'completed', '{"ok":1}');
  assert (select status from public.noon_sync_runs where id = v_run) = 'completed', 'finished';

  perform test.expect_error($q$update public.noon_product_changes set new_value = 'x'$q$, 'سجل تدقيق');
end $$;

-- members can read; they cannot write
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
set role authenticated;
do $$
begin
  assert (select count(*) from public.noon_product_changes) > 0, 'viewer reads history';
  perform test.expect_error($q$select public.start_noon_sync('manual')$q$, 'permission denied');
  perform test.expect_error($q$insert into public.noon_offers (sku) values ('x')$q$, 'permission denied');
end $$;
reset role;
select set_config('request.jwt.claim.role', '', false);

\echo 'NOON SYNC TESTS PASSED'
