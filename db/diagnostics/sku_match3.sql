-- Read-only, counts only: are the order SKUs that are not in the catalog still active?
\pset footer off
create temp table u as
select regexp_replace(upper(btrim(o.sku)), '-[0-9]+$', '') as k, count(*) as units,
       count(*) filter (where o.order_placed_at > now() - interval '30 days') as u30,
       max(o.order_placed_at) as last_at, bool_or(o.is_fbn) as fbn
  from public.noon_orders o
 where o.item_status not in ('cancelled', 'undeliverable') and o.order_placed_at > now() - interval '90 days'
   and not exists (select 1 from public.products p where upper(p.sku) = upper(o.sku))
   and not exists (select 1 from app_private.order_sku_map m where m.noon_k = regexp_replace(upper(o.sku), '-[0-9]+$', ''))
 group by 1;
select count(*) skus, sum(units) u90, sum(u30) u30, count(*) filter (where u30 > 0) selling_30,
       count(*) filter (where fbn) fbn_skus, sum(units) filter (where fbn) fbn_units,
       count(*) filter (where units >= 30) big_skus, sum(units) filter (where units >= 30) big_units from u;
select case when last_at > now() - interval '7 days' then 'a <7d' when last_at > now() - interval '30 days' then 'b <30d'
            else 'c older' end bucket, count(*), sum(units) from u group by 1 order by 1;
select 'stock now > 0' w, count(*) from u where exists (select 1 from public.noon_daily_stock s
   where upper(s.sku) = u.k and s.day = (select max(day) from public.noon_daily_stock) and s.qty > 0);
select 'in last noon_offers sync' w, (select count(*) from public.noon_offers) offers, (select max(updated_at) from public.noon_offers) offers_at,
       (select count(*) from public.noon_listing_status) listings;
-- the orders table vs offers: how many distinct order SKUs (90d) are in offers at all
select count(distinct regexp_replace(upper(sku), '-[0-9]+$', '')) order_skus,
       count(distinct regexp_replace(upper(sku), '-[0-9]+$', '')) filter (where exists (select 1 from public.noon_offers f
          where upper(f.sku) = regexp_replace(upper(o.sku), '-[0-9]+$', ''))) in_offers
  from public.noon_orders o where order_placed_at > now() - interval '90 days';
