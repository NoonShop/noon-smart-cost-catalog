-- What Noon's item-level finance report holds (counts and shares only — no money amounts in the public log)
select transaction_type, count(*) as rows, count(*) filter (where sku is null or sku = '') as no_sku,
       min(transaction_date) as first_day, max(transaction_date) as last_day,
       count(*) filter (where coalesce(non_order_fees, 0) <> 0) as with_non_order_fees,
       count(*) filter (where coalesce(other_order_fees, 0) <> 0) as with_other_fees,
       count(*) filter (where coalesce(order_subsidies, 0) <> 0) as with_subsidies,
       round(100 * sum(abs(coalesce(referral_fee, 0))) / nullif(sum(abs(coalesce(net_proceeds, 0)) + abs(coalesce(referral_fee, 0)) + abs(coalesce(fulfillment_fee, 0))), 0), 1) as referral_share_pct,
       round(100 * sum(abs(coalesce(non_order_fees, 0))) / nullif(sum(abs(coalesce(total, 0))), 0), 1) as non_order_vs_total_pct
  from public.noon_item_fees group by 1 order by 2 desc;
select count(*) as days_of_sales, min(day), max(day) from public.noon_daily_sales;
