-- =====================================================================
-- Tests for 0031: an inbound transfer is split between SKUs that share a barcode,
-- by each SKU's sales in the 90 days before the transfer (equal split when none of them sold).
-- Uses the reference day of 19_movement_test (2027-06-30); its own products S1.. and E1..
-- =====================================================================
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
select set_config('request.jwt.claim.role', '', false);

create function pg_temp.mv(p_sku text) returns public.product_movement language sql as $$
  select m.* from public.product_movement m join public.products p on p.id = m.product_id where p.sku = p_sku
$$;

do $$
declare R date := '2027-06-30'; m public.product_movement; j jsonb;
begin
  perform public.import_noon_catalog('excel', 'shared.xlsx', null, '{}', jsonb_build_array(
    jsonb_build_object('row_no', 2, 'sku', 'S1', 'product_name', 'Shared 1', 'barcode', 'SB1'),
    jsonb_build_object('row_no', 3, 'sku', 'S2', 'product_name', 'Shared 2', 'barcode', 'SB1'),
    jsonb_build_object('row_no', 4, 'sku', 'S3', 'product_name', 'Shared 3 (never sells)', 'barcode', 'SB1'),
    jsonb_build_object('row_no', 5, 'sku', 'E1', 'product_name', 'Equal 1', 'barcode', 'SB2'),
    jsonb_build_object('row_no', 6, 'sku', 'E2', 'product_name', 'Equal 2', 'barcode', 'SB2')));
  insert into public.noon_daily_stock (sku, day, qty)
  values ('S1', R, 10), ('S2', R, 10), ('S3', R, 10), ('E1', R, 10), ('E2', R, 10);

  -- 90 days before the transfer (day R-20): S1 sold 30, S2 sold 10, S3 nothing
  insert into public.noon_daily_sales (sku, day, gross_units) values ('S1', R - 60, 30), ('S2', R - 50, 10), ('S1', R - 5, 1);
  -- an old sale of S2 outside the 90-day window does not count
  insert into public.noon_daily_sales (sku, day, gross_units) values ('S2', R - 150, 500);

  perform public.apply_odoo_noon_transfers(jsonb_build_array(
    jsonb_build_object('move_id', 7001, 'direction', 'in', 'done_at', ((R - 20) + time '09:00') at time zone 'Asia/Riyadh',
                       'barcode', 'SB1', 'qty', 60, 'uom', 'Units'),
    jsonb_build_object('move_id', 7002, 'direction', 'in', 'done_at', ((R - 20) + time '11:00') at time zone 'Asia/Riyadh',
                       'barcode', 'SB1', 'qty', 40, 'uom', 'Units'),
    jsonb_build_object('move_id', 7003, 'direction', 'in', 'done_at', ((R - 10) + time '09:00') at time zone 'Asia/Riyadh',
                       'barcode', 'SB2', 'qty', 100, 'uom', 'Units')));
  perform public.refresh_movement();

  -- 100 units on day R-20 (two moves the same day), split 30 : 10 : 0
  m := pg_temp.mv('S1'); assert m.last_in_day = R - 20 and m.last_in_qty = 75, format('S1 gets 3/4 %s', m);
  m := pg_temp.mv('S2'); assert m.last_in_day = R - 20 and m.last_in_qty = 25, format('S2 gets 1/4 %s', m);
  -- S3 sold nothing while the others sold: no share of that transfer → not judged by it
  m := pg_temp.mv('S3'); assert m.last_in_day is null and m.stag_status = 'no_transfer', format('S3 gets nothing %s', m);
  -- nobody sold before the SB2 transfer: equal split, and still "recent"
  m := pg_temp.mv('E1'); assert m.last_in_qty = 50 and m.stag_status = 'recent', format('E1 half %s', m);
  m := pg_temp.mv('E2'); assert m.last_in_qty = 50 and m.stag_status = 'recent', format('E2 half %s', m);

  -- inventory adjustments into the Noon store (0032/0033): 2 units is a count correction, 5 units is an arrival
  perform public.import_noon_catalog('excel', 'adj.xlsx', null, '{}', jsonb_build_array(
    jsonb_build_object('row_no', 2, 'sku', 'A1', 'product_name', 'Adjusted small', 'barcode', 'AB1'),
    jsonb_build_object('row_no', 3, 'sku', 'A2', 'product_name', 'Adjusted big', 'barcode', 'AB2')));
  insert into public.noon_daily_stock (sku, day, qty) values ('A1', R, 10), ('A2', R, 10);
  perform public.apply_odoo_noon_transfers(jsonb_build_array(
    jsonb_build_object('move_id', 7101, 'direction', 'in', 'source', 'showroom', 'barcode', 'AB1', 'qty', 20,
                       'done_at', ((R - 200) + time '09:00') at time zone 'Asia/Riyadh'),
    jsonb_build_object('move_id', 7102, 'direction', 'in', 'source', 'adjustment', 'barcode', 'AB1', 'qty', 2,
                       'done_at', ((R - 5) + time '09:00') at time zone 'Asia/Riyadh'),
    jsonb_build_object('move_id', 7103, 'direction', 'in', 'source', 'adjustment', 'barcode', 'AB2', 'qty', 5,
                       'done_at', ((R - 5) + time '09:00') at time zone 'Asia/Riyadh')));
  perform public.refresh_movement();
  m := pg_temp.mv('A1'); assert m.last_in_day = R - 200 and m.stag_status = 'high', format('A1 small adjustment ignored %s', m);
  m := pg_temp.mv('A2'); assert m.last_in_day = R - 5 and m.last_in_qty = 5 and m.stag_status = 'recent', format('A2 %s', m);
  assert (select source from public.odoo_noon_transfers where move_id = 7103) = 'adjustment';
end $$;

-- the product page shows the whole transfer and this SKU's share
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
set role authenticated;
do $$
declare j jsonb;
begin
  j := public.product_movement('S1');
  assert (j->'transfers'->0->>'qty')::numeric in (60, 40) and (j->'transfers'->0->>'my_qty')::numeric = 75, format('page %s', j);
end $$;
reset role;
select set_config('request.jwt.claim.role', '', false);

select 'SHARED BARCODE TESTS PASSED';
