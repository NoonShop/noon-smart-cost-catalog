\pset pager off
select 'order sku match after map' as what, count(distinct upper(o.sku)) as order_skus,
  count(distinct upper(o.sku)) filter (where exists (select 1 from public.products p where upper(p.sku) = upper(o.sku))
     or exists (select 1 from app_private.order_sku_map m where m.noon_k = regexp_replace(upper(o.sku), '-[0-9]+$', ''))) as matched,
  count(*) filter (where not exists (select 1 from public.products p where upper(p.sku) = upper(o.sku))
     and not exists (select 1 from app_private.order_sku_map m where m.noon_k = regexp_replace(upper(o.sku), '-[0-9]+$', ''))) as unmatched_units
from public.noon_orders o where o.order_placed_at > now() - interval '90 days' and o.item_status not in ('cancelled','undeliverable');
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', (select id::text from public.profiles where role = 'admin' and active limit 1), false) \gset
set role authenticated;
\timing on
select 'restock' as what, status, count(*), sum(need_min) need_min, sum(need_max) need_max, sum(transfer_qty) transfer,
       sum(buy_qty) buy, round(sum(need_value)) need_value, round(sum(buy_value)) buy_value, count(*) filter (where po_packs > 0) with_po
  from public.restock_list() group by 2;
select 'restock all' as what, status, rate_basis, count(*) from public.restock_list(true) group by 2, 3 order by 2, 3;
select 'ads' as what, grp, count(*), sum(stock) units, round(sum(stock_value)) val from public.ad_candidates() group by 2;
select 'shortage' as what, count(*) from public.noon_shortage();
reset role;
