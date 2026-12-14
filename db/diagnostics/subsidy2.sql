-- Who pays the gap between our price and the lower price Noon sells at? (ratios only, last 30 days of orders)
with o as (select upper(sku) k, price, active_price, (active_price < price and sale_price is null) as gap from public.noon_offers),
f as (select f.*, o.price own, o.active_price act, o.gap from public.noon_item_fees f join o on o.k = upper(f.sku)
       where f.transaction_type = 'order' and f.order_date > current_date - 30 and o.price > 0)
select gap, count(*) as lines,
       round(avg(net_proceeds / own), 3) as net_vs_own, round(avg(total / own), 3) as paid_vs_own,
       round(avg(total / nullif(net_proceeds, 0)), 3) as paid_vs_net,
       round(avg(coalesce(order_subsidies, 0) / own), 3) as subsidy_vs_own,
       round(avg(coalesce(referral_fee, 0) / nullif(net_proceeds, 0)), 3) as referral_vs_net,
       round(avg(coalesce(fulfillment_fee, 0) / own), 3) as fbn_vs_own,
       round(avg(coalesce(shipping_credits, 0) / own), 3) as ship_credit_vs_own,
       round(avg(coalesce(other_order_fees, 0) / own), 3) as other_vs_own
  from f group by 1;
-- the gap products: is the gap the same % for many (a store-wide rule)?
select round(100 * (1 - active_price / price)) as gap_pct, count(*) from public.noon_offers
 where active_price < price and sale_price is null group by 1 order by 2 desc limit 8;
