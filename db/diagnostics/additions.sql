-- Read-only, counts only: data available for profit / returns / cost alerts / liquidation / new products
\pset footer off
select item_status, count(*) items, min(order_placed_at)::date first_day, count(*) filter (where order_placed_at > now() - interval '90 days') last_90
  from public.noon_orders group by 1 order by 2 desc;
select count(*) rows, count(distinct sku) skus, min(day), max(day), sum(shipped_units) shipped, sum(cancelled_units) cancelled,
       round(sum(revenue_shipped)) revenue, count(*) filter (where revenue_shipped > 0) rows_with_rev
  from public.noon_daily_sales where day > current_date - 90;
select change_type, count(*), count(*) filter (where new_final_cost > previous_final_cost) increases,
       count(*) filter (where created_at > now() - interval '90 days') last_90 from public.cost_history group by 1;
select count(*) from public.noon_price_history where created_at > now() - interval '90 days';
select stag_status, count(*), sum(stock_qty) from public.product_movement group by 1 order by 2 desc;
select count(*) priced, count(*) filter (where margin_now < 0) loss, count(*) filter (where margin_now < (select target_pct/100 from public.pricing_settings)) below_target from public.product_prices;
