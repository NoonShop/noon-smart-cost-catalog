-- Tests for 0113: monitoring counts absence from the first activity; the live alerts do not change (19zzzzzz).
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;

do $$
declare n1 bigint; n2 bigint; dev uuid := gen_random_uuid(); r record;
begin
  insert into monitor.employees (full_name) values ('جديد بجهاز') returning id into n1;
  insert into monitor.employees (full_name) values ('جديد من غير نشاط') returning id into n2;
  insert into monitor.devices (id, employee_id, hostname, public_key) values (dev, n1, 'PC-NEW', decode(repeat('ab', 32), 'hex'));
  -- first activity: Tuesday 3 February 2026, 09:00–09:59
  insert into monitor.activity_minutes (device_id, minute, employee_id, mouse, keys, active_seconds)
  select dev, m, n1, 20, 30, 60 from generate_series('2026-02-03 09:00+02'::timestamptz, '2026-02-03 09:59+02', interval '1 minute') m;

  assert app_private.monitor_since(n1) = '2026-02-03', 'since: ' || coalesce(app_private.monitor_since(n1)::text, 'null');
  assert app_private.monitor_since(n2) is null, 'no activity: null';

  -- the week Sunday 1 – Saturday 7 February (Friday off)
  select * into r from app_private.monitor_report_rows('2026-02-01', '2026-02-07', null, null, n1) where day = '2026-02-02';
  assert r.off = 'قبل المراقبة' and not r.work_day and not r.absent, 'Monday, before the first activity';
  select * into r from app_private.monitor_report_rows('2026-02-01', '2026-02-07', null, null, n1) where day = '2026-02-03';
  assert r.work_day and not r.absent and r.first is not null, 'Tuesday: present';
  select * into r from app_private.monitor_report_rows('2026-02-01', '2026-02-07', null, null, n1) where day = '2026-02-04';
  assert r.work_day and r.absent and r.off is null, 'Wednesday, after the first activity, nothing: absent';
  assert (select count(*) filter (where absent) from app_private.monitor_report_rows('2026-02-01', '2026-02-07', null, null, n1)) = 3,
    'absent Wed, Thu, Sat only';
  assert (select count(*) filter (where absent) from app_private.monitor_report_rows('2026-02-01', '2026-02-07', null, null, n2)) = 0,
    'never active: never absent';
  assert (select bool_and(off = 'قبل المراقبة' or off like 'إجازة%') from app_private.monitor_report_rows('2026-02-01', '2026-02-07', null, null, n2)),
    'never active: every day «قبل المراقبة»';
  -- a holiday or a leave keeps its own name
  assert app_private.monitor_before(n1, '2026-02-02') = 'قبل المراقبة' and app_private.monitor_before(n1, '2026-02-03') is null, 'monitor_before';
  -- the live alerts and the agent's off days are untouched
  assert app_private.monitor_off(n2, '2026-02-02') is null, 'monitor_off itself unchanged';
  assert not app_private.monitor_off_days(n2) @> to_jsonb(to_char((now() at time zone 'Africa/Cairo')::date, 'YYYY-MM-DD')),
    'today is not an off day for the program of someone new';
end $$;

-- the attendance page, as the admin
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare a jsonb := public.monitor_attendance('2026-02-01', '2026-02-07'); x jsonb;
begin
  x := (select v from jsonb_array_elements(a) v where v->>'name' = 'جديد بجهاز' and v->>'day' = '2026-02-02');
  assert x->>'off' = 'قبل المراقبة' and not (x->>'work_day')::boolean and not (x->>'absent')::boolean, 'attendance Monday: ' || coalesce(x::text, 'null');
  x := (select v from jsonb_array_elements(a) v where v->>'name' = 'جديد بجهاز' and v->>'day' = '2026-02-04');
  assert (x->>'absent')::boolean, 'attendance Wednesday absent: ' || coalesce(x::text, 'null');
  assert not exists (select 1 from jsonb_array_elements(a) v where v->>'name' = 'جديد من غير نشاط' and (v->>'absent')::boolean), 'never active: not absent';
end $$;
reset role;
select set_config('request.jwt.claim.role', '', false);
delete from monitor.employees where full_name in ('جديد بجهاز', 'جديد من غير نشاط');
\echo 'monitor since first activity tests passed'
