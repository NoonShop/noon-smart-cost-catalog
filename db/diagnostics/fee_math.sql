-- How Noon's item finance columns add up (ratios and signs only — no money amounts)
select transaction_type,
  round(avg(case when net_proceeds > 0 then 1 when net_proceeds < 0 then -1 else 0 end), 3) as net_sign,
  round(avg(case when referral_fee > 0 then 1 when referral_fee < 0 then -1 else 0 end), 3) as ref_sign,
  round(avg(case when total > 0 then 1 when total < 0 then -1 else 0 end), 3) as total_sign,
  round(avg(abs(total - (coalesce(net_proceeds,0)+coalesce(referral_fee,0)+coalesce(fulfillment_fee,0)+coalesce(shipping_credits,0)
         +coalesce(other_order_fees,0)+coalesce(order_subsidies,0)+coalesce(non_order_fees,0)))), 3) as diff_sum_all,
  round(avg(abs(total - coalesce(net_proceeds,0))), 3) as diff_total_net,
  round(100 * sum(total) / nullif(sum(net_proceeds), 0), 1) as total_vs_net_pct,
  round(100 * sum(referral_fee + fulfillment_fee) / nullif(sum(net_proceeds + 0), 0), 1) as fees_vs_net_pct,
  count(distinct order_nr) as orders
from public.noon_item_fees where transaction_date >= date '2026-10-01' group by 1;
-- sku shape: matches the catalog?
select count(*) filter (where p.sku is not null) as matched, count(*) filter (where p.sku is null) as unmatched,
       count(*) filter (where p.sku is null and f.sku ~ '-[0-9]+$') as unmatched_with_suffix
  from (select distinct upper(sku) sku from public.noon_item_fees where transaction_date >= date '2026-10-01') f
  left join (select upper(sku) sku from public.products) p using (sku);
-- revenue in fees vs the daily sales report, same window (ratio only)
select round(100 * (select sum(net_proceeds) from public.noon_item_fees where transaction_type = 'order' and order_date between date '2026-10-01' and date '2026-11-30')
       / nullif((select sum(revenue_shipped) from public.noon_daily_sales where day between date '2026-10-01' and date '2026-11-30'), 0), 1) as fees_net_vs_sales_revenue_pct,
  (select max(transaction_date) from public.noon_item_fees) as last_fee_day,
  (select max(order_date) from public.noon_item_fees) as last_order_day;
-- what an order_update usually is
select count(*) filter (where net_proceeds < 0) as negative_net, count(*) filter (where net_proceeds = 0 or net_proceeds is null) as zero_net,
       count(*) filter (where net_proceeds > 0) as positive_net from public.noon_item_fees where transaction_type = 'order_update' and transaction_date >= date '2026-10-01';
