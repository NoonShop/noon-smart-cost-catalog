-- =====================================================================
-- Tests for 0039: restock list, Noon stock value, shortage, ads list, settings.
-- Earlier tests put Noon stock on 2027-06-30, so "the latest stock day" here is that day (v_last).
-- =====================================================================
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
select set_config('request.jwt.claim.role', '', false);

do $$
declare v_last date := (select max(day) from public.noon_daily_stock); v_t0 date; i int;
begin
  perform public.import_noon_catalog('excel', 'tools.xlsx', null, '{}', jsonb_build_array(
    jsonb_build_object('row_no', 2, 'sku', 'RS1', 'product_name', 'Restock single', 'barcode', '770000001'),
    jsonb_build_object('row_no', 3, 'sku', 'RS2', 'product_name', 'Restock pack of 2', 'barcode', '770000002'),
    jsonb_build_object('row_no', 4, 'sku', 'SH1', 'product_name', 'Shortage', 'barcode', '770000003'),
    jsonb_build_object('row_no', 5, 'sku', 'AD1', 'product_name', 'Ad new', 'barcode', '770000004'),
    jsonb_build_object('row_no', 6, 'sku', 'OK1', 'product_name', 'Plenty of stock', 'barcode', '770000005')));
  update public.products set final_cost = 10 where sku in ('RS1', 'SH1', 'AD1', 'OK1');
  update public.products set final_cost = 30, quantity = 2 where sku = 'RS2';

  -- stock: RS1 5 left, RS2 0, OK1 a lot, AD1 has stock and never sold
  insert into public.noon_daily_stock (sku, day, qty) values ('RS1', v_last, 5), ('RS2', v_last, 0), ('OK1', v_last, 900),
    ('AD1', v_last, 12)
  on conflict (sku, day) do update set qty = excluded.qty;
  insert into public.noon_daily_stock (sku, day, qty)
  select s, current_date - d, 3 from unnest(array['RS1', 'RS2', 'OK1']) s, generate_series(1, 20) d
  on conflict (sku, day) do nothing;

  -- orders: 90 each in the last 90 days (cancelled / undeliverable don't count)
  for i in 1..90 loop
    insert into public.noon_orders (item_nr, sku, item_status, order_placed_at, is_fbn)
    values ('RS1-' || i, 'RS1', 'delivered', now() - (i || ' hours')::interval, true),
           ('RS2-' || i, 'RS2', 'delivered', now() - (i || ' hours')::interval, true),
           ('OK1-' || i, 'OK1', 'delivered', now() - (i || ' hours')::interval, true);
  end loop;
  insert into public.noon_orders (item_nr, sku, item_status, order_placed_at, is_fbn)
  values ('RS1-c', 'RS1', 'cancelled', now(), true), ('RS1-u', 'RS1', 'undeliverable', now(), true);
  -- an order named by Noon's own SKU (+ "-1") counts for the site's product (0041)
  insert into public.noon_listing_status (partner_sku, sku, noon_sku, live, checked_at)
  values ('P-AD1', 'AD1', 'ZNOONAD1Z', true, now());
  insert into public.noon_orders (item_nr, sku, item_status, order_placed_at, is_fbn)
  values ('AD2-1', 'ZNOONAD1Z-1', 'delivered', now() - interval '400 days', true);

  -- Odoo: showroom has 50 pieces of RS1 (2 reserved) and 9 pieces of RS2; an open PO for 40 pieces of RS1
  perform public.apply_odoo_supply(
    '[{"barcode": "770000001", "qty": 52, "reserved": 2}, {"barcode": "770000002", "qty": 9}]',
    '[{"line_id": 1, "po_name": "P0001", "state": "purchase", "barcode": "770000001", "qty_ordered": 50, "qty_received": 10,
       "date_planned": "2026-12-20 10:00:00"},
      {"line_id": 2, "po_name": "P0002", "state": "purchase", "barcode": "770000001", "qty_ordered": 5, "qty_received": 5}]');
  assert (select count(*) from public.odoo_open_po_lines) = 2;

  -- shortage: SH1 had 20 at the start, 100 sent, 50 sold → 70 expected, Noon shows 60 → 10 missing
  -- the start is the first stock report inside the 90-day window and ≥ 14 days before the latest (0040)
  v_t0 := v_last - 60;
  insert into public.noon_daily_stock (sku, day, qty) values ('SH1', v_t0, 20), ('SH1', v_last, 60)
  on conflict (sku, day) do update set qty = excluded.qty;
  perform public.apply_odoo_noon_transfers(jsonb_build_array(
    jsonb_build_object('move_id', 8001, 'direction', 'in', 'source', 'showroom', 'barcode', '770000003', 'qty', 100,
                       'done_at', ((v_t0 + 10) + time '10:00') at time zone 'Asia/Riyadh')));
  for i in 1..50 loop
    insert into public.noon_orders (item_nr, sku, item_status, order_placed_at, is_fbn)
    values ('SH1-' || i, 'SH1', 'delivered', ((v_t0 + 20) + time '12:00') at time zone 'Asia/Riyadh', true);
  end loop;
  -- a non-FBN order does not take Noon stock
  insert into public.noon_orders (item_nr, sku, item_status, order_placed_at, is_fbn)
  values ('SH1-m', 'SH1', 'delivered', ((v_t0 + 20) + time '12:00') at time zone 'Asia/Riyadh', false);

  perform public.refresh_movement();
end $$;

-- ---------------------------------------------------------------- read as a member
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
set role authenticated;

do $$
declare r record; j jsonb; v_last date;
begin
  -- 1. restock (the rule itself is tested in 19zz…_restock_tiers_test.sql: it reads Noon's daily sales report)
  assert exists (select 1 from public.restock_list(true) where sku = 'OK1'), 'p_all lists what sold';
  assert exists (select 1 from public.restock_list(true) where sku = 'AD1'), 'sold within 2 years (Noon SKU) is listed';
  assert not exists (select 1 from public.restock_list(true) where sku = 'SH1' and units_90 = 0 and status = 'ok'), 'never sold → not ok';
  select * into r from public.restock_list(true) where sku = 'RS1';
  assert r.showroom_qty = 50 and r.po_qty = 40 and r.po_names = 'P0001', format('Odoo %s', r);   -- reserved / received left out

  -- 2. Noon stock value
  j := public.noon_inventory(90);
  v_last := (j->>'day')::date;
  assert j->'top' @> '[{"sku": "OK1", "qty": 900, "value": 9000.00}]', format('top %s', j->'top');
  assert (j->'summary'->>'units')::int >= 917, format('summary %s', j->'summary');
  assert jsonb_array_length(j->'daily') >= 1 and jsonb_array_length(j->'monthly') >= 1, 'series';

  -- 3. shortage
  select * into r from public.noon_shortage() where barcode = '770000003';
  assert r.stock_start = 20 and r.sent = 100 and r.sold = 50 and r.expected = 70 and r.stock_now = 60, format('SH1 %s', r);
  assert r.gap = -10 and r.gap_value = 100, format('gap %s', r);

  -- 4. ads
  -- AD1 sold once (under Noon's SKU) → not "new"; it sold 400 days ago → restock list counts it
  assert (select units_730 from public.product_supply_stats s join public.products p on p.id = s.product_id
           where p.sku = 'AD1') = 1, 'order under Noon SKU matched';
  assert not exists (select 1 from public.ad_candidates() where sku = 'AD1' and grp = 'new'), 'AD1 not new';

  -- settings: a viewer can read but not change
  assert (public.noon_tool_settings()->'restock'->>'booking_days')::int = 7;
  assert (public.noon_tool_settings()->'restock') ? 'low_days', 'the list follows the check rules';
  begin
    perform public.set_noon_tool_settings('restock', '{"booking_days": 9}');
    assert false, 'viewer changed a setting';
  exception when insufficient_privilege then null;
  end;
end $$;

-- admin changes the one restock setting; the removed ones and bad values are refused
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$
begin
  perform public.set_noon_tool_settings('restock', '{"booking_days": 10}');
  assert (public.noon_tool_settings()->'restock'->>'booking_days')::int = 10;
  begin
    perform public.set_noon_tool_settings('restock', '{"cover_max": 60}');
    assert false, 'a removed setting accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.set_noon_tool_settings('restock', '{"booking_days": 100}');
    assert false, 'out of range accepted';
  exception when invalid_parameter_value then null;
  end;
  perform public.set_noon_tool_settings('restock', '{"booking_days": 7}');
end $$;

-- not a member: nothing
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000dead', false);
do $$
begin
  assert not exists (select 1 from public.restock_list()), 'non-member restock';
  assert public.noon_inventory(30) is null, 'non-member stock';
  assert not exists (select 1 from public.noon_shortage()), 'non-member shortage';
  assert not exists (select 1 from public.ad_candidates()), 'non-member ads';
end $$;
reset role;
select set_config('request.jwt.claim.role', '', false);

select 'NOON TEAM TOOLS TESTS PASSED';
