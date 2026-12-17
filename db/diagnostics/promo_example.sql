-- the owner's Noon-funded example: what the catalog report shows for it (booleans only)
select p.noon_price = 23 as final_23, p.noon_base_price = 30 as base_30,
       o.price = 30 as cat_price_30, o.active_price = 23 as cat_active_23, o.active_price = 30 as cat_active_30, o.active_price is null as cat_active_null,
       o.sale_price is not null as cat_has_sale, o.sale_price = 23 as cat_sale_23,
       (select count(*) from public.noon_item_fees f where upper(f.sku) = upper(p.sku) and f.order_date > current_date - 30 and f.order_subsidies > 0) as subsidy_lines_30d
from public.products p left join public.noon_offers o on upper(o.partner_sku) = upper(p.partner_sku)
where upper(p.sku) = 'ZA1D04642AC6A9BA5A81EZ-1';
