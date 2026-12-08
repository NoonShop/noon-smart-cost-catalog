-- Read-only, counts only: the new commerce tools on live data, and how long each takes
\pset footer off
\timing on
set role postgres;
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', (select id::text from public.profiles where role = 'admin' and active limit 1), false);
select count(*) liq, round(sum(locked_value)) locked, count(*) filter (where action_code = 'discount') disc, count(*) filter (where action_code = 'pull') pull,
       count(*) filter (where action_code = 'fix') fix, count(*) filter (where action_code = 'cost') nocost, count(*) filter (where action_code = 'ads') ads
  from public.liquidation_list();
select reason_code, count(*) from public.new_products_followup(14) group by 1 order by 2 desc;
select count(*) products, round(sum(revenue)) revenue, round(sum(profit)) profit, count(*) filter (where profit < 0) losing, count(*) filter (where profit is null) no_cost
  from public.product_profit(30);
select count(*) products, sum(undeliverable) undeliv, sum(cancelled) cancelled, count(*) filter (where unusual) unusual, max(store_rate) store_rate from public.returns_report(90);
select count(*) alerts, count(*) filter (where price_changed_after) changed_after from public.cost_alerts(90);
select verdict, count(*) from public.campaign_check((select jsonb_agg(jsonb_build_object('sku', sku, 'price', round(coalesce(noon_price, 50) * 0.8, 2))) from (select sku, noon_price from public.products order by id limit 200) x)) group by 1;
