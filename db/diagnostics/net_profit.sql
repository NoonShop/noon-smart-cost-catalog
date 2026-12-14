-- Net profit inputs on real data: timing and shares of sales only (no money amounts)
\timing on
with r as (select * from app_private.net_profit_rows((select max(day) from public.noon_daily_sales) - 29, (select max(day) from public.noon_daily_sales))),
c as (select r.*, p.final_cost * r.units as cost from r left join public.products p on p.id = r.product_id)
select app_private.net_profit_cutoff() as cutoff, count(*) as rows, count(distinct d) as days, count(*) filter (where est) as est_rows,
       round(100 * sum(-fees) filter (where cost is not null) / nullif(sum(sales) filter (where cost is not null), 0), 1) as fees_pct,
       round(100 * sum(-adj) filter (where cost is not null) / nullif(sum(sales) filter (where cost is not null), 0), 1) as adj_pct,
       round(100 * sum(cost) / nullif(sum(sales) filter (where cost is not null), 0), 1) as cost_pct,
       round(100 * sum(sales) filter (where cost is null) / nullif(sum(sales), 0), 1) as no_cost_share_pct,
       count(distinct product_id) filter (where cost is not null) as products,
       count(distinct k) filter (where product_id is null) as unmatched
  from c;
