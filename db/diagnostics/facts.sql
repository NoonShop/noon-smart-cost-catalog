-- Read-only aggregates of the Noon team tools (counts and totals only), as a signed-in member
\pset pager off
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', (select id::text from public.profiles where role = 'admin' and active limit 1), false) \gset
set role authenticated;
\timing on
select 'restock' as what, status, count(*), sum(need_min) need_min, sum(need_max) need_max, sum(transfer_qty) transfer,
       sum(buy_qty) buy, round(sum(need_value)) need_value, round(sum(buy_value)) buy_value,
       count(*) filter (where final_cost is null) no_cost, count(*) filter (where po_packs > 0) with_po
  from public.restock_list() group by 2;
select 'restock all' as what, status, rate_basis, count(*) from public.restock_list(true) group by 2, 3 order by 2, 3;
select 'restock top10 by value' as what, round(need_value) v, need_max, stock, round(daily_rate, 2) rate, transfer_qty, buy_qty, po_packs
  from public.restock_list() order by need_value desc nulls last limit 10;
select 'inventory' as what, j->'day' as last_day, j->'summary' as summary, jsonb_array_length(j->'daily') as daily_points,
       jsonb_array_length(j->'monthly') as months from (select public.noon_inventory(90) j) x;
select 'inventory daily' as what, m->>'day' as d, m->>'units' as units, m->>'value' as val
  from (select jsonb_array_elements(public.noon_inventory(90)->'daily') m) x;
select 'inventory monthly' as what, m->>'month' as mon, m->>'units' as units, m->>'value' as val
  from (select jsonb_array_elements(public.noon_inventory(90)->'monthly') m) x;
select 'shortage' as what, sign(gap) dir, count(*), round(sum(gap)) pieces, round(sum(gap_value)) value,
       min(from_day), max(to_day) from public.noon_shortage() group by 2;
select 'shortage gap size' as what, case when gap_pct <= -50 then '<= -50%' when gap_pct <= -20 then '-50..-20%'
       when gap_pct <= -5 then '-20..-5%' when gap_pct < 0 then '-5..0%' when gap_pct < 5 then '0..5%' else '>= 5%' end b, count(*)
  from public.noon_shortage() group by 2 order by 2;
select 'ads' as what, grp, count(*), sum(stock) units, round(sum(stock_value)) value from public.ad_candidates() group by 2;
reset role;
