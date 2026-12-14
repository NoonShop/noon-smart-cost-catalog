-- Per order line, last 30 days, products sold below our own price: does Noon's subsidy cover the gap? (medians)
with o as (select upper(sku) k, price from public.noon_offers where price > 0),
f as (select f.net_proceeds net, f.total, coalesce(f.order_subsidies, 0) sub, o.price own
        from public.noon_item_fees f join o on o.k = upper(f.sku)
       where f.transaction_type = 'order' and f.order_date > current_date - 30 and f.net_proceeds > 0)
select case when net < own * 0.98 then 'sold below own price' else 'sold at own price' end as grp, count(*) as lines,
       count(*) filter (where sub > 0) as with_subsidy,
       percentile_cont(0.5) within group (order by sub / nullif(own - net, 0)) filter (where net < own * 0.98) as median_subsidy_vs_gap,
       percentile_cont(0.5) within group (order by total / own) as median_paid_vs_own,
       percentile_cont(0.5) within group (order by total / net) as median_paid_vs_sold,
       percentile_cont(0.5) within group (order by sub / net) as median_subsidy_vs_sold
  from f group by 1;
