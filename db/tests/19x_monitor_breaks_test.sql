-- Tests for 0080: «رقيب» breaks and «كنت فين؟» — events → periods, minute states, day, report, review, live, alerts.
-- Runs after 19t (PC-76 of سارة يوسف). Uses a day three days ago (events older than 30 days are refused by ingest).
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
select set_config('t.emp', (select id::text from monitor.employees where code = 'E-76'), false) is not null;

select set_config('t.dev', (select id::text from monitor.devices where hostname = 'PC-76'), false),
       set_config('t.emp', (select employee_id::text from monitor.devices where hostname = 'PC-76'), false),
       set_config('t.day', ((now() at time zone 'Africa/Cairo')::date - 3)::text, false);

-- the minutes of that day (Cairo):
--   10:00–10:09 work · 10:10–10:39 idle (PC on, nobody) · 10:40–10:44 work
--   11:00–11:29 nothing (PC asleep) · 11:30–11:34 work
--   12:00–12:19 a lunch break (some browsing) · 12:20–12:24 work
do $$
declare d uuid := current_setting('t.dev')::uuid; e bigint := current_setting('t.emp')::bigint;
        t0 timestamptz := (current_setting('t.day')::date::timestamp at time zone 'Africa/Cairo'); i int;
begin
  for i in 0..9 loop insert into monitor.activity_minutes (device_id, minute, employee_id, mouse, keys, active_seconds, app)
    values (d, t0 + interval '10 hours' + i * interval '1 minute', e, 40, 20, 50, 'EXCEL.EXE'); end loop;
  for i in 10..39 loop insert into monitor.activity_minutes (device_id, minute, employee_id, active_seconds, app)
    values (d, t0 + interval '10 hours' + i * interval '1 minute', e, 0, 'EXCEL.EXE'); end loop;
  for i in 40..44 loop insert into monitor.activity_minutes (device_id, minute, employee_id, mouse, keys, active_seconds, app)
    values (d, t0 + interval '10 hours' + i * interval '1 minute', e, 40, 20, 50, 'EXCEL.EXE'); end loop;
  for i in 30..34 loop insert into monitor.activity_minutes (device_id, minute, employee_id, mouse, keys, active_seconds, app)
    values (d, t0 + interval '11 hours' + i * interval '1 minute', e, 40, 20, 50, 'EXCEL.EXE'); end loop;
  for i in 0..24 loop insert into monitor.activity_minutes (device_id, minute, employee_id, mouse, keys, active_seconds, app)
    values (d, t0 + interval '12 hours' + i * interval '1 minute', e, 30, 0, 40, case when i < 20 then 'chrome.exe' else 'EXCEL.EXE' end); end loop;
end $$;

-- the agent's events, through the real door
select set_config('request.jwt.claim.role', 'service_role', false), set_config('request.jwt.claim.sub', '', false);
do $$
declare d uuid := current_setting('t.dev')::uuid; t0 timestamptz := (current_setting('t.day')::date::timestamp at time zone 'Africa/Cairo');
        iso text := 'YYYY-MM-DD"T"HH24:MI:SS"Z"'; r jsonb;
begin
  r := public.agent_ingest(d, gen_random_uuid(), now(), gen_random_uuid(), jsonb_build_object('minutes', '[]'::jsonb, 'events', jsonb_build_array(
    jsonb_build_object('t', to_char((t0 + interval '10 hours 40 minutes 30 seconds') at time zone 'UTC', iso), 'kind', 'away_explained',
      'data', jsonb_build_object('reason', 'meeting', 'from', to_char((t0 + interval '10 hours 10 minutes') at time zone 'UTC', iso),
                                 'to', to_char((t0 + interval '10 hours 40 minutes') at time zone 'UTC', iso))),
    jsonb_build_object('t', to_char((t0 + interval '11 hours 30 minutes 10 seconds') at time zone 'UTC', iso), 'kind', 'away_explained',
      'data', jsonb_build_object('reason', 'personal', 'from', to_char((t0 + interval '11 hours') at time zone 'UTC', iso),
                                 'to', to_char((t0 + interval '11 hours 30 minutes') at time zone 'UTC', iso))),
    jsonb_build_object('t', to_char((t0 + interval '12 hours') at time zone 'UTC', iso), 'kind', 'break_start', 'data', '{"reason": "lunch"}'::jsonb),
    jsonb_build_object('t', to_char((t0 + interval '12 hours 20 minutes 5 seconds') at time zone 'UTC', iso), 'kind', 'break_end',
      'data', jsonb_build_object('reason', 'lunch', 'from', to_char((t0 + interval '12 hours') at time zone 'UTC', iso),
                                 'to', to_char((t0 + interval '12 hours 20 minutes') at time zone 'UTC', iso), 'auto', false)),
    -- refused quietly: an answer about the future, and garbage
    jsonb_build_object('t', to_char((t0 + interval '13 hours') at time zone 'UTC', iso), 'kind', 'away_explained',
      'data', jsonb_build_object('reason', 'meeting', 'from', to_char((t0 + interval '13 hours') at time zone 'UTC', iso),
                                 'to', to_char((t0 + interval '15 hours') at time zone 'UTC', iso))),
    jsonb_build_object('t', to_char((t0 + interval '13 hours') at time zone 'UTC', iso), 'kind', 'away_explained',
      'data', '{"reason": "x", "from": "yesterday", "to": 5}'::jsonb))));
  assert (r->>'events')::int = 6, 'all six events stored: ' || r::text;
end $$;
reset role;

do $$
declare e bigint := current_setting('t.emp')::bigint; t0 timestamptz := (current_setting('t.day')::date::timestamp at time zone 'Africa/Cairo'); s jsonb;
begin
  assert (select count(*) from monitor.away_periods where employee_id = e) = 3, 'three periods: ' ||
    (select string_agg(kind || '/' || reason || '/' || source, ', ') from monitor.away_periods where employee_id = e);
  assert (select kind from monitor.away_periods where employee_id = e and reason = 'meeting') = 'away', 'a meeting is work away from the PC';
  assert (select kind from monitor.away_periods where employee_id = e and reason = 'personal') = 'break', 'personal is a break';
  assert (select ended_at - started_at from monitor.away_periods where employee_id = e and reason = 'lunch') = interval '20 minutes', 'lunch closed';

  s := app_private.monitor_summary(e, t0, t0 + interval '1 day');
  -- the first 2 quiet minutes are still «active» (idle_after_seconds = 180), the other 28 are «away»
  assert (s->>'away')::int = 28, 'meeting: idle minutes are «away»: ' || s::text;
  assert (s->>'break')::int = 50, 'break: 30 asleep (added) + 20 of lunch: ' || s::text;
  assert (s->>'idle')::int = 0, 'nothing left idle: ' || s::text;
  assert (s->>'work')::int = 27, 'work 12 + 5 + 5 + 5: ' || s::text;
  assert (s->>'online')::int = 75, 'only real minutes are «online»: ' || s::text;
  assert (s->>'first')::timestamptz = t0 + interval '10 hours', 'first is a real minute';
  assert (select count(*) from app_private.monitor_minutes(e, t0, t0 + interval '1 day') where device_id is null and state = 'break') = 30,
    'the asleep half hour is there, without a device';
end $$;

-- the dashboard: day, report, review
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare e bigint := current_setting('t.emp')::bigint; dd date := current_setting('t.day')::date; j jsonb; x jsonb; v_id bigint;
begin
  j := public.monitor_day(e, dd);
  assert jsonb_array_length(j->'periods') = 3, 'periods on the day: ' || (j->'periods')::text;
  assert (j->'periods'->0->>'label') = 'اجتماع' and (j->'periods'->0->>'minutes')::int = 30, 'meeting first';
  assert exists (select 1 from jsonb_array_elements(j->'minutes') m where m->>1 = 'away'), 'away minutes on the timeline';

  j := public.monitor_report(dd, dd, null, e);
  x := j->'employees'->0;
  assert (x->>'break')::int = 50 and (x->>'away')::int = 28 and (x->>'work')::int = 27, 'report totals: ' || x::text;
  assert (j->'detail'->0->>'break')::int = 50, 'report detail';
  assert (select (d->>'away')::int from jsonb_array_elements(j->'days') d) = 28, 'report days';

  -- «مش مقبول»: the meeting goes back to idle
  select (p->>'id')::bigint into v_id from jsonb_array_elements(public.monitor_day(e, dd)->'periods') p where p->>'reason' = 'meeting';
  perform public.monitor_period_review(v_id, true);
  x := public.monitor_day(e, dd)->'summary';
  assert (x->>'away')::int = 0 and (x->>'idle')::int = 28, 'rejected → idle: ' || x::text;
  perform public.monitor_period_review(v_id, false);
  assert (public.monitor_day(e, dd)->'summary'->>'away')::int = 28, 'accepted again';

  -- the new settings are checked
  begin perform public.monitor_policy_set('employee', current_setting('t.emp')::bigint, '{"break_max_minutes": 500}'); assert false, 'break too long';
  exception when invalid_parameter_value then null; end;
  begin perform public.monitor_policy_set('employee', current_setting('t.emp')::bigint, '{"ask_away": "yes"}'); assert false, 'ask_away must be boolean';
  exception when invalid_parameter_value then null; end;
  perform public.monitor_policy_set('employee', current_setting('t.emp')::bigint, '{"ask_away_minutes": 15}');
  perform public.monitor_policy_set('employee', current_setting('t.emp')::bigint, '{}');
end $$;
reset role;
do $$ begin
  assert exists (select 1 from monitor.audit_log where action = 'period_reviewed'), 'review audited';
end $$;

-- a break going on now: «الآن» shows it; the PC going quiet is not an offline alert
select set_config('request.jwt.claim.role', 'service_role', false), set_config('request.jwt.claim.sub', '', false);
do $$
declare d uuid := current_setting('t.dev')::uuid;
begin
  perform public.agent_ingest(d, gen_random_uuid(), now(), gen_random_uuid(), jsonb_build_object('events', jsonb_build_array(
    jsonb_build_object('t', to_char((now() - interval '25 minutes') at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), 'kind', 'break_start',
                       'data', '{"reason": "prayer"}'::jsonb))));
end $$;
reset role;
do $$
declare e bigint := current_setting('t.emp')::bigint; d uuid := current_setting('t.dev')::uuid;
begin
  assert app_private.monitor_open_break(e)->>'label' = 'صلاة', 'open break';
  assert app_private.monitor_alert_raise('offline_in_hours', e, d, 'test-break', current_date, now() - interval '20 minutes', null, 'x', '{}') is null,
    'no offline alert during a break';
  assert not exists (select 1 from monitor.alerts where dedupe = 'offline_in_hours:test-break'), 'nothing stored';
end $$;
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare x jsonb;
begin
  select v into x from jsonb_array_elements(public.monitor_live()) v where v->>'name' = 'سارة يوسف';
  assert x->>'state' = 'break' and x->'on_break'->>'reason' = 'prayer', 'live shows the break: ' || x::text;
end $$;
reset role;

-- the next break_start closes a forgotten one
select set_config('request.jwt.claim.role', 'service_role', false), set_config('request.jwt.claim.sub', '', false);
do $$
declare d uuid := current_setting('t.dev')::uuid; e bigint := current_setting('t.emp')::bigint;
begin
  perform public.agent_ingest(d, gen_random_uuid(), now(), gen_random_uuid(), jsonb_build_object('events', jsonb_build_array(
    jsonb_build_object('t', to_char((now() - interval '1 minute') at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), 'kind', 'break_start',
                       'data', '{"reason": "break"}'::jsonb))));
  reset role;
  assert (select count(*) from monitor.away_periods where employee_id = e and source = 'button' and ended_at is null) = 1, 'one open break';
  assert (select auto_ended from monitor.away_periods where employee_id = e and reason = 'prayer'), 'the old one auto-ended';
end $$;

select 'monitor breaks tests passed';
