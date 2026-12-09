-- Tests for 0055: «فحص المنتجات».
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
insert into public.products (sku, partner_sku, product_name, barcode, final_cost) values
  ('ZCHK1', 'PCHK1', 'منتج بيخسر ومش لايف', '6290000000011', 50),
  ('ZCHK2', 'PCHK2', 'منتج تمام', '6290000000022', 10),
  ('ZCHK3', 'PCHK3', 'منتج راكد', '6290000000033', 10),
  ('ZCHK4', 'PCHK4', 'نفس الباركود', '6290000000033', null);
insert into public.product_prices (product_id, cost, current_price, display_price, margin_now, profit_now)
  select id, final_cost, case sku when 'ZCHK1' then 40 else 30 end, case sku when 'ZCHK1' then 80 else 20 end,
         case sku when 'ZCHK1' then -0.4 else 0.3 end, case sku when 'ZCHK1' then -16 else 6 end
    from public.products where sku in ('ZCHK1', 'ZCHK2', 'ZCHK3')
on conflict (product_id) do update set cost = excluded.cost, current_price = excluded.current_price, display_price = excluded.display_price,
  margin_now = excluded.margin_now, profit_now = excluded.profit_now;
delete from public.product_prices where product_id = (select id from public.products where sku = 'ZCHK4');
insert into public.noon_listing_status (partner_sku, sku, live, issues) values
  ('PCHK1', 'ZCHK1', false, '[{"reason": "image", "description": "الصورة مرفوضة"}]'), ('PCHK2', 'ZCHK2', true, '[]'), ('PCHK3', 'ZCHK3', true, '[]');
insert into public.product_movement (product_id, units_30, units_prev_30, growth_status, stag_status, stock_qty, days_no_sale)
  select id, case sku when 'ZCHK2' then 20 else 0 end, case sku when 'ZCHK2' then 18 else 0 end,
         case sku when 'ZCHK2' then 'stable' else 'no_sales' end, case sku when 'ZCHK3' then 'high' else 'good' end,
         case sku when 'ZCHK2' then 100 else 12 end, case sku when 'ZCHK3' then 75 end
    from public.products where sku in ('ZCHK1', 'ZCHK2', 'ZCHK3')
on conflict (product_id) do update set units_30 = excluded.units_30, units_prev_30 = excluded.units_prev_30, growth_status = excluded.growth_status,
  stag_status = excluded.stag_status, stock_qty = excluded.stock_qty, days_no_sale = excluded.days_no_sale;
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare j jsonb := public.products_check(array['zchk1', ' PCHK2 ', '6290000000033', 'NOPE-1', 'zchk1']);
        it jsonb := j->'items';
        one jsonb;
begin
  assert jsonb_array_length(it) = 4, 'sku + partner sku + a shared barcode (2 products): ' || it::text;
  assert j->'not_found' = '["NOPE-1"]', 'not found: ' || (j->'not_found')::text;
  select x into one from jsonb_array_elements(it) x where x->>'sku' = 'ZCHK1';
  assert one->>'level' = 'bad' and one->>'matched_by' = 'sku', 'bad first';
  assert exists (select 1 from jsonb_array_elements(one->'checks') c where c->>'k' = 'not_live' and c->>'text' like '%الصورة مرفوضة%'), 'not live + Noon reason';
  assert exists (select 1 from jsonb_array_elements(one->'checks') c where c->>'k' = 'losing' and c->>'section' = 'price'), 'losing';
  assert exists (select 1 from jsonb_array_elements(one->'checks') c where c->>'k' = 'no_sales'), 'no sales with stock';
  select x into one from jsonb_array_elements(it) x where x->>'sku' = 'ZCHK2';
  assert one->>'level' = 'ok' and one->>'matched_by' = 'partner_sku' and one->'checks'->0->>'text' like 'تمام: باع 20%', 'ok product: ' || one::text;
  select x into one from jsonb_array_elements(it) x where x->>'sku' = 'ZCHK3';
  assert exists (select 1 from jsonb_array_elements(one->'checks') c where c->>'k' = 'stagnant' and c->>'level' = 'bad' and c->>'text' like '%75 يوم%'), 'stagnant';
  select x into one from jsonb_array_elements(it) x where x->>'sku' = 'ZCHK4';
  assert exists (select 1 from jsonb_array_elements(one->'checks') c where c->>'k' = 'no_cost'), 'no cost';
  assert (it->0->>'level') = 'bad', 'worst first';
  begin perform public.products_check(array['  ']); assert false, 'empty refused';
  exception when sqlstate '22023' then null; end;
end $$;
select set_config('request.jwt.claim.role', '', false);
reset role;
delete from public.product_movement where product_id in (select id from public.products where sku like 'ZCHK%');
delete from public.product_prices where product_id in (select id from public.products where sku like 'ZCHK%');
delete from public.noon_listing_status where sku like 'ZCHK%';
\echo 'products check tests passed'
