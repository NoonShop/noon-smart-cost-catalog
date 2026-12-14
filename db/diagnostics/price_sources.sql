-- Where each price source agrees (aggregate counts only):
--   site = products.noon_price (catalog report active_price), cat_base = catalog report price,
--   live = Pricing API price (base), offer = Offer API price (listing check), sold = avg sold price last 4 days
with x as (
  select p.id, p.noon_price site, o.price cat_base, o.sale_price, o.sale_start, o.sale_end, o.active_price, o.updated_at as cat_at,
         l.price live, l.checked_at live_at, s.price offer, s.checked_at offer_at,
         (select sum(revenue_shipped) / nullif(sum(shipped_units), 0) from public.noon_daily_sales d
           where upper(d.sku) = upper(p.sku) and d.day > current_date - 4 and d.shipped_units > 0) sold
    from public.products p
    left join public.noon_offers o on upper(o.sku) = upper(p.sku)
    left join public.noon_live_prices l on l.partner_sku = upper(btrim(p.partner_sku))
    left join public.noon_listing_status s on upper(s.sku) = upper(p.sku)
)
select count(*) filter (where live is not null) as with_live,
       count(*) filter (where live = cat_base) as live_eq_cat_base,
       count(*) filter (where live <> cat_base) as live_ne_cat_base,
       count(*) filter (where offer = live) as offer_eq_live,
       count(*) filter (where offer = site) as offer_eq_site,
       count(*) filter (where offer is not null and offer <> live and offer <> site) as offer_other,
       count(*) filter (where live <> site) as live_ne_site,
       count(*) filter (where live <> site and sale_price is not null and sale_end >= current_date and coalesce(sale_start, current_date) <= current_date) as ne_with_running_sale,
       count(*) filter (where live <> site and site = sale_price) as ne_site_is_sale,
       count(*) filter (where live <> site and (sale_price is null or site <> sale_price)) as ne_not_sale,
       count(*) filter (where live <> site and (sale_price is null or site <> sale_price) and live = cat_base) as ne_not_sale_live_eq_base,
       min(cat_at) as cat_oldest, max(cat_at) as cat_newest, max(offer_at) as offer_newest
  from x;
-- for those whose site ≠ live: which is nearer to what sold in the last 4 days, by the reason
with x as (
  select p.noon_price site, o.price cat_base, o.sale_price, o.sale_end, o.sale_start, l.price live, s.price offer,
         (select sum(revenue_shipped) / nullif(sum(shipped_units), 0) from public.noon_daily_sales d
           where upper(d.sku) = upper(p.sku) and d.day > current_date - 4 and d.shipped_units > 0) sold
    from public.products p
    left join public.noon_offers o on upper(o.sku) = upper(p.sku)
    join public.noon_live_prices l on l.partner_sku = upper(btrim(p.partner_sku))
    left join public.noon_listing_status s on upper(s.sku) = upper(p.sku)
   where l.price is not null and l.price <> p.noon_price
)
select case when site = sale_price and sale_end >= current_date then 'site = running sale'
            when site = sale_price then 'site = sale, dates over/none'
            when site = cat_base then 'site = catalog base' else 'site = other' end as why,
       count(*) as products, count(sold) as sold,
       count(*) filter (where abs(sold - site) < abs(sold - live)) as sold_near_site,
       count(*) filter (where abs(sold - live) < abs(sold - site)) as sold_near_live,
       count(*) filter (where offer = live) as offer_eq_live, count(*) filter (where offer = site) as offer_eq_site
  from x group by 1 order by 2 desc;
