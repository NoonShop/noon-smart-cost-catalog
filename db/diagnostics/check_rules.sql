-- Read-only: how much daily history we have for the products-check rules and the pack-count scan (counts only)
\pset footer off
begin read only;
select 'stock' t, min(day) first_day, max(day) last_day, count(distinct day) days, count(*) rows,
       count(*) filter (where qty = 0) zero_rows, round(count(*)::numeric / nullif(count(distinct day), 0)) skus_per_day
  from public.noon_daily_stock
union all
select 'sales', min(day), max(day), count(distinct day), count(*), count(*) filter (where gross_units = 0), round(count(*)::numeric / nullif(count(distinct day), 0))
  from public.noon_daily_sales;
select count(*) products, count(*) filter (where odoo_product_ref is not null) with_odoo_name,
       count(*) filter (where quantity > 1) qty_gt1,
       count(*) filter (where product_name ~* '(pack of|[0-9] ?(pack|pcs|pieces)|عبوات|عبوتين|علبتين|قطع|x ?[0-9]|[0-9] ?x)') name_has_count
  from public.products;
select count(*) filter (where last_in_day is not null) with_inbound, count(*) filter (where days_since_in < 14) new_14,
       count(*) filter (where sales_partial) partial
  from public.product_movement;
rollback;
