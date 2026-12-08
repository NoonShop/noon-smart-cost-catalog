-- Read-only: manager_overview on live data (numbers only) and how long it takes
\pset footer off
\pset tuples_only on
\timing on
set role postgres;
select null from (select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', (select id::text from public.profiles where role = 'admin' and active limit 1), false)) x;
select jsonb_pretty(o - 'movers') from public.manager_overview() o;
