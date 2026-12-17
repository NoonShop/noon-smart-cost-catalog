-- the products on a lower storefront price: who pays the discount? (counts only)
with promo as (
  select p.id, p.sku, p.partner_sku, p.noon_price as final, p.noon_base_price as base
    from public.products p where p.noon_price_basis = 'final' and p.noon_base_price > p.noon_price + 0.01),
f as (select upper(sku) as usku, sum(coalesce(order_subsidies, 0)) as subs, count(*) as lines
        from public.noon_item_fees where order_date > current_date - 45 group by 1)
select count(*) as promo_products,
  count(*) filter (where o.partner_sku is null) as no_catalog_row,
  count(*) filter (where o.active_price is not null and abs(o.active_price - pr.final) <= 0.01) as catalog_active_eq_final,
  count(*) filter (where o.active_price is not null and abs(o.active_price - pr.base) <= 0.01) as catalog_active_eq_base,
  count(*) filter (where o.sale_price is not null and (o.sale_end is null or o.sale_end >= current_date) and (o.sale_start is null or o.sale_start <= current_date)) as seller_sale_now,
  count(*) filter (where f.subs > 0) as with_noon_subsidy_lines,
  count(*) filter (where f.subs > 0 and o.active_price is not null and abs(o.active_price - pr.base) <= 0.01) as subsidy_and_active_base,
  count(*) filter (where f.subs > 0 and o.active_price is not null and abs(o.active_price - pr.final) <= 0.01) as subsidy_and_active_final,
  max(o.updated_at) as catalog_at
from promo pr
left join public.noon_offers o on upper(o.partner_sku) = upper(pr.partner_sku)
left join f on f.usku = upper(pr.sku);
select count(*) filter (where order_subsidies > 0) as lines_with_subsidy, count(*) as lines, min(order_date), max(order_date) from public.noon_item_fees;
