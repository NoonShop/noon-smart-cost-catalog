-- The first Pricing-API price update: how the changed prices moved (aggregate ratios only)
with h as (
  select h.product_id, h.previous_price, h.new_price, round(h.new_price / nullif(h.previous_price, 0), 2) as ratio
    from public.noon_price_history h
   where h.source = 'api' and h.import_run_id is null and h.created_at > now() - interval '3 hours'
)
select case when ratio is null then 'no old price' when ratio between 1.14 and 1.16 then '≈ ×1.15 (VAT?)'
            when ratio between 0.86 and 0.88 then '≈ ÷1.15 (VAT?)' when ratio > 1 then 'up' else 'down' end as move,
       pp.vat_exempt, p.noon_price_basis, count(*) as products,
       round(avg(ratio), 3) as avg_ratio, percentile_cont(0.5) within group (order by ratio) as median_ratio
  from h join public.products p on p.id = h.product_id left join public.product_prices pp on pp.product_id = h.product_id
 group by 1, 2, 3 order by 4 desc;
-- did those products sell lately at the old or the new price? (average sold price vs old/new, ratio of counts)
with h as (select distinct on (product_id) product_id, previous_price, new_price from public.noon_price_history
            where source = 'api' and import_run_id is null and created_at > now() - interval '3 hours' order by product_id, id desc),
s as (select upper(sku) k, sum(revenue_shipped) / nullif(sum(shipped_units), 0) avgp from public.noon_daily_sales
       where day > current_date - 4 and shipped_units > 0 group by 1)
select count(*) as sold_lately,
       count(*) filter (where abs(s.avgp - h.new_price) < abs(s.avgp - h.previous_price)) as closer_to_new,
       count(*) filter (where abs(s.avgp - h.new_price) > abs(s.avgp - h.previous_price)) as closer_to_old
  from h join public.products p on p.id = h.product_id join s on s.k = upper(p.sku);
select count(*) filter (where o.sale_price is not null and o.sale_end >= current_date) as offers_with_running_sale_dates,
       count(*) filter (where p.noon_price_basis = 'sale') as using_sale
  from public.products p left join public.noon_offers o on upper(o.sku) = upper(p.sku);
