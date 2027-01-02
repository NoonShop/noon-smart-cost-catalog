-- Tests for 0143: «مطابقة نون» — the owner's example: 10 pieces at Noon, 2 leave on the month's last day, invoiced later.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
select set_config('request.jwt.claim.role', '', false);

do $$
declare res jsonb;
begin
  res := public.noon_recon_needs('2027-02-03');
  assert res->'stock_days' = '["2026-12-31", "2027-01-31", "2027-02-03"]'::jsonb, 'opening, month end, yesterday: ' || res;
  assert res->>'moves_from' = '2027-01-01' and res->>'items_from' = '2026-12-01', 'first read: ' || res;

  insert into public.products (sku, barcode, product_name, final_cost) values ('RC-A2', 'ODOO-A', 'Recon A', 10), ('RC-B', 'ODOO-B', 'Recon B', 5);
  -- A's SKU changes at Noon during the month; the barcode stays. B: one piece is missing with no movement.
  perform public.apply_noon_recon_stock(null, '2026-12-31', '[{"barcode":"RA","sku":"RC-A1","title":"a","qty":10},{"barcode":"RB","sku":"RC-B","title":"b","qty":4}]');
  perform public.apply_noon_recon_stock(null, '2027-01-31', '[{"barcode":"RA","sku":"RC-A2","title":"a","qty":13},{"barcode":"RB","sku":"RC-B","title":"b","qty":3}]');
  perform public.apply_noon_recon_stock(null, '2027-02-20', '[{"barcode":"RA","sku":"RC-A2","title":"a","qty":13}]');
  assert (select count(distinct day) from public.noon_recon_stock) = 3, 'month ends are kept';
  perform public.apply_noon_recon_stock(null, '2027-03-15', '[{"barcode":"RA","sku":"RC-A2","title":"a","qty":13}]');
  assert not exists (select 1 from public.noon_recon_stock where day = '2027-02-20'), 'an old day that is no month end goes';
  delete from public.noon_recon_stock where day > '2027-02-01';

  for i in 1..2 loop   -- the same report twice: replaced, not doubled
    perform public.apply_noon_stock_moves(null, '2027-01-01', '[
      {"day":"2027-01-05","barcode":"RA","sku":"RC-A1","inbound":5,"outbound":-1,"customer_return":1,"vendor_return":0,"liquidation":0,"transfer":0,"lost":0,"found":0,"other":0},
      {"day":"2027-01-31","barcode":"RA","sku":"RC-A2","inbound":0,"outbound":-2,"customer_return":0,"vendor_return":0,"liquidation":0,"transfer":0,"lost":0,"found":0,"other":0}]');
  end loop;
  assert (public.apply_noon_stock_moves(null, '2027-01-01', '[]')->>'rows')::int = 0 and (select count(*) from public.noon_stock_moves) = 2,
         'an empty report deletes nothing';

  -- I1 left on 5 Jan and came back; I2, I3 left on the 31st: I2 is on February's first statement, I3 on none; I0 left in December
  perform public.apply_noon_outbound_items(null, '[{"item_nr":"RO-0","day":"2026-12-30","sku":"RC-A1","barcode":"RA"},
    {"item_nr":"RO-1","day":"2027-01-05","sku":"RC-A1","barcode":"RA"}, {"item_nr":"RO-2","day":"2027-01-31","sku":"RC-A2","barcode":"RA"},
    {"item_nr":"RO-3","day":"2027-01-31","sku":"RC-A2","barcode":"RA"}]');
  insert into public.noon_ledger (day, kind, reference_nr, sku, barcode, qty) values ('2027-01-09', 'customer_return', 'RO-1-P1', 'RC-A1', 'RA', 1);
  insert into public.noon_orders (item_nr, sku, item_status, delivered_at) values ('RO-2', 'RC-A2', 'delivered', '2027-01-31 20:00+03'), ('RO-3', 'RC-A2', 'shipped', null);
  insert into public.noon_item_fees (reference_nr, item_nr, transaction_type, sku, transaction_date, total) values
    ('PS-R1', 'RO-0', 'order', 'RC-A2', '2027-01-06', 20), ('PS-R4', 'RO-2', 'order', 'RC-A2', '2027-02-03', 21);

  -- statements on 23 and 30 Dec, 6 and 13 Jan; the 24 Dec transfer is for older ones; 7 Jan pays both December ones (3 riyals off)
  perform public.apply_noon_statement_lines(null, '[
    {"reference_nr":"D24","transaction_type":"payment","day":"2026-12-24","lines":1,"net_proceeds":0,"referral_fee":0,"fulfillment_fee":0,"shipping_credits":0,"other_order_fees":0,"order_subsidies":0,"non_order_fees":0,"non_order_subsidies":0,"others":-77777,"total":-77777},
    {"reference_nr":"PS-D23","transaction_type":"order","day":"2026-12-23","lines":9,"net_proceeds":1200,"referral_fee":-200,"fulfillment_fee":0,"shipping_credits":0,"other_order_fees":0,"order_subsidies":0,"non_order_fees":0,"non_order_subsidies":0,"others":0,"total":1000},
    {"reference_nr":"PS-D30","transaction_type":"order","day":"2026-12-30","lines":9,"net_proceeds":600,"referral_fee":-100,"fulfillment_fee":0,"shipping_credits":0,"other_order_fees":0,"order_subsidies":0,"non_order_fees":0,"non_order_subsidies":0,"others":0,"total":500},
    {"reference_nr":"D07","transaction_type":"payment","day":"2027-01-07","lines":1,"net_proceeds":0,"referral_fee":0,"fulfillment_fee":0,"shipping_credits":0,"other_order_fees":0,"order_subsidies":0,"non_order_fees":0,"non_order_subsidies":0,"others":-1503,"total":-1503},
    {"reference_nr":"PS-J06","transaction_type":"order","day":"2027-01-06","lines":4,"net_proceeds":900,"referral_fee":-100,"fulfillment_fee":-50,"shipping_credits":0,"other_order_fees":0,"order_subsidies":0,"non_order_fees":0,"non_order_subsidies":0,"others":0,"total":750},
    {"reference_nr":"PS-J06","transaction_type":"statement_fee","day":"2027-01-06","lines":1,"net_proceeds":0,"referral_fee":0,"fulfillment_fee":0,"shipping_credits":0,"other_order_fees":0,"order_subsidies":0,"non_order_fees":-60,"non_order_subsidies":10,"others":0,"total":-50}]');
end $$;

select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare j jsonb; s jsonb; m jsonb; x jsonb;
begin
  begin perform public.apply_noon_outbound_items(null, '[]'); assert false, 'users cannot write';
  exception when insufficient_privilege then null; end;
  begin perform 1 from public.noon_statement_lines; assert false, 'the money tables are read only through the page';
  exception when insufficient_privilege then null; end;

  j := public.noon_recon('2027-01-10');
  s := j->'stock';
  assert j->>'to' = '2027-01-31' and (s->>'opening')::int = 14 and (s->>'inbound')::int = 5 and (s->>'outbound')::int = -3, 'stock: ' || j;
  assert (s->>'expected')::int = 17 and (s->>'actual')::int = 16 and (s->>'short')::int = 1 and (s->>'matched')::int = 1, 'A matches over its SKU change, B is one short: ' || s;
  x := j->'uninvoiced';
  assert (x->'opening'->>'units')::int = 1, 'the December piece was not invoiced at the opening: ' || x;
  assert (x->'closing'->>'units')::int = 2 and (x->'closing'->>'delivered')::int = 1 and (x->'closing'->>'on_way')::int = 1,
         'the two that left on the 31st; not the one that came back: ' || x;
  assert (x->'closing'->>'value')::numeric = 40, 'valued at what the product leaves: ' || x;
  m := j->'money';
  assert (m->>'unpaid_opening')::numeric = 1500 and (m->>'paid')::numeric = 1503 and (m->>'statements')::numeric = 700
     and (m->>'unpaid_closing')::numeric = 700, 'money: ' || m;
  assert (m->>'non_order_fees')::numeric = -60 and (m->>'referral_fee')::numeric = -100, 'the month''s deductions only: ' || m;
  assert (select count(*) from jsonb_array_elements(j->'statements') e where e->>'kind' = 'statement' and e->>'state' = 'paid' and e->>'paid_on' = '2027-01-07') = 2,
         'the transfer paid both December statements: ' || (j->'statements');
  assert (select (e->>'diff')::numeric from jsonb_array_elements(j->'statements') e where e->>'kind' = 'payment') = 3, 'its difference shows';

  j := public.noon_recon_items('2027-01-10');
  assert jsonb_array_length(j) = 2 and j->0->>'barcode' = 'RB' and (j->0->>'diff')::int = -1, 'differences first: ' || j;
  assert j->1->>'sku' = 'RC-A2' and j->1->>'title' = 'Recon A' and (j->1->>'uninvoiced')::int = 2, 'A: ' || (j->1);
  -- a month with no stock yet: no stock part, no error
  assert public.noon_recon('2027-06-01')->'stock' = 'null'::jsonb and public.noon_recon_items('2027-06-01') = '[]'::jsonb, 'no data yet';
  assert public.noon_recon('2026-05-01')->>'month' = '2027-01', 'never before the start';
end $$;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e1', false);
do $$ begin
  begin perform public.noon_recon(); assert false, 'editor refused'; exception when insufficient_privilege then null; end;
  begin perform public.noon_recon_items(); assert false, 'editor refused'; exception when insufficient_privilege then null; end;
end $$;
reset role;
select set_config('request.jwt.claim.role', '', false);

-- balance moved between contracts: in the same day's transfer once, in the next transfer once; a transfer that fits nothing
do $$
declare r record; f text := '';
begin
  delete from public.noon_statement_lines;
  insert into public.noon_statement_lines (reference_nr, transaction_type, day, lines, total) values
    ('S1', 'order', '2027-03-03', 1, 10000), ('P1', 'payment', '2027-03-10', 1, -10010),
    ('S2', 'order', '2027-03-10', 1, 20000), ('B1', 'balance_transfer', '2027-03-17', 1, -800), ('P2', 'payment', '2027-03-17', 1, -19210),
    ('S3', 'order', '2027-03-17', 1, 30000), ('B2', 'balance_transfer', '2027-03-24', 1, -900), ('P3', 'payment', '2027-03-24', 1, -30005),
    ('S4', 'order', '2027-03-24', 1, 40000), ('P4', 'payment', '2027-03-31', 1, -39110);
  assert app_private.noon_unpaid_sum('2027-03-31') = 0, 'all paid: ' || app_private.noon_unpaid_sum('2027-03-31');
  assert app_private.noon_unpaid_sum('2027-03-24') = 39100, 'open: the last statement and the balance moved';
  assert (select count(*) from app_private.noon_statement_status('2027-03-31') s where s.kind = 'payment' and s.state = 'matched') = 4, 'four transfers fit';
  insert into public.noon_statement_lines (reference_nr, transaction_type, day, lines, total) values
    ('S5', 'order', '2027-03-31', 1, 50000), ('P5', 'payment', '2027-04-07', 1, -25000), ('S6', 'order', '2027-04-07', 1, 60000);
  assert (select s.state from app_private.noon_statement_status('2027-04-10') s where s.day = '2027-04-07' and s.kind = 'payment') = 'unmatched'
     and app_private.noon_unpaid_sum('2027-04-10') = 85000, 'half a statement paid: flagged, and still taken off the balance';
  insert into public.noon_statement_lines (reference_nr, transaction_type, day, lines, total) values ('P6', 'payment', '2027-04-14', 1, -60010);
  assert app_private.noon_unpaid_sum('2027-04-14') = 0, 'the next one that fits goes on from there';
end $$;
delete from public.noon_statement_lines;
delete from public.noon_item_fees where item_nr like 'RO-%';
delete from public.noon_orders where item_nr like 'RO-%';
delete from public.noon_ledger where reference_nr like 'RO-%';
\echo 'noon reconciliation tests passed'
