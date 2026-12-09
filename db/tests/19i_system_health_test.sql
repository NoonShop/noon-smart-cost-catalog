-- Tests for 0053: system health read.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
insert into public.noon_sync_runs (status, finished_at, counts) values ('completed', now(), '{"catalog": {"new": 2}}'),
       ('completed', now(), '{"sales": {"rows": 10}, "only": ["sales"]}');
insert into public.app_settings (key, value) values ('notify_last_run', '{"at": "2026-12-09T10:00:00Z", "sent": 0, "smtp": false}')
on conflict (key) do update set value = excluded.value;
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare j jsonb := public.system_health();
begin
  assert j->'noon_full'->'catalog'->>'new' = '2', 'full sync is not the catch-up: ' || (j->'noon_full')::text;
  assert (j->'noon_sales'->>'catch_up')::boolean and j->'noon_sales'->'sales'->>'rows' = '10', 'sales run';
  assert j->'notify'->>'smtp' = 'false', 'mailer last run';
end $$;
select set_config('request.jwt.claim.role', '', false);
\echo 'system health tests passed'
