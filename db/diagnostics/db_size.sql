-- Read-only: database size and the biggest tables (sizes only)
\pset footer off
begin read only;
select pg_size_pretty(pg_database_size(current_database())) db_size;
select c.relname, pg_size_pretty(pg_total_relation_size(c.oid)) total
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
 where n.nspname = 'public' and c.relkind = 'r' order by pg_total_relation_size(c.oid) desc limit 8;
select count(*) filter (where active) active_users, count(*) users from public.profiles;
rollback;
