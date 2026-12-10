-- Read-only: how often each index on the two biggest tables has been used since stats were reset
\pset footer off
begin read only;
select s.relname tbl, s.indexrelname idx, s.idx_scan times_used, pg_size_pretty(pg_relation_size(s.indexrelid)) size,
       (select stats_reset::date from pg_stat_database where datname = current_database()) counting_since
  from pg_stat_user_indexes s where s.relname in ('noon_item_fees', 'noon_orders') order by s.relname, s.idx_scan;
rollback;
