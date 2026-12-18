-- Tests for 0080: Odoo picture shown only when Noon has none
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
select set_config('request.jwt.claim.role', 'service_role', false);
select public.apply_product_thumbs('[{"sku":"THUMB1","mime":"image/png","data":"iVBORw0KGgo="},{"sku":"THUMB2","mime":"image/png","data":"AAAA"},{"sku":"THUMB3"},{"sku":"THUMB4","mime":"text/html","data":"PGI+"}]');
select public.apply_noon_product_images('[{"sku":"THUMB2","url":"https://f.nooncdn.com/p/t2.jpg"}]');
do $$ begin
  assert (select data is null from public.product_thumbs where sku = 'THUMB3'), 'no picture written down';
  assert not exists (select 1 from public.product_thumbs where sku = 'THUMB4'), 'only images';
end $$;
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
set role authenticated;
do $$
declare ok boolean := false;
begin
  assert (select url from public.product_images(array['thumb1'])) = 'data:image/png;base64,iVBORw0KGgo=', 'Odoo picture';
  assert (select url from public.product_images(array['THUMB2'])) = 'https://f.nooncdn.com/p/t2.jpg', 'Noon wins';
  assert (select count(*) from public.product_images(array['THUMB3'])) = 0, 'none';
  begin perform public.apply_product_thumbs('[]'); exception when others then ok := true; end;
  assert ok, 'members cannot write';
end $$;
select set_config('request.jwt.claim.role', '', false);
reset role;
\echo 'odoo thumbs tests passed'
