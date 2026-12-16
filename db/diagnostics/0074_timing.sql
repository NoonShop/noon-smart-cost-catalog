-- 0074 on live data: how long the sidebar counts and the whole-catalog check take (counts and times only)
do $$
declare t0 timestamptz; j jsonb; a uuid;
begin
  select id into a from public.profiles where role = 'admin' and active order by created_at limit 1;
  perform set_config('request.jwt.claim.sub', a::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  t0 := clock_timestamp(); j := public.nav_counts();
  raise notice 'nav_counts % ms: catalog=% losing=% review=% offers_losing=%', round(extract(epoch from clock_timestamp() - t0) * 1000),
    j->>'catalog', j->>'losing', j->>'review', j->>'offers_losing';
  t0 := clock_timestamp(); j := public.products_check_all();
  raise notice 'products_check_all % ms: items=%', round(extract(epoch from clock_timestamp() - t0) * 1000), jsonb_array_length(j->'items');
  raise notice 'pictures so far: %', (select count(*) from public.noon_product_images);
end $$;
