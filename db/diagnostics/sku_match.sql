-- Read-only: which order SKUs (last 90 days) are not tied to a site product, and where a tie could come from.
-- Counts only (the repo is public).
\pset footer off
create temp table u as
select upper(o.sku) as raw, regexp_replace(upper(btrim(o.sku)), '-[0-9]+$', '') as k, count(*) as units
  from public.noon_orders o
 where o.item_status not in ('cancelled', 'undeliverable') and o.order_placed_at > now() - interval '90 days'
   and not exists (select 1 from public.products p where upper(p.sku) = upper(o.sku))
   and not exists (select 1 from app_private.order_sku_map m where m.noon_k = regexp_replace(upper(o.sku), '-[0-9]+$', ''))
 group by 1, 2;

select (select count(*) from public.noon_orders where item_status not in ('cancelled','undeliverable')
          and order_placed_at > now() - interval '90 days') as units_90, sum(units) as unmatched_units,
       count(distinct k) as unmatched_skus,
       count(*) filter (where raw ~ '-[0-9]+$') as with_suffix from u;
select left(k, 1) as first_char, count(distinct k) as skus, sum(units) as units from u group by 1 order by 3 desc;
select 'products.partner_sku' as source, count(distinct u.k) skus, sum(u.units) units from u
  where exists (select 1 from public.products p where upper(btrim(p.partner_sku)) in (u.k, u.raw))
union all select 'products.noon_url', count(distinct u.k), sum(u.units) from u
  where exists (select 1 from public.products p where upper(p.noon_url) like '%/' || u.k || '/%')
union all select 'noon_offers.sku', count(distinct u.k), sum(u.units) from u
  where exists (select 1 from public.noon_offers f where upper(f.sku) in (u.k, u.raw))
union all select 'offers→product (partner_sku)', count(distinct u.k), sum(u.units) from u
  where exists (select 1 from public.noon_offers f join public.products p
                  on upper(btrim(p.partner_sku)) = upper(btrim(f.partner_sku)) or upper(p.sku) = upper(btrim(f.partner_sku))
                 where upper(f.sku) in (u.k, u.raw))
union all select 'daily_sales.sku', count(distinct u.k), sum(u.units) from u
  where exists (select 1 from public.noon_daily_sales s where upper(s.sku) in (u.k, u.raw))
union all select 'sales→product (partner_sku)', count(distinct u.k), sum(u.units) from u
  where exists (select 1 from public.noon_daily_sales s join public.products p
                  on upper(btrim(p.partner_sku)) = upper(btrim(s.partner_sku)) or upper(p.sku) = upper(btrim(s.partner_sku))
                 where upper(s.sku) in (u.k, u.raw))
union all select 'daily_stock.sku', count(distinct u.k), sum(u.units) from u
  where exists (select 1 from public.noon_daily_stock s where upper(s.sku) in (u.k, u.raw))
union all select 'listing_status.sku', count(distinct u.k), sum(u.units) from u
  where exists (select 1 from public.noon_listing_status s where upper(s.sku) in (u.k, u.raw))
union all select 'any listing/offer/sales', count(distinct u.k), sum(u.units) from u
  where exists (select 1 from public.noon_offers f where upper(f.sku) in (u.k, u.raw))
     or exists (select 1 from public.noon_daily_sales s where upper(s.sku) in (u.k, u.raw))
     or exists (select 1 from public.noon_listing_status s where upper(s.sku) in (u.k, u.raw));
-- what the site SKUs and Noon-side SKUs look like (first letter only)
select 'products.sku' as col, left(upper(sku),1) c, count(*) from public.products group by 2 order by 3 desc limit 5;
select 'products.partner_sku' as col, left(upper(partner_sku),1) c, count(*) from public.products group by 2 order by 3 desc limit 5;
select 'listing.noon_sku' as col, left(upper(noon_sku),1) c, count(*) from public.noon_listing_status group by 2 order by 3 desc limit 5;
select 'listing.sku' as col, left(upper(sku),1) c, count(*) from public.noon_listing_status group by 2 order by 3 desc limit 5;
