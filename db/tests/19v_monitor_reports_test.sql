-- Tests for 0078: «رقيب» reports — the period report, scope, and the weekly e-mail section.
-- Runs after 19t / 19u: سارة يوسف worked on Monday 2026-01-05 (PC-76 09:30–09:49, PC-77 10:00–10:49).
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;

select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare j jsonb; s jsonb; e bigint;
begin
  -- the week Sunday 4 – Saturday 10 January 2026 (Friday off)
  j := public.monitor_report('2026-01-04', '2026-01-10');
  select x into s from jsonb_array_elements(j->'employees') x where x->>'name' = 'سارة يوسف';
  e := (s->>'id')::bigint;
  -- Sunday the 4th is before her first activity (Monday the 5th): «قبل المراقبة», not a work day or an absence (0113)
  assert (s->>'work_days')::int = 5, 'five work days: ' || s::text;
  assert (s->>'present')::int = 1 and (s->>'absent')::int = 4, 'present / absent: ' || s::text;
  assert (s->>'late_days')::int = 1 and (s->>'late_minutes')::int = 30, 'late 30 minutes';
  assert (s->>'work')::int = 62, 'work = 12 on PC-76 + 50 on PC-77: ' || (s->>'work');
  assert (s->>'activity')::int = 94, 'activity 3500 s / 3720 s: ' || (s->>'activity');
  assert (s->>'avg_day')::int = 62, 'average day';
  assert s->>'avg_start' = '09:30' and s->>'avg_end' = '10:49', 'start / end: ' || s::text;
  assert s->'apps'->0->>'app' = 'chrome.exe' and (s->'apps'->0->>'minutes')::int = 52, 'top app (50 on PC-77 + 2 reading minutes on PC-76): ' || (s->'apps')::text;
  assert (s->'alerts'->>'high')::int >= 1, 'alerts of the period: ' || (s->'alerts')::text;
  assert jsonb_array_length(j->'days') = 7, 'seven days for the chart';
  assert (select (x->>'work')::int from jsonb_array_elements(j->'days') x where x->>'day' = '2026-01-05') >= 62, 'monday total';
  assert exists (select 1 from jsonb_array_elements(j->'groups') x where x->>'group' = 'خدمة العملاء'), 'groups';
  assert j->'detail' = 'null'::jsonb, 'no detail without an employee';

  -- one employee: every day
  j := public.monitor_report('2026-01-04', '2026-01-10', null, e);
  assert jsonb_array_length(j->'employees') = 1, 'one employee';
  assert jsonb_array_length(j->'detail') = 7, 'seven days';
  assert (select (x->>'late')::int from jsonb_array_elements(j->'detail') x where x->>'day' = '2026-01-05') = 30, 'late on monday';
  assert (select (x->>'absent')::boolean from jsonb_array_elements(j->'detail') x where x->>'day' = '2026-01-06'), 'absent on tuesday';
  assert not (select (x->>'work_day')::boolean from jsonb_array_elements(j->'detail') x where x->>'day' = '2026-01-09'), 'friday off';
  assert (select (x->>'alerts')::int from jsonb_array_elements(j->'detail') x where x->>'day' = '2026-01-05') > 0, 'alerts that day';

  -- a group
  j := public.monitor_report('2026-01-04', '2026-01-10', (select (x->>'group_id')::bigint from jsonb_array_elements(j->'employees') x limit 1));
  assert not exists (select 1 from jsonb_array_elements(j->'employees') x where x->>'name' = 'منى حسن'), 'group filter';

  begin perform public.monitor_report('2026-01-01', '2026-06-01'); assert false, 'too long';
  exception when invalid_parameter_value then null; end;
  begin perform public.monitor_report('2026-01-10', '2026-01-01'); assert false, 'backwards';
  exception when invalid_parameter_value then null; end;
end $$;

-- the supervisor: their group, no alert counts without monitor_alerts
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e7', false);
do $$
declare j jsonb := public.monitor_report('2026-01-04', '2026-01-10');
begin
  assert exists (select 1 from jsonb_array_elements(j->'employees') x where x->>'name' = 'سارة يوسف'), 'their employee';
  assert not exists (select 1 from jsonb_array_elements(j->'employees') x where x->>'name' = 'منى حسن'), 'not another group';
  assert (select x->'alerts' from jsonb_array_elements(j->'employees') x where x->>'name' = 'سارة يوسف') = 'null'::jsonb, 'no alerts permission';
end $$;
reset role;
select set_config('t.mona', (select id from monitor.employees where full_name = 'منى حسن')::text, false) is not null;
set role authenticated;
do $$ begin
  begin perform public.monitor_report('2026-01-04', '2026-01-10', null, current_setting('t.mona')::bigint); assert false, 'another group''s employee';
  exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  begin perform public.monitor_report('2026-01-04', '2026-01-10'); assert false, 'viewer';
  exception when insufficient_privilege then null; end;
end $$;

-- the Saturday e-mail: yesterday's work shows for the people who follow her
reset role;
select set_config('request.jwt.claim.role', '', false), set_config('request.jwt.claim.sub', '', false);
do $$
declare d timestamptz := app_private.monitor_day_start((now() at time zone 'Africa/Cairo')::date - 1) + interval '10 hours'; i int;
        e bigint := (select id from monitor.employees where code = 'E-76');
begin
  for i in 0..29 loop
    insert into monitor.activity_minutes (device_id, minute, employee_id, mouse, keys, active_seconds, app)
    values ('00000000-0000-0000-0000-00000000d077', d + make_interval(mins => i), e, 10, 20, 45, 'EXCEL.EXE');
  end loop;
end $$;
do $$
declare j jsonb := public.notify_weekly(); line text;
begin
  select l #>> '{}' into line
    from jsonb_array_elements(j) x, jsonb_array_elements(x->'sections') s, jsonb_array_elements(s->'lines') l
   where x->>'user' = '00000000-0000-0000-0000-0000000000a1' and s->>'title' like 'متابعة الأجهزة%' and l #>> '{}' like 'سارة يوسف%';
  assert line like 'سارة يوسف: شغل 0 س 30 د، نشاط 75%%' , 'admin line: ' || coalesce(line, 'none');
  assert exists (select 1 from jsonb_array_elements(j) x, jsonb_array_elements(x->'sections') s
                  where x->>'user' = '00000000-0000-0000-0000-0000000000e7' and s->>'title' like 'متابعة الأجهزة%'), 'supervisor gets their section';
  assert not exists (select 1 from jsonb_array_elements(j) x, jsonb_array_elements(x->'sections') s, jsonb_array_elements(s->'lines') l
                      where x->>'user' = '00000000-0000-0000-0000-0000000000e7' and l #>> '{}' like 'منى حسن%'), 'scope in the e-mail';
  assert not exists (select 1 from jsonb_array_elements(j) x where x->>'user' = '00000000-0000-0000-0000-0000000000e8'), 'plain editor: nothing';
end $$;
-- muted / off
insert into public.notify_mutes (user_id, code) values ('00000000-0000-0000-0000-0000000000e7', 'monitor_weekly');
do $$ begin
  assert not exists (select 1 from jsonb_array_elements(public.notify_weekly()) x where x->>'user' = '00000000-0000-0000-0000-0000000000e7'),
    'muted';
end $$;
delete from public.notify_mutes where code = 'monitor_weekly';

select set_config('request.jwt.claim.role', '', false), set_config('request.jwt.claim.sub', '', false);
\echo 'monitor reports tests passed'
