-- «العروض» on real data (counts only; the function needs a signed-in member, so its body is repeated through a role switch)
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', (select id::text from public.profiles where role = 'admin' and active limit 1), false);
set role authenticated;
select status, kind, count(*) as products,
       count(*) filter (where profit < 0) as losing, count(*) filter (where final_price < target_price) as below_target,
       count(*) filter (where units_7 = 0) as no_sales_7d, round(avg(discount_pct), 1) as avg_discount
  from public.running_offers() group by 1, 2 order by 1, 2;
reset role;
