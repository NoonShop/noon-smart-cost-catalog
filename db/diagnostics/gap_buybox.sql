-- Is "active price below our price, no sale" really another seller's lower price (we lost the Buy Box)? (ratios only)
with o as (select upper(sku) k, price, active_price,
                  case when active_price < price and sale_price is null then
                       case when active_price / price > 0.98 then 'gap <2%' else 'gap ≥2%' end else 'no gap' end as grp
             from public.noon_offers where listed),
s as (select upper(sku) k, avg(buy_box_pct) bb, sum(shipped_units) u, sum(your_visitors) yv, sum(total_visitors) tv
        from public.noon_daily_sales where day > current_date - 30 group by 1)
select grp, count(*) as products, count(s.k) as with_sales_rows,
       round(avg(s.bb), 1) as avg_buy_box_pct,
       round(100.0 * sum(s.yv) / nullif(sum(s.tv), 0), 1) as our_share_of_visitors_pct,
       round(avg(s.u), 2) as avg_units_30d
  from o left join s using (k) group by 1 order by 1;
-- this product
select round(avg(buy_box_pct), 1) as bb_30d, sum(your_visitors) as our_visitors, sum(total_visitors) as all_visitors, sum(shipped_units) as units
  from public.noon_daily_sales where upper(sku) = 'Z832C7AA93E094C289AF5Z-1' and day > current_date - 30;
