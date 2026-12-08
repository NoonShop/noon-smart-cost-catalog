-- Read-only facts for planning (aggregates only, no product data)
\pset pager off
select 'orders by status' as what, item_status, count(*), min(order_placed_at)::date, max(order_placed_at)::date, bool_or(is_fbn)
  from public.noon_orders group by 2 order by 3 desc;
select 'orders by warehouse' as what, warehouse_code, is_fbn, count(*) from public.noon_orders group by 2, 3 order by 4 desc limit 10;
select 'ranges' as what,
  (select min(day) from public.noon_daily_sales) sales_from, (select max(day) from public.noon_daily_sales) sales_to,
  (select min(day) from public.noon_daily_stock) stock_from, (select max(day) from public.noon_daily_stock) stock_to,
  (select count(distinct day) from public.noon_daily_stock) stock_days,
  (select min(order_placed_at)::date from public.noon_orders) orders_from;
select 'sales cols' as what, sum(gross_units) gross, sum(shipped_units) shipped, sum(cancelled_units) cancelled
  from public.noon_daily_sales where day > current_date - 90;
select 'orders 90d' as what, item_status, count(*) from public.noon_orders where order_placed_at > now() - interval '90 days' group by 2 order by 3 desc;
select 'fee types' as what, transaction_type, count(*) from public.noon_item_fees group by 2 order by 3 desc limit 12;
select 'stock today' as what, count(*) filter (where qty > 0) skus_with_stock, sum(qty) units,
  sum(qty * p.final_cost) filter (where p.final_cost is not null) value, sum(qty) filter (where p.final_cost is null) units_no_cost
  from public.noon_daily_stock s left join public.products p on upper(p.sku) = upper(s.sku)
 where s.day = (select max(day) from public.noon_daily_stock);
select 'settings' as what, key, value from public.app_settings order by key;
select 'transfers' as what, source, direction, count(*), min(done_at)::date, max(done_at)::date from public.odoo_noon_transfers group by 2, 3;
