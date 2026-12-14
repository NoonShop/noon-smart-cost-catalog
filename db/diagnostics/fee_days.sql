-- Which day does Noon's finance report date an item? Units per day (counts only), last 45 days
with s as (select day d, sum(shipped_units) su from public.noon_daily_sales where day > current_date - 45 group by 1),
fo as (select order_date d, count(*) fu from public.noon_item_fees where transaction_type = 'order' and order_date > current_date - 60 group by 1),
ft as (select transaction_date d, count(*) tu from public.noon_item_fees where transaction_type = 'order' and transaction_date > current_date - 60 group by 1)
select g.d::date, s.su as sales_units, fo.fu as fee_units_by_order_day, ft.tu as fee_units_by_txn_day
  from generate_series(current_date - 44, current_date, '1 day') g(d)
  left join s on s.d = g.d left join fo on fo.d = g.d left join ft on ft.d = g.d order by 1;
select round(avg(transaction_date - order_date), 1) as avg_lag_days, percentile_cont(0.9) within group (order by transaction_date - order_date) as p90_lag
  from public.noon_item_fees where transaction_type = 'order' and transaction_date > current_date - 60;
