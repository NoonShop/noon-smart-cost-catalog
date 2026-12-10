-- Read-only: what the two biggest tables hold (counts, date ranges, data vs index size)
\pset footer off
begin read only;
select c.relname, pg_size_pretty(pg_relation_size(c.oid)) data, pg_size_pretty(pg_indexes_size(c.oid)) indexes,
       pg_size_pretty(coalesce(pg_total_relation_size(c.reltoastrelid), 0)) toast, c.reltuples::bigint approx_rows
  from pg_class c where c.relname in ('noon_item_fees', 'noon_orders', 'noon_daily_sales', 'noon_daily_stock');
select i.relname idx, pg_size_pretty(pg_relation_size(i.oid)) size from pg_index x join pg_class i on i.oid = x.indexrelid
  join pg_class t on t.oid = x.indrelid where t.relname in ('noon_item_fees', 'noon_orders') order by pg_relation_size(i.oid) desc;
select 'fees' t, count(*) n, min(transaction_date) first_day, max(transaction_date) last_day,
       count(*) filter (where transaction_date < current_date - 365) older_1y,
       count(*) filter (where transaction_date < current_date - 180) older_6m,
       count(distinct transaction_type) types from public.noon_item_fees
union all
select 'orders', count(*), min(order_placed_at)::date, max(order_placed_at)::date,
       count(*) filter (where order_placed_at < now() - interval '365 days'),
       count(*) filter (where order_placed_at < now() - interval '180 days'), count(distinct item_status) from public.noon_orders;
select transaction_type, count(*) from public.noon_item_fees group by 1 order by 2 desc limit 8;
select pg_size_pretty(sum(pg_total_relation_size(c.oid))) all_public from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relkind = 'r';
rollback;
