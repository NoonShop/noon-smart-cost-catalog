-- where a lower "final" price could come from: how often each source disagrees with products.noon_price (counts only)
select
  count(*) filter (where l.price is not null and p.noon_price is not null and l.price < p.noon_price - 0.01) as offer_api_lower,
  count(*) filter (where l.price is not null and p.noon_price is not null and l.price > p.noon_price + 0.01) as offer_api_higher,
  count(*) filter (where l.price is not null and p.noon_price is not null and abs(l.price - p.noon_price) <= 0.01) as offer_api_same,
  count(*) filter (where o.active_price is not null and p.noon_price is not null and o.active_price < p.noon_price - 0.01) as catalog_active_lower,
  count(*) filter (where o.sale_price is not null and (o.sale_end is null or o.sale_end >= now()) and o.sale_price < p.noon_price - 0.01) as catalog_sale_lower,
  max(l.checked_at) as offer_checked, max(p.noon_price_checked_at) as live_checked
from public.products p
left join public.noon_listing_status l on upper(l.sku) = upper(p.sku)
left join public.noon_offers o on upper(o.partner_sku) = upper(p.sku);
