\pset pager off
-- products with Noon stock, no orders in 2 years: do they sell in the daily sales report?
select 'never-sold check' as what,
  count(*) as with_stock_no_orders,
  count(*) filter (where m.units_30 > 0) as but_sales_report_30d,
  count(*) filter (where exists (select 1 from public.noon_daily_sales d where upper(d.sku) = upper(p.sku) and d.gross_units > 0)) as any_sales_report
from public.products p join public.product_movement m on m.product_id = p.id
join public.product_supply_stats s on s.product_id = p.id
where coalesce(m.stock_qty, 0) > 0 and s.units_730 = 0;
-- do order SKUs match product SKUs?
select 'order sku match' as what, count(distinct upper(o.sku)) as order_skus,
  count(distinct upper(o.sku)) filter (where exists (select 1 from public.products p where upper(p.sku) = upper(o.sku))) as matched
from public.noon_orders o where o.order_placed_at > now() - interval '90 days';
select 'order sku examples' as what, o.sku, count(*) from public.noon_orders o
 where o.order_placed_at > now() - interval '90 days'
   and not exists (select 1 from public.products p where upper(p.sku) = upper(o.sku))
 group by 2 order by 3 desc limit 8;
select 'sales vs orders 30d' as what,
  (select sum(gross_units) from public.noon_daily_sales where day > (select max(day) from public.noon_daily_sales) - 30) as sales_report,
  (select count(*) from public.noon_orders where order_placed_at > now() - interval '30 days' and item_status not in ('cancelled','undeliverable')) as orders;
select 'monthly orders' as what, to_char(date_trunc('month', order_placed_at), 'YYYY-MM') as mon, count(*)
  from public.noon_orders where order_placed_at > now() - interval '13 months' and item_status not in ('cancelled','undeliverable')
 group by 2 order by 2;
