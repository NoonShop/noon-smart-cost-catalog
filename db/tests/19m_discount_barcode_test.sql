-- Tests for 0062: a discount follows the barcode.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
insert into public.products (sku, product_name, barcode, unit_price, gross_cost, final_cost) values
  ('ZDSC1', 'one piece', '6291111111111', 10, 10, 10),
  ('ZDSC2', 'two pieces', '6291111111111', 10, 10, 10),
  ('ZDSC3', 'pinned', '6291111111111', 10, 10, 10),
  ('ZDSC4', 'other barcode', '6292222222222', 10, 10, 10),
  ('ZDSC5', 'no real barcode A', '#N/A', 10, 10, 10),
  ('ZDSC6', 'no real barcode B', '#N/A', 10, 10, 10);
update public.products set quantity = 2, final_cost = 20, gross_cost = 20 where sku = 'ZDSC2';
update public.products set cost_locked = true where sku = 'ZDSC3';
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare v numeric; t text;
begin
  perform public.set_product_discount('ZDSC1', 1.5, 'fixed');
  select discount_value, discount_type::text into v, t from public.products where sku = 'ZDSC2';
  assert v = 3 and t = 'fixed', 'amount per piece × 2: ' || v;
  assert (select final_cost from public.products where sku = 'ZDSC2') = 17, 'cost follows';
  assert (select discount_value from public.products where sku = 'ZDSC3') = 1.5, 'a pinned cost still takes the discount (0063)';
  assert (select discount_value from public.products where sku = 'ZDSC4') is null, 'other barcode untouched';
  perform public.set_product_discount('ZDSC2', 10, 'percent');
  assert (select discount_value from public.products where sku = 'ZDSC1') = 10 and (select discount_type::text from public.products where sku = 'ZDSC1') = 'percent', 'percent as is';
  perform public.set_product_discount('ZDSC1', null, null);
  assert (select discount_value from public.products where sku = 'ZDSC2') is null, 'removed from the others';
  perform public.set_product_discount('ZDSC5', 5, 'percent');
  assert (select discount_value from public.products where sku = 'ZDSC6') is null, '#N/A is not a shared barcode';
  assert (select count(*) from public.product_barcode_siblings('ZDSC1')) = 2, 'siblings listed';
  assert (select count(*) from public.product_barcode_siblings('ZDSC5')) = 0, 'no siblings on #N/A';
end $$;
select set_config('request.jwt.claim.role', '', false);
reset role;
\echo 'discount barcode tests passed'

-- 0063: a pinned cost follows the barcode; a discount reaches pinned siblings; released together
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
begin
  perform public.set_manual_cost('ZDSC1', 8, 'سعر المورد الجديد');
  assert (select cost_locked and unit_price = 8 and final_cost = 16 from public.products where sku = 'ZDSC2'), 'pinned on the 2-pack, its pieces apply';
  assert (select unit_price from public.products where sku = 'ZDSC4') = 10, 'other barcode untouched';
  perform public.set_product_discount('ZDSC1', 25, 'percent');
  assert (select discount_value from public.products where sku = 'ZDSC3') = 25, 'reaches a pinned sibling now';
  assert (select final_cost from public.products where sku = 'ZDSC2') = 12, 'pinned 8 × 2 − 25 %';
  perform public.unlock_manual_cost('ZDSC2');
  assert not exists (select 1 from public.products where sku in ('ZDSC1', 'ZDSC2', 'ZDSC3') and cost_locked), 'released together';
end $$;
select set_config('request.jwt.claim.role', '', false);
reset role;
\echo 'manual cost barcode tests passed'
