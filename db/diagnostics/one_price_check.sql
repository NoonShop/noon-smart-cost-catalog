-- one product (owner asked): does the Offer API price match Noon's «السعر النهائي» (23) and the Pricing API the base (30)? booleans only
select (l.price = 23) as offer_is_23, (p.noon_price = 30) as live_is_30, (o.active_price = 30) as catalog_is_30,
       (o.sale_price is not null) as has_catalog_sale, l.checked_at::date as offer_day
from public.products p
left join public.noon_listing_status l on upper(l.sku) = upper(p.sku)
left join public.noon_offers o on upper(o.partner_sku) = upper(p.sku)
where upper(p.sku) = upper('ZA1D04642AC6A9BA5A81EZ-1');
