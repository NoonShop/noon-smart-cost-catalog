-- Products whose active price is under their own price with no sale price (Noon's own discount?):
-- on their recent orders, what did Noon count as the selling price, and did Noon add a subsidy? (ratios only)
with d as (select upper(o.sku) k, o.price, o.active_price from public.noon_offers o
            where o.active_price < o.price and o.sale_price is null)
select count(*) as order_lines, count(distinct f.sku) as products,
       round(avg(f.net_proceeds / d.price), 3) as net_vs_own_price,
       round(avg(f.net_proceeds / d.active_price), 3) as net_vs_active_price,
       count(*) filter (where coalesce(f.order_subsidies, 0) <> 0) as with_subsidy,
       round(avg((f.net_proceeds + coalesce(f.order_subsidies, 0)) / d.price), 3) as net_plus_subsidy_vs_own,
       round(avg(f.total / d.price), 3) as paid_vs_own_price
  from public.noon_item_fees f join d on d.k = upper(f.sku)
 where f.transaction_type = 'order' and f.order_date > current_date - 30;
-- same for products with no discount at all (baseline)
with d as (select upper(o.sku) k, o.price from public.noon_offers o where o.active_price = o.price and o.sale_price is null)
select count(*) as order_lines, round(avg(f.net_proceeds / d.price), 3) as net_vs_own_price,
       count(*) filter (where coalesce(f.order_subsidies, 0) <> 0) as with_subsidy
  from public.noon_item_fees f join d on d.k = upper(f.sku)
 where f.transaction_type = 'order' and f.order_date > current_date - 30;
