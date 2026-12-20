-- What is slow right now (times only, no values): DB activity + the main pages' reads as a signed-in admin
\set ON_ERROR_STOP 0
\timing on
set statement_timeout = '60s';
select state, wait_event_type, count(*), max(now() - query_start)::text longest
  from pg_stat_activity where datname = current_database() and pid <> pg_backend_pid() group by 1, 2 order by 3 desc;
select left(regexp_replace(query, '\s+', ' ', 'g'), 90) q, (now() - query_start)::text running
  from pg_stat_activity where state = 'active' and pid <> pg_backend_pid() and now() - query_start > interval '2 seconds' order by 2 desc limit 8;
select 'db size', pg_size_pretty(pg_database_size(current_database()));
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', (select id::text from public.profiles where role = 'admin' and active limit 1), false),
       set_config('request.jwt.claims', json_build_object('role', 'authenticated',
         'sub', (select id::text from public.profiles where role = 'admin' and active limit 1))::text, false);
set role authenticated;
\echo == nav_counts
select length(public.nav_counts()::text);
\echo == search_products 50
select count(*) from public.search_products('{}'::jsonb, 50, 0, 'sku');
\echo == search_products 200
select count(*) from public.search_products('{}'::jsonb, 200, 0, 'sku');
\echo == status_counts
select length(public.status_counts()::text);
\echo == dashboard_stats
select length(public.dashboard_stats()::text);
\echo == manager_overview
select length(public.manager_overview()::text);
\echo == noon_problems
select count(*) from public.noon_problems();
\echo == noon_inventory
select length(public.noon_inventory()::text);
\echo == products_check_all
select length(public.products_check_all()::text);
\echo == done
