-- 0078 on live data: products with a Noon problem, by kind (counts only)
do $$ declare a uuid; begin
  select id into a from public.profiles where role = 'admin' and active order by created_at limit 1;
  perform set_config('request.jwt.claim.sub', a::text, false);
end $$;
with r as (select * from public.noon_problems())
select x->>'label' as problem, count(*) as products, sum(coalesce((x->>'qty')::int, 0)) as pieces
from r, jsonb_array_elements(r.problems) x group by 1 order by 2 desc;
select count(*) as products_with_problems from public.noon_problems();
