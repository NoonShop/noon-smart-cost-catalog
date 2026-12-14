-- Tests for 0065: net profit from Noon's finance report (+ an estimate for the days it hasn't reached yet)
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
insert into public.products (sku, product_name, barcode, unit_price, gross_cost, final_cost) values
  ('ZNP1', 'with cost', '6293333333333', 10, 10, 10),
  ('ZNP2', 'no cost', '6294444444444', null, null, null);
insert into public.noon_item_fees (reference_nr, item_nr, transaction_type, order_nr, sku, order_date, transaction_date, net_proceeds, total) values
  ('R1', 'I1', 'order', 'O1', 'ZNP1', '2030-01-10', '2030-01-14', 30, 21),   -- sold on the 10th, settled the 14th
  ('R1', 'I2', 'order', 'O1', 'znp1', '2030-01-10', '2030-01-14', 30, 21),
  ('R2', 'I1', 'order_update', 'O1', 'ZNP1', '2030-01-10', '2030-01-20', 0, -5),
  ('R3', 'I1', 'order', 'O2', 'ZNP2', '2030-01-10', '2030-01-14', 40, 28),
  ('R4', 'I1', 'order', 'O3', 'ZNP1', '2030-01-09', '2030-01-14', 30, 21);
insert into public.noon_daily_sales (sku, day, shipped_units, revenue_shipped) values
  ('ZNP1', '2030-01-10', 2, 60),            -- the finance report covers this day: not used
  ('ZNP1', '2030-01-11', 1, 30);            -- after the report's last day: estimated
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare j jsonb; t jsonb; a numeric; r numeric; want numeric;
begin
  select ads_pct / 100, health_rate / 100 into a, r from public.pricing_settings where id = 1;
  j := public.net_profit('2030-01-10', '2030-01-11');
  t := j->'totals';
  assert (j->>'last_actual_day')::date = '2030-01-10' and (j->>'to')::date = '2030-01-11', j::text;
  assert (t->>'units')::int = 3 and (t->>'sales')::numeric = 90, t::text;
  assert (t->>'fees')::numeric = -18 + round(-30 * r, 2) and (t->>'adj')::numeric = -5, t::text;
  assert (t->>'cost')::numeric = 30, 'cost = pieces × final cost';
  want := 90 - 18 - round(30 * r, 2) - 5 - 30 - round(60 * a, 2) - round(30 * a, 2);
  assert (t->>'net')::numeric = want, 'net ' || (t->>'net') || ' want ' || want;
  assert (t->>'nc_sales')::numeric = 40 and (t->>'nc_products')::int = 1, 'no-cost product kept apart';
  assert (t->>'est_from')::date = '2030-01-11' and (t->>'est_sales')::numeric = 30, 'estimated tail';
  assert jsonb_array_length(j->'daily') = 2 and (j->'daily'->1->>'est')::boolean, 'daily, last day estimated';
  assert (select count(*) from jsonb_array_elements(j->'products') x where x->>'sku' = 'ZNP2' and x->'net' = 'null'::jsonb) = 1, 'no net without cost';
  assert (j->'prev'->>'sales')::numeric = 30, 'previous 2 days: ' || (j->'prev')::text;
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);   -- a viewer
do $$ begin
  begin perform public.net_profit(); assert false, 'viewer must not see it';
  exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claim.role', '', false);
reset role;
\echo 'net profit tests passed'
