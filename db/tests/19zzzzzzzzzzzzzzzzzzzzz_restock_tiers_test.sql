-- Tests for 0125: the restock list on the owner's rule — 30-day blocks in stock, pieces, the showroom's 60 days.
-- The data ends on 2032-06-30 (later than every other test), so "the last report day" is that day.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
select set_config('request.jwt.claim.role', '', false);

-- the step picker on its own
do $$
declare r record;
begin
  r := app_private.restock_pick(array[true, true, true], array[30, 30, 30]);
  assert r.step = 1 and r.mult = 60 and r.sold = 30, format('step 1 %s', r);
  r := app_private.restock_pick(array[false, true, true, false], array[5, 30, 30, 0]);
  assert r.step = 2 and r.b_from = 2 and r.b_to = 3 and r.sold = 60, format('step 2 %s', r);
  r := app_private.restock_pick(array[false, false, true, true, true, true], array[0, 0, 10, 10, 10, 10]);
  assert r.step = 3 and r.b_from = 3 and r.b_to = 5 and r.mult = 60, format('step 3 %s', r);
  r := app_private.restock_pick(array[false, false, false, false, false, true, true, true, false], array[1, 1, 1, 1, 1, 9, 9, 9, 0]);
  assert r.step = 4 and r.b_from = 6 and r.mult = 30 and r.sold = 27, format('step 4 %s', r);
  r := app_private.restock_pick(array[false, false, false], array[1, 1, 1]);
  assert r.step is null, 'nothing clean → no speed';
  r := app_private.restock_pick(array[true, true, true], array[0, 0, 0]);
  assert r.step is null, 'in stock but never sold → no speed';
end $$;

do $$
declare e date := '2032-06-30'; d int;
begin
  perform public.import_noon_catalog('excel', 'tiers.xlsx', null, '{}', jsonb_build_array(
    jsonb_build_object('row_no', 2, 'sku', 'TR1', 'product_name', 'tier 1 pack of 2', 'barcode', '881000001'),
    jsonb_build_object('row_no', 3, 'sku', 'TR2', 'product_name', 'tier 2', 'barcode', '881000002'),
    jsonb_build_object('row_no', 4, 'sku', 'TR3', 'product_name', 'tier 3', 'barcode', '881000003'),
    jsonb_build_object('row_no', 5, 'sku', 'TR4', 'product_name', 'tier 4', 'barcode', '881000004'),
    jsonb_build_object('row_no', 6, 'sku', 'TR5', 'product_name', 'no clean stretch', 'barcode', '881000005')));
  update public.products set final_cost = 20, quantity = 2 where sku = 'TR1';
  update public.products set final_cost = 10 where sku in ('TR2', 'TR3', 'TR4', 'TR5');

  for d in 0..269 loop
    -- stock every day for all five (one snapshot a day); 0 marks a day out of stock
    insert into public.noon_daily_stock (sku, day, qty) values
      ('TR1', e - d, 10),
      ('TR2', e - d, case when d = 0 or d = 5 then 0 else 7 end),                     -- out in block 1
      ('TR3', e - d, case when d in (0, 10, 40, 70) then 0 else 7 end),               -- out in blocks 1, 2, 3
      ('TR4', e - d, case when d in (0, 10, 40, 70, 100, 130) then 0 else 7 end),     -- out in blocks 1–5
      ('TR5', e - d, case when d % 20 = 0 then 0 else 7 end)                          -- out in every block
    on conflict (sku, day) do update set qty = excluded.qty;
    insert into public.noon_daily_sales (sku, day, gross_units) values
      ('TR1', e - d, 3), ('TR2', e - d, case when d < 30 then 0 else 2 end),        -- no sale on a day out of stock
      ('TR3', e - d, case when d in (0, 10, 40, 70) then 0 else 1 end),
      ('TR4', e - d, case when d in (0, 10, 40, 70, 100, 130) then 0 else 1 end),
      ('TR5', e - d, case when d % 20 = 0 then 0 else 1 end)
    on conflict (sku, day) do update set gross_units = excluded.gross_units;
  end loop;
  -- an order each, so the products count as sold (the list starts from products sold in 2 years)
  insert into public.noon_orders (item_nr, sku, item_status, order_placed_at, is_fbn)
  select 'TRO-' || s, s, 'delivered', now() - interval '2 days', true from unnest(array['TR1', 'TR2', 'TR3', 'TR4', 'TR5']) s;

  -- Odoo: TR1 showroom 100 pieces, sells 30 in 30 days (keeps 60) → 40 spare; an open PO of 50 pieces.
  --       TR2 showroom 10 pieces, sells 30 in 30 days → 50 short.
  perform public.apply_odoo_supply(
    '[{"barcode": "881000001", "qty": 100}, {"barcode": "881000002", "qty": 10}]',
    '[{"line_id": 881, "po_name": "P0881", "state": "purchase", "barcode": "881000001", "qty_ordered": 50, "qty_received": 0}]');
  perform public.apply_odoo_showroom_sales('[{"barcode": "881000001", "qty": 30}, {"barcode": "881000002", "qty": 30}]', 30);
  perform public.refresh_movement();
end $$;

select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
set role authenticated;

do $$
declare r record;
begin
  -- TR1: step 1 — 3 codes a day × 2 pieces = 6 pieces a day × 60 = 360; Noon 10 → 350 short;
  --      showroom spare 40 → transfer; the PO's 50 → used; buy 260 pieces = 130 codes
  select * into r from public.restock_list(true) where sku = 'TR1';
  assert r.rate_step = 1 and r.daily_rate = 6 and r.rate_mult = 60 and r.need_qty = 360, format('TR1 speed %s', r);
  assert r.stock = 10 and r.noon_short = 350 and r.status = 'soon', format('TR1 noon %s', r);
  assert r.showroom_qty = 100 and r.showroom_need = 60 and r.showroom_spare = 40 and r.transfer_qty = 40, format('TR1 showroom %s', r);
  assert r.po_qty = 50 and r.po_used = 50 and r.buy_qty = 260 and r.buy_codes = 130, format('TR1 buy %s', r);
  assert r.buy_value = 260 * 20 / 2.0 and r.need_value = 300 * 20 / 2.0, format('TR1 value %s', r);
  assert r.rate_to = '2032-06-30' and r.rate_from = '2032-06-01', format('TR1 window %s', r);

  -- TR2: out in block 1 → blocks 2–3 (2 a day) × 60 = 120; Noon 0; the showroom is short 50 → added: 170
  select * into r from public.restock_list(true) where sku = 'TR2';
  assert r.rate_step = 2 and r.daily_rate = 2 and r.need_qty = 120 and r.status = 'out', format('TR2 %s', r);
  assert r.transfer_qty = 0 and r.showroom_short = 50 and r.buy_qty = 170, format('TR2 buy %s', r);

  -- TR3: out in blocks 1–3 → blocks 4–6 (1 a day) × 60
  select * into r from public.restock_list(true) where sku = 'TR3';
  assert r.rate_step = 3 and r.daily_rate = 1 and r.need_qty = 60 and r.buy_qty = 60, format('TR3 %s', r);

  -- TR4: out in blocks 1–5 → blocks 6–8, older than 180 days → × 30
  select * into r from public.restock_list(true) where sku = 'TR4';
  assert r.rate_step = 4 and r.rate_mult = 30 and r.need_qty = 30, format('TR4 %s', r);

  -- TR5: never 30 days in stock in a row → no speed; out of stock → on the list for the owner to decide
  select * into r from public.restock_list(false) where sku = 'TR5';
  assert r.status = 'no_data' and r.daily_rate is null and r.buy_qty = 0, format('TR5 %s', r);

  -- the default list: what ran out or runs out within the check's «قرب يخلص» days
  assert exists (select 1 from public.restock_list(false) where sku = 'TR1'), 'TR1 listed';
  assert exists (select 1 from public.restock_list(false) where sku = 'TR2'), 'through the public function too';
end $$;

-- the products check: days of stock are pieces ÷ pieces a day (TR1: 10 pieces ÷ (3 codes × 2) a day)
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$
declare j jsonb;
begin
  select x into j from jsonb_array_elements(public.products_check(array['TR1'])->'items') x limit 1;
  assert j is not null, 'checked';
  assert (j->>'cover_days')::numeric <= 2, format('cover in pieces %s', j->>'cover_days');
end $$;
select set_config('request.jwt.claim.role', '', false);
reset role;
\echo 'restock tiers tests passed'
