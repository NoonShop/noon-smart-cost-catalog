-- Tests for 0074: sidebar counts + product pictures
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
select set_config('request.jwt.claim.role', 'service_role', false);
select public.apply_noon_product_images('[{"sku":"ZIMG1","url":"https://f.nooncdn.com/p/a.jpg"},{"sku":"ZIMG2","url":"http://bad"},{"sku":"","url":"https://x"}]');
do $$ begin
  assert (select count(*) from public.noon_product_images where sku like 'ZIMG%' and url is not null) = 1, 'only the good https row';
  assert (select url from public.noon_product_images where sku = 'ZIMG2') is null, 'bad url = checked, no picture';
  assert public.apply_noon_product_images('[{"sku":"ZIMG1","url":"https://f.nooncdn.com/p/a.jpg"}]') = 0, 'same url = no write';
  assert public.apply_noon_product_images('[{"sku":"ZIMG1","url":"https://f.nooncdn.com/p/b.jpg"}]') = 1, 'new url updates';
  perform public.apply_noon_product_images('[{"sku":"ZIMG1"}]');
  assert (select url from public.noon_product_images where sku = 'ZIMG1') = 'https://f.nooncdn.com/p/b.jpg', 'no url never wipes a picture';
end $$;
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
set role authenticated;
do $$
declare j jsonb; ok boolean := false;
begin
  assert (select url from public.product_images(array['zimg1'])) = 'https://f.nooncdn.com/p/b.jpg', 'case-insensitive lookup';
  j := public.nav_counts();
  assert (j->>'catalog')::int >= 0 and j ? 'losing' and j ? 'review' and j ? 'offers_losing' and j ? 'team', j::text;
  begin perform public.apply_noon_product_images('[]'); exception when others then ok := true; end;
  assert ok, 'members cannot write pictures';
end $$;
select set_config('request.jwt.claim.role', '', false);
reset role;
\echo 'nav counts / images tests passed'
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
set role authenticated;
do $$
declare j jsonb;
begin
  j := public.products_check_all();
  assert (j->>'whole_catalog')::boolean and jsonb_array_length(j->'items') >= (select count(*) from public.products) - 0, j::text;
  assert array_length(public.catalog_skus(), 1) = (select count(*) from public.products), 'catalog_skus: every product (0082)';
end $$;
reset role;
\echo 'products check (whole catalog) tests passed'
