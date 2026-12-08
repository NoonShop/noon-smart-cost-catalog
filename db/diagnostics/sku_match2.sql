-- Read-only, counts only: for order SKUs not tied to a product, follow daily_sales.partner_sku.
\pset footer off
create temp table u as
select regexp_replace(upper(btrim(o.sku)), '-[0-9]+$', '') as k, count(*) as units
  from public.noon_orders o
 where o.item_status not in ('cancelled', 'undeliverable') and o.order_placed_at > now() - interval '90 days'
   and not exists (select 1 from public.products p where upper(p.sku) = upper(o.sku))
   and not exists (select 1 from app_private.order_sku_map m where m.noon_k = regexp_replace(upper(o.sku), '-[0-9]+$', ''))
 group by 1;
create temp table up as
select distinct u.k, u.units, btrim(s.partner_sku) as psku from u join public.noon_daily_sales s on upper(s.sku) = u.k
 where s.partner_sku is not null and btrim(s.partner_sku) <> '';
select count(distinct k) skus_with_psku, count(distinct psku) distinct_psku,
       count(*) filter (where psku ~ '^[0-9]+$') numeric_psku from up;
select 'psku = products.barcode' src, count(distinct up.k) skus, sum(distinct_units) units from
  (select up.k, max(up.units) distinct_units from up where exists
     (select 1 from public.products p where btrim(p.barcode) = up.psku) group by 1) up
union all select 'psku = products.barcode (no leading 0)', count(*), sum(un) from
  (select up.k, max(up.units) un from up where exists (select 1 from public.products p
     where ltrim(btrim(p.barcode), '0') = ltrim(up.psku, '0') and up.psku ~ '^[0-9]+$') group by 1) x
union all select 'psku = products.partner_sku (ci)', count(*), sum(un) from
  (select up.k, max(up.units) un from up where exists (select 1 from public.products p
     where upper(btrim(p.partner_sku)) = upper(up.psku)) group by 1) x
union all select 'psku = listing.partner_sku', count(*), sum(un) from
  (select up.k, max(up.units) un from up where exists (select 1 from public.noon_listing_status l
     where upper(btrim(l.partner_sku)) = upper(up.psku)) group by 1) x
union all select 'psku = listing.partner_sku → product', count(*), sum(un) from
  (select up.k, max(up.units) un from up where exists (select 1 from public.noon_listing_status l
     join public.products p on upper(p.sku) = upper(l.sku) where upper(btrim(l.partner_sku)) = upper(up.psku)) group by 1) x
union all select 'psku = another sales.partner_sku of a site SKU', count(*), sum(un) from
  (select up.k, max(up.units) un from up where exists (select 1 from public.noon_daily_sales s
     join public.products p on upper(p.sku) = upper(s.sku) where btrim(s.partner_sku) = up.psku) group by 1) x
union all select 'psku = odoo transfer barcode', count(*), sum(un) from
  (select up.k, max(up.units) un from up where exists (select 1 from public.odoo_noon_transfers t
     where btrim(t.barcode) = up.psku) group by 1) x
union all select 'psku = odoo showroom barcode', count(*), sum(un) from
  (select up.k, max(up.units) un from up where exists (select 1 from public.odoo_showroom_stock t
     where btrim(t.barcode) = up.psku) group by 1) x;
-- how many SKUs per partner_sku among the matched ones (one product, several Noon listings?)
select n_site, count(*) from (select up.psku, count(distinct p.id) n_site from up
   join public.noon_daily_sales s on btrim(s.partner_sku) = up.psku
   join public.products p on upper(p.sku) = upper(s.sku) group by 1) x group by 1 order by 1;
select left(psku, 1) c, length(psku) len, count(distinct k) from up group by 1, 2 order by 3 desc limit 8;
