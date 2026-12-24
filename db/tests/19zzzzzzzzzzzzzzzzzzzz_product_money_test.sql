-- Tests for 0123: the money and the returns for the period picked on the product page (same reading as «صافي الربح»)
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
insert into public.products (sku, product_name, barcode, unit_price, gross_cost, final_cost) values
  ('ZPM1', 'money test', '6297777777771', 10, 10, 10),
  ('ZPM2', 'no cost', '6297777777772', null, null, null);
insert into public.noon_item_fees (reference_nr, item_nr, transaction_type, order_nr, sku, order_date, transaction_date,
                                   net_proceeds, referral_fee, fulfillment_fee, total) values
  ('PM1', 'I1', 'order', 'Q1', 'ZPM1', '2031-03-10', '2031-03-14', 30, -4, -5, 21),
  ('PM1', 'I2', 'order', 'Q1', 'zpm1', '2031-03-10', '2031-03-14', 30, -4, -5, 21),
  ('PM2', 'I1', 'order_update', 'Q1', 'ZPM1', '2031-03-10', '2031-03-20', 0, 0, 0, -5),   -- a refund / return fee
  ('PM3', 'I1', 'order', 'Q2', 'ZPM1', '2031-03-01', '2031-03-04', 30, -4, -5, 21),       -- before the period
  ('PM4', 'I1', 'order', 'Q3', 'ZPM2', '2031-03-10', '2031-03-14', 40, -5, -6, 28);
insert into public.noon_daily_sales (sku, day, gross_units, shipped_units, revenue_shipped) values
  ('ZPM1', '2031-03-10', 3, 2, 60),           -- the fee report covers this day: not used for the money
  ('ZPM1', '2031-03-11', 1, 1, 30);           -- after the fee report's last day: an estimate
insert into public.noon_orders (item_nr, order_nr, sku, item_status, order_placed_at) values
  ('PMO1', 'Q1', 'ZPM1', 'delivered', '2031-03-10 09:00+00'),
  ('PMO2', 'Q1', 'ZPM1', 'delivered', '2031-03-10 09:00+00'),
  ('PMO3', 'Q4', 'ZPM1', 'cancelled', '2031-03-10 12:00+00'),
  ('PMO4', 'Q5', 'ZPM1', 'returned', '2031-03-11 12:00+00'),
  ('PMO5', 'Q6', 'ZPM1', 'returned', '2031-03-02 12:00+00');                              -- before the period
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);   -- the admin
set role authenticated;
do $$
declare j jsonb; a numeric; r numeric; want numeric;
begin
  select ads_pct / 100, health_rate / 100 into a, r from public.pricing_settings where id = 1;
  j := public.noon_product_money('zpm1', '2031-03-10', '2031-03-11');
  assert (j->>'fees_until')::date = '2031-03-10', j::text;
  assert (j->>'settled_units')::int = 3 and (j->>'sales')::numeric = 90, j::text;
  assert (j->>'fees')::numeric = -18 + round(-30 * r, 2), 'fees ' || j::text;
  assert (j->>'referral_fee')::numeric = -8 and (j->>'fulfillment_fee')::numeric = -10, 'commission / FBN';
  assert (j->>'adjustments')::numeric = -5, 'refunds';
  assert (j->>'cost')::numeric = 30, 'cost = pieces × final cost';
  want := 90 - 18 - round(30 * r, 2) - 5 - 30 - round(90 * a, 2);
  assert (j->>'net')::numeric = want, 'net ' || (j->>'net') || ' want ' || want;
  assert (j->>'estimated_from')::date = '2031-03-11', 'the estimated tail';
  assert (j->'orders'->>'items')::int = 4 and (j->'orders'->>'cancelled')::int = 1 and (j->'orders'->>'returned')::int = 1, j->>'orders';
  -- the same period on «صافي الربح» gives the same product numbers
  assert (select (x->>'net')::numeric from jsonb_array_elements(public.net_profit('2031-03-10', '2031-03-11')->'products') x
           where x->>'sku' = 'ZPM1') = want, 'same as the net profit page';
  j := public.noon_product_money('ZPM2', '2031-03-10', '2031-03-11');
  assert (j->>'no_cost')::boolean and j->'net' = 'null'::jsonb and (j->>'sales')::numeric = 40, 'no net without a cost';
  begin perform public.noon_product_money('ZPM1', '2031-03-11', '2031-03-10'); assert false, 'bad period';
  exception when invalid_parameter_value then null; end;
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);   -- a viewer
do $$
declare j jsonb;
begin
  j := public.noon_product_money('ZPM1', '2031-03-10', '2031-03-11');
  assert (j->>'sales')::numeric = 90 and (j->'orders'->>'returned')::int = 1, 'a member sees sales, fees, returns';
  assert j->'net' = 'null'::jsonb and j->'cost' = 'null'::jsonb and not (j->>'manager')::boolean, 'but not the net';
end $$;
select set_config('request.jwt.claim.role', '', false);
reset role;
\echo 'product money tests passed'
