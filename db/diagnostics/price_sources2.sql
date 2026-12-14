-- site price vs the catalog report's active price (aggregate counts only)
select count(*) filter (where p.noon_price = o.active_price) as site_eq_active,
       count(*) filter (where p.noon_price <> o.active_price) as site_ne_active,
       count(*) filter (where o.active_price < o.price and (o.sale_price is null or o.active_price <> o.sale_price)) as active_below_base_not_sale,
       count(*) filter (where o.active_price = o.sale_price) as active_is_sale,
       count(*) filter (where o.active_price = o.price) as active_is_base
  from public.products p join public.noon_offers o on upper(o.sku) = upper(p.sku);
