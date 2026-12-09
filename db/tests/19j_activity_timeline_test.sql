-- Tests for 0054: the dashboard's 24-hour timeline.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
insert into public.noon_sync_runs (status, started_at, finished_at, counts) values
  ('completed', now() - interval '3 hours', now() - interval '170 minutes', '{"sales": {"rows": 1200}, "only": ["sales"]}'),
  ('failed', now() - interval '2 hours', now() - interval '110 minutes', '{}');
insert into public.noon_sync_runs (trigger, status, started_at, finished_at) values
  ('product', 'completed', date_trunc('hour', now()) + interval '1 minute', date_trunc('hour', now()) + interval '2 minutes'),
  ('product', 'completed', date_trunc('hour', now()) + interval '3 minutes', date_trunc('hour', now()) + interval '4 minutes');
insert into public.noon_sync_runs (status, started_at, finished_at, counts) values
  ('completed', now() - interval '40 hours', now() - interval '39 hours', '{}');
update public.noon_sync_runs set error = 'boom' where status = 'failed' and error is null;
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare j jsonb := public.activity_timeline(24);
        ev jsonb := j->'events';
begin
  assert (select count(*) from jsonb_array_elements(ev) e where e->>'title' = 'قراية مبيعات نون' and e->>'detail' like '1,200 سطر%') = 1,
         'catch-up run: ' || ev::text;
  assert (select count(*) from jsonb_array_elements(ev) e where e->>'status' = 'failed' and e->>'detail' = 'boom') >= 1, 'failed run';
  assert (select count(*) from jsonb_array_elements(ev) e where e->>'title' = 'تحديث 2 منتجات من نون') = 1, 'product refreshes grouped per hour';
  assert not exists (select 1 from jsonb_array_elements(ev) e where (e->>'at')::timestamptz < (j->>'from')::timestamptz - interval '1 hour'),
         'nothing older than the window';
  assert jsonb_typeof(j->'team') = 'array', 'team per hour';
end $$;
select set_config('request.jwt.claim.role', '', false);
reset role;
\echo 'activity timeline tests passed'
