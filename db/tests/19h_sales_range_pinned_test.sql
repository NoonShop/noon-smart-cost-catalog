-- Tests for 0052: sales for any period, pinned costs.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
insert into public.products (sku, product_name) values ('SR1', 'Sales range') on conflict do nothing;
insert into public.noon_daily_sales (sku, day, gross_units, revenue_shipped, your_visitors, buy_box_pct)
select 'SR1', d::date, 2, 20, 10, 100 from generate_series(date '2026-01-01', date '2026-06-30', interval '1 day') d
on conflict do nothing;
update public.products set cost_locked = true, unit_price = 40 where sku = 'SR1';
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare j jsonb;
begin
  j := public.noon_product_sales('sr1', '2026-06-01', '2026-06-30');
  assert j->>'bucket' = 'day' and jsonb_array_length(j->'rows') = 30, 'daily rows';
  assert (j->'total'->>'units')::int = 60 and (j->'prev'->>'units')::int = 60 and j->'prev'->>'from' = '2026-05-02', 'totals + the month before: ' || (j->'total')::text || (j->'prev')::text;
  assert (j->'total'->>'conversion')::numeric = 20, 'conversion';
  j := public.noon_product_sales('SR1', '2026-01-01', '2026-06-30');
  assert j->>'bucket' = 'week' and jsonb_array_length(j->'rows') between 26 and 27, 'weekly beyond 120 days';
  perform test.expect_error($q$ select public.noon_product_sales('SR1', '2026-06-30', '2026-06-01') $q$, 'الفترة غلط');
  perform test.expect_error($q$ select public.noon_product_sales('SR1', '2020-01-01', '2026-06-01') $q$, 'سنتين');
  assert exists (select 1 from jsonb_array_elements(public.pinned_costs()) x where x->>'sku' = 'SR1'), 'pinned listed';
  assert jsonb_array_length(public.store_daily(60)) = 60, 'store daily';
end $$;
select set_config('request.jwt.claim.role', '', false);
\echo 'sales range + pinned tests passed'
