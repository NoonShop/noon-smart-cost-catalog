-- Tests for 0072: «العروض» — products selling under their own price on Noon
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
select set_config('request.jwt.claim.role', '', false);
insert into public.products (sku, partner_sku, product_name, unit_price, gross_cost, final_cost, noon_price) values
  ('ZOF1', 'ZOF-1', 'store sale', 10, 10, 10, 100), ('ZOF2', 'ZOF-2', 'campaign', 10, 10, 10, 100),
  ('ZOF3', 'ZOF-3', 'campaign ended', 10, 10, 10, 100), ('ZOF4', 'ZOF-4', 'no offer', 10, 10, 10, 100),
  ('ZOF5', 'ZOF-5', 'sale ahead', 10, 10, 10, 100);
insert into public.noon_offers (sku, partner_sku, price, sale_price, sale_start, sale_end, active_price) values
  ('ZOF1', 'ZOF-1', 100, 80, current_date - 2, current_date + 2, 80),
  ('ZOF2', 'ZOF-2', 100, null, null, null, 90),
  ('ZOF3', 'ZOF-3', 109.9, null, null, null, 96.03),
  ('ZOF4', 'ZOF-4', 100, null, null, null, 100),
  ('ZOF5', 'ZOF-5', 100, 70, current_date + 3, current_date + 9, 100);
select public.apply_noon_live_prices(null, '[{"partner_sku":"ZOF-1","price":80},{"partner_sku":"ZOF-2","price":90},
  {"partner_sku":"ZOF-3","price":109.9},{"partner_sku":"ZOF-4","price":100},{"partner_sku":"ZOF-5","price":100}]');
insert into public.noon_daily_sales (sku, day, shipped_units, revenue_shipped) values ('ZOF2', current_date - 1, 5, 450), ('ZOF2', current_date - 9, 2, 200);
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);   -- a viewer can see it
set role authenticated;
do $$
declare r record;
begin
  select * into r from public.running_offers() where sku = 'ZOF1';
  assert r.status = 'running' and r.kind = 'sale' and r.discount_pct = 20 and r.final_price = 80, format('ZOF1 %s', r);
  select * into r from public.running_offers() where sku = 'ZOF2';
  assert r.status = 'running' and r.kind = 'campaign' and r.discount_pct = 10 and r.units_7 = 5 and r.units_prev_7 = 2
     and r.profit is not null, format('ZOF2 %s', r);
  select * into r from public.running_offers() where sku = 'ZOF3';
  assert r.status = 'ended' and r.discount_pct = 12.6 and r.final_price = 109.9, format('ZOF3 %s', r);
  assert not exists (select 1 from public.running_offers() where sku = 'ZOF4'), 'no offer → not listed';
  select * into r from public.running_offers() where sku = 'ZOF5';
  assert r.status = 'upcoming' and r.discount_pct = 30, format('ZOF5 %s', r);
end $$;
select set_config('request.jwt.claim.role', '', false);
reset role;
\echo 'running offers tests passed'
