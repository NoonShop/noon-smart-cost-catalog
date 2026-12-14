-- The owner asked about one product (Z832C7AA93E094C289AF5Z-1): every price the site has for it
select p.sku, p.partner_sku, p.noon_price, p.noon_price_source, pp.vat_exempt, pp.current_price from public.products p
  left join public.product_prices pp on pp.product_id = p.id where upper(p.sku) like 'Z832C7AA93E094C289AF5Z%';
select sku, partner_sku, price, sale_price, sale_start, sale_end, active_price, is_active, listed, updated_at from public.noon_offers where upper(sku) like 'Z832C7AA93E094C289AF5Z%';
select sku, live, is_active, price, net_stock, checked_at from public.noon_listing_status where upper(sku) like 'Z832C7AA93E094C289AF5Z%';
select l.* from public.noon_live_prices l join public.products p on l.partner_sku = upper(btrim(p.partner_sku)) where upper(p.sku) like 'Z832C7AA93E094C289AF5Z%';
select day, field, old_value, new_value from public.noon_product_changes where upper(sku) like 'Z832C7AA93E094C289AF5Z%' and field in ('price','sale_price','active_price','listed') order by id desc limit 10;
select day, shipped_units, revenue_shipped, round(revenue_shipped / nullif(shipped_units, 0), 2) as avg from public.noon_daily_sales where upper(sku) like 'Z832C7AA93E094C289AF5Z%' and shipped_units > 0 order by day desc limit 6;
-- how common: active below price with no sale price, by VAT class; and the ratio
select pp.vat_exempt, count(*) as products, round(avg(o.active_price / o.price), 4) as avg_ratio,
       count(*) filter (where abs(o.active_price * 1.15 - o.price) < 0.6) as ratio_is_vat,
       count(*) filter (where abs(o.active_price / o.price - 0.8738) < 0.003) as ratio_like_this
  from public.noon_offers o join public.products p on upper(p.sku) = upper(o.sku) left join public.product_prices pp on pp.product_id = p.id
 where o.active_price < o.price and o.sale_price is null group by 1;
