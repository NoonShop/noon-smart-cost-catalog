-- The restock list on the 0125 rule: how the speeds were found, statuses, totals, a few rows to eyeball
select set_config('request.jwt.claim.sub', (select id::text from public.profiles where role = 'admin' and active order by created_at limit 1), false),
       set_config('request.jwt.claim.role', 'authenticated', false);
\timing on
create temp table r as select * from app_private.restock_list_live(true);
\timing off
select rate_step, rate_mult, count(*), round(avg(daily_rate), 2) avg_rate from r group by 1, 2 order by 1;
select status, count(*), sum(transfer_qty) transfer, sum(buy_qty) buy, round(sum(buy_value)) buy_value from r group by 1 order by 1;
select count(*) listed, sum(transfer_qty) transfer, sum(buy_qty) buy, round(sum(buy_value)) buy_value
  from r where (status in ('out', 'soon') and (noon_short > 0 or showroom_short > 0)) or (status = 'no_data' and stock <= 0);
select sku, quantity q, status, stock, daily_rate, rate_step st, rate_from, rate_to, need_qty, noon_short, showroom_qty sq, showroom_need sn,
       showroom_spare sp, showroom_short ss, po_qty, po_used, transfer_qty tr, buy_qty buy, buy_codes
  from r where status in ('out', 'soon') order by buy_value desc nulls last limit 15;
select count(*) barcodes, round(sum(qty)) pieces, max(qty) top from public.odoo_showroom_sales;
select k, at from app_private.page_cache where k like 'restock%';
