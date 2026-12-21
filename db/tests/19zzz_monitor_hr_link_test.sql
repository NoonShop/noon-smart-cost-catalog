-- Tests for 0097: «رقيب» follows each person's HR hours, and shows the fingerprint next to the PC.
-- Runs after 19zz (سارة worked on Monday 2026-01-05; the company calendar is Saturday–Thursday 9–5).
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;

select set_config('t.sara', (select id::text from monitor.employees where profile_id = '00000000-0000-0000-0000-00000000ab06'), false);
do $$
declare sara bigint := current_setting('t.sara')::bigint; h uuid := (select id from public.hr_employees where profile_id = '00000000-0000-0000-0000-00000000ab06');
        pol jsonb; sh uuid;
begin
  -- no shift, no own hours in HR: the company calendar
  update public.hr_employees set shift_id = null, custom_start = null, custom_end = null, custom_work_days = null where id = h;
  assert app_private.monitor_hr_schedule(sara) is null, 'nothing from HR';
  pol := app_private.monitor_policy_for(sara);
  assert pol->>'work_start' = '09:00' and pol->'work_days' = '[0, 1, 2, 3, 4, 6]', 'company hours: ' || pol::text;
  -- an evening shift Sunday–Thursday 14:00–22:00
  insert into public.hr_shifts (name, start_time, end_time, work_days) values ('مسائي', '14:00', '22:00', '{0,1,2,3,4}') returning id into sh;
  update public.hr_employees set shift_id = sh where id = h;
  pol := app_private.monitor_policy_for(sara);
  assert pol->>'work_start' = '14:00' and pol->>'work_end' = '22:00' and pol->'work_days' = '[0, 1, 2, 3, 4]', 'her shift: ' || pol::text;
  -- her own start overrides the shift's
  update public.hr_employees set custom_start = '13:00' where id = h;
  assert app_private.monitor_policy_for(sara)->>'work_start' = '13:00', 'own hours win';
  -- others keep the company hours
  assert app_private.monitor_policy_for(null)->>'work_start' = '09:00', 'company level untouched';
  -- the fingerprint: her code on any device
  update public.hr_employees set code = 'S-06', device_user_id = null, device_sn = null where id = h;
  insert into public.hr_punches (device_sn, device_user_id, punched_at) values
    ('A1', 'S-06', '2026-01-05 12:55'), ('A1', 'S-06', '2026-01-05 13:05'), ('A1', 'S-06', '2026-01-05 21:10'), ('A1', 'S-07', '2026-01-05 08:00');
  assert app_private.monitor_punch(sara, '2026-01-05') = '{"in": "12:55", "out": "21:10"}', 'punch: ' || app_private.monitor_punch(sara, '2026-01-05')::text;
  assert app_private.monitor_punch(sara, '2026-01-06') is null, 'no punch that day';
  insert into public.hr_punches (device_sn, device_user_id, punched_at) values ('A1', 'S-06', '2026-01-07 09:00'), ('A1', 'S-06', '2026-01-07 09:10');
  assert app_private.monitor_punch(sara, '2026-01-07') = '{"in": "09:00", "out": null}', 'two punches 10 minutes apart: in only';
end $$;

select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare sara bigint := current_setting('t.sara')::bigint;
        r jsonb := (select x from jsonb_array_elements(public.monitor_attendance('2026-01-04', '2026-01-10')) x
                     where (x->>'employee_id')::bigint = sara and x->>'day' = '2026-01-05');
        d jsonb := public.monitor_day(sara, '2026-01-05');
begin
  assert r->'punch'->>'in' = '12:55' and r->>'shift_start' = '13:00', 'attendance: ' || coalesce(r::text, 'null');
  assert (r->>'late') is not null, 'late counted from her own start';
  assert d->'shift'->>'start' = '13:00' and (d->'shift'->>'hr')::boolean and d->'shift'->'punch'->>'out' = '21:10', 'her day: ' || (d->'shift')::text;
  -- Saturday is off on her shift
  r := (select x from jsonb_array_elements(public.monitor_attendance('2026-01-04', '2026-01-10')) x
         where (x->>'employee_id')::bigint = sara and x->>'day' = '2026-01-10');
  assert not (r->>'work_day')::boolean and not (r->>'absent')::boolean, 'Saturday off on her shift: ' || coalesce(r::text, 'null');
end $$;
reset role;

-- back as it was
update public.hr_employees set shift_id = null, custom_start = null where profile_id = '00000000-0000-0000-0000-00000000ab06';
delete from public.hr_punches where device_sn = 'A1';
delete from public.hr_shifts where name = 'مسائي';

select '19zzz monitor follows HR hours and punches: ok';
