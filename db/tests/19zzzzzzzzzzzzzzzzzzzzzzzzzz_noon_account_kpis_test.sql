-- Tests for 0142: «متابعة الحساب» — the ledger import and the month's figures. Uses March 2030 so no other test's rows count.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
select set_config('request.jwt.claim.role', '', false);

do $$
declare res jsonb;
begin
  insert into public.products (sku, barcode, final_cost) values ('KPI-A', 'BC-KA', 10), ('KPI-B', 'BC-KB', 100), ('KPI-C', 'BC-KC', 5);
  -- KPI-B sold before March: not «new sold» in March
  insert into public.noon_daily_sales (sku, day, gross_units, revenue_shipped) values
    ('KPI-B', '2030-02-20', 1, 150),
    ('KPI-A', '2030-03-01', 3, 60), ('KPI-B', '2030-03-01', 2, 600), ('KPI-B', '2030-03-02', 3, 900), ('KPI-C', '2030-03-02', 0, 0);
  insert into public.noon_daily_stock (sku, day, qty) values ('KPI-A', '2030-03-02', 20), ('KPI-B', '2030-03-02', 4), ('KPI-A', '2030-04-05', 999);
  insert into public.noon_product_changes (sku, day, field, old_value, new_value) values
    ('KPI-C', '2030-03-02', 'listed', 'false', 'true'), ('KPI-C', '2030-03-02', 'listed', 'false', 'true');

  -- the ledger: two storages on the 1st (one ASN received on two lines), a return on the 2nd
  res := public.apply_noon_ledger(null, 'inbound', '[
    {"day":"2030-03-01","reference_nr":"ASN1","sku":"KPI-A","barcode":"BC-KA","qty":"10"},
    {"day":"2030-03-01","reference_nr":"ASN1","sku":"KPI-B","barcode":"BC-KB","qty":"2"},
    {"day":"2030-03-01","reference_nr":"ASN2","sku":"KPI-A","barcode":"BC-KA","qty":"5"}]');
  assert (res->>'rows')::int = 3, 'inbound rows: ' || res;
  res := public.apply_noon_ledger(null, 'customer_return', '[{"day":"2030-03-02","reference_nr":"S1","sku":"KPI-B","qty":"-1"}]');
  assert (res->>'rows')::int = 1 and (select qty from public.noon_ledger where kind = 'customer_return' and day = '2030-03-02') = 1, 'return stored positive';
  -- the same report again: replaced, not doubled
  perform public.apply_noon_ledger(null, 'inbound', '[
    {"day":"2030-03-01","reference_nr":"ASN1","sku":"KPI-A","barcode":"BC-KA","qty":"10"},
    {"day":"2030-03-01","reference_nr":"ASN1","sku":"KPI-B","barcode":"BC-KB","qty":"2"},
    {"day":"2030-03-01","reference_nr":"ASN2","sku":"KPI-A","barcode":"BC-KA","qty":"5"}]');
  assert (select count(*) from public.noon_ledger where kind = 'inbound' and day >= '2030-03-01') = 3, 'no duplicates';
  begin perform public.apply_noon_ledger(null, 'lost', '[]'); assert false, 'unknown kind';
  exception when invalid_parameter_value then null; end;
end $$;

-- only the system writes the ledger
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare j jsonb; t jsonb; d jsonb;
begin
  begin perform public.apply_noon_ledger(null, 'inbound', '[]'); assert false, 'users cannot write the ledger';
  exception when insufficient_privilege then null; end;

  j := public.noon_account_kpis('2030-03-15');
  t := j->'month_totals';
  assert j->>'month' = '2030-03' and jsonb_array_length(j->'days') = 31, 'the month: ' || (j - 'days');
  assert (t->>'units')::int = 8 and (t->>'revenue')::int = 1560, 'sold: ' || t;
  assert (t->>'stored')::int = 17 and (t->>'storages')::int = 2 and (t->>'returns')::int = 1, 'ledger: ' || t;
  assert (t->>'selling')::int = 2, 'A and B sold, C did not: ' || t;
  assert (t->>'over_1000')::int = 1, 'B sold 1500: ' || t;
  assert (t->>'new_sold')::int = 1, 'A sold for the first time, B had sold in February: ' || t;
  assert (t->>'new_added')::int = 1, 'C appeared on Noon (counted once): ' || t;
  assert (t->>'purchases_value')::int = 15 * 10 + 2 * 100, 'stored at cost: ' || t;
  assert (t->>'stock_value')::int = 20 * 10 + 4 * 100, 'stock at cost on the month''s last stock day, not April''s: ' || t;
  -- against the 30 days up to 2 March: February's 150 counts too → 600 / 1710
  assert (t->>'sales_30')::int = 1710 and (t->>'stock_to_sales_pct')::numeric = 35.1, 'stock / 30 days of sales: ' || t;
  d := (select x from jsonb_array_elements(j->'days') x where x->>'day' = '2030-03-01');
  assert (d->>'units')::int = 5 and (d->>'revenue')::int = 660 and (d->>'stored')::int = 17 and (d->>'storages')::int = 2
     and (d->>'new_sold')::int = 1, 'the 1st: ' || d;
  d := (select x from jsonb_array_elements(j->'days') x where x->>'day' = '2030-03-02');
  assert (d->>'returns')::int = 1 and (d->>'new_added')::int = 1 and d->'stored' = 'null'::jsonb, 'the 2nd: ' || d;
  assert j->'now' ? 'low_rated' and j->'now'->'low_rated' = 'null'::jsonb, 'ratings: not available from Noon';

  -- every account side by side
  j := public.accounts_kpis('2030-03-01');
  assert (select (x->'kpis'->'month_totals'->>'units')::int from jsonb_array_elements(j) x where x->>'code' = 'shop') = 8, 'شوب in the list: ' || left(j::text, 300);
  assert not (select x->'kpis' ? 'days' from jsonb_array_elements(j) x where x->>'code' = 'shop'), 'no days in the side by side';
end $$;

-- not for an editor
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e1', false);
do $$ begin
  begin perform public.noon_account_kpis(); assert false, 'editor refused';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
select set_config('request.jwt.claim.role', '', false);
delete from public.noon_ledger where day >= '2030-03-01';
delete from public.noon_daily_sales where sku like 'KPI-%';
delete from public.noon_daily_stock where sku like 'KPI-%';
\echo 'noon account kpis tests passed'
