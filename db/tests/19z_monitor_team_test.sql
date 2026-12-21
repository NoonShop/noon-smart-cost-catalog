-- Tests for 0082: «رقيب» on the team — employees are profiles, departments are sections, one work calendar.
-- Runs after 19s–19y (أحمد/منى/سارة, the supervisor e7 of «خدمة العملاء», PC-76 of سارة).
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;

-- ---------- names follow the team ----------
update public.profiles set full_name = 'سارة يوسف محمد' where id = '00000000-0000-0000-0000-00000000ab06';
do $$ begin
  assert (select full_name from monitor.employees where profile_id = '00000000-0000-0000-0000-00000000ab06') = 'سارة يوسف محمد',
    'a rename in the team renames the monitored employee';
end $$;
update public.profiles set full_name = 'سارة يوسف' where id = '00000000-0000-0000-0000-00000000ab06';

-- a new team member: a row named like their profile, not followed
insert into auth.users (id, email) values ('00000000-0000-0000-0000-00000000ab09', 'karim.new@test');
do $$ begin
  assert (select e.full_name = app_private.monitor_name_of(p.full_name, p.email) and not e.active
            from monitor.employees e join public.profiles p on p.id = e.profile_id
           where p.id = '00000000-0000-0000-0000-00000000ab09'), 'new member gets a row, not followed';
  assert app_private.monitor_name_of(null, 'karim.new@test') = 'karim.new', 'no name: the e-mail''s first part';
  assert app_private.monitor_name_of(' ', 'x@test') = 'موظف', 'too short: a placeholder';
end $$;

-- a PC given to them makes them followed
insert into monitor.devices (id, hostname, public_key)
values ('00000000-0000-0000-0000-00000000d0a9', 'PC-K', decode(md5('raqeeb-k') || md5('raqeeb-kb'), 'hex'));
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
select set_config('t.karim', (select id::text from monitor.employees where profile_id = '00000000-0000-0000-0000-00000000ab09'), false) is not null;
set role authenticated;
do $$ begin
  perform public.monitor_device_set('00000000-0000-0000-0000-00000000d0a9', current_setting('t.karim')::bigint);
end $$;
reset role;
do $$ begin
  assert (select active from monitor.employees where id = current_setting('t.karim')::bigint), 'followed once a PC is theirs';
end $$;

-- ---------- the supervisor: their section's members, never themselves ----------
insert into public.team_section_members (section_id, user_id, role)
select id, '00000000-0000-0000-0000-0000000000e7', 'employee' from public.team_sections where name = 'المخزن';
update monitor.employees set active = true where profile_id = '00000000-0000-0000-0000-0000000000e7';
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e7', false);
set role authenticated;
do $$
declare names text := (select string_agg(x->>'full_name', ',' order by x->>'full_name') from jsonb_array_elements(public.monitor_employees()) x);
begin
  assert names = 'أحمد علي,سارة يوسف', 'supervisor of «خدمة العملاء» sees its members only: ' || coalesce(names, '-');
  begin perform public.monitor_employee_set(1, false); assert false, 'only managers change who is followed';
  exception when insufficient_privilege then null; end;
  begin perform public.work_hours_set('[0,1,2,3,4]', '08:00', '16:00'); assert false, 'a supervisor does not set the company hours';
  exception when insufficient_privilege then null; end;
  assert (public.work_hours()->>'start') = '09:00', 'everyone on the team reads the calendar';
end $$;
reset role;
delete from public.team_section_members where user_id = '00000000-0000-0000-0000-0000000000e7' and role = 'employee';

-- ---------- one work calendar for the team and for monitoring ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare c jsonb; v jsonb;
begin
  -- monitoring's company level shows the shared calendar and saves it
  c := (select x->'settings' from jsonb_array_elements(public.monitor_policies()->'levels') x where x->>'scope' = 'company');
  assert c->>'work_start' = '09:00' and c->'work_days' = '[0, 1, 2, 3, 4, 6]', 'company level shows the calendar: ' || c::text;
  perform public.monitor_policy_set('company', null, c || '{"work_start": "10:00", "work_end": "18:00", "work_days": [0, 1, 2, 3, 4]}');
  v := public.work_hours() - 'holidays';
  assert v = '{"days": [0, 1, 2, 3, 4], "start": "10:00", "end": "18:00"}', 'saved as the company calendar: ' || v::text;
  assert public.monitor_policies(current_setting('t.karim')::bigint)->'effective'->>'work_start' = '10:00', 'monitoring reads it';
end $$;
reset role;
do $$
declare v jsonb;
begin
  -- the team's deadlines follow it: Thursday 17:00 Cairo + 2 work hours → Sunday 11:00 (Friday and Saturday off now)
  assert app_private.add_work_hours('2026-01-08 17:00+02', 2) = '2026-01-11 11:00+02',
    'deadline: ' || app_private.add_work_hours('2026-01-08 17:00+02', 2);
  assert not app_private.in_work_hours('2026-01-10 12:00+02'), 'Saturday is off now';
  assert app_private.work_ms('2026-01-11 09:00+02', '2026-01-11 12:00+02') = 2 * 3600 * 1000, 'work time from 10:00';
end $$;
set role authenticated;
do $$
declare v jsonb;
begin
  -- bad calendars
  begin perform public.work_hours_set('[]', '09:00', '17:00'); assert false, 'no work days';
  exception when invalid_parameter_value then null; end;
  begin perform public.work_hours_set('[1, 7]', '09:00', '17:00'); assert false, 'day 7';
  exception when invalid_parameter_value then null; end;
  begin perform public.work_hours_set('[1]', '17:00', '09:00'); assert false, 'ends before it starts';
  exception when invalid_parameter_value then null; end;
  -- back to Saturday–Thursday 9–5 for anything after
  v := public.work_hours_set('[6, 0, 1, 2, 3, 4, 4]', '09:00', '17:00');
  assert v->'days' = '[0, 1, 2, 3, 4, 6]', 'days sorted, no repeats: ' || v::text;
end $$;
reset role;
do $$ begin
  assert app_private.add_work_hours('2026-01-08 16:00+02', 2) = '2026-01-10 10:00+02', 'Saturday is a work day again';
end $$;

-- ---------- 0083: the work done next to the time on the PC ----------
-- سارة on Monday 2026-01-05 (her minutes from 19t): two items delivered (one confirmed, one sent back), a task done;
-- and one item on Sunday the 11th, outside the report below
do $$
declare sara uuid := '00000000-0000-0000-0000-00000000ab06'; sec bigint := (select id from public.team_sections where name = 'خدمة العملاء');
        p bigint := (select id from public.products order by id limit 1); p2 bigint := (select id from public.products order by id offset 1 limit 1); i1 bigint; i2 bigint; i3 bigint;
begin
  insert into public.team_work_items (section_id, product_id, sku, assignee, status, confirmed_at)
  values (sec, p, (select sku from public.products where id = p), sara, 'confirmed', '2026-01-05 15:00+02') returning id into i1;
  insert into public.team_work_items (section_id, product_id, sku, assignee, status)
  values (sec, p, (select sku from public.products where id = p), sara, 'todo') returning id into i2;
  insert into public.team_work_items (section_id, product_id, sku, assignee, status)
  values (sec, p2, (select sku from public.products where id = p2), sara, 'review') returning id into i3;
  insert into public.team_work_events (item_id, actor, kind, created_at) values
    (i1, sara, 'submit', '2026-01-05 11:00+02'), (i2, sara, 'submit', '2026-01-05 12:00+02'),
    (i2, '00000000-0000-0000-0000-0000000000e7', 'return', '2026-01-05 13:00+02'),
    (i3, sara, 'submit', '2026-01-11 10:00+02');
  insert into public.team_tasks (from_user, to_user, type, status, done_at)
  values ('00000000-0000-0000-0000-0000000000e7', sara, 'أخرى', 'done', '2026-01-05 16:00+02');
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare j jsonb := public.monitor_report('2026-01-04', '2026-01-10');
        o jsonb := (select x->'output' from jsonb_array_elements(j->'employees') x where x->>'name' = 'سارة يوسف');
begin
  assert o = '{"submitted": 2, "confirmed": 1, "returned": 1, "tasks_done": 1}', 'سارة''s output: ' || coalesce(o::text, 'null');
  assert (select x->'output'->>'submitted' from jsonb_array_elements(j->'employees') x where x->>'name' = 'أحمد علي') = '0', 'nothing for أحمد';
end $$;
reset role;

select '19z monitor team: ok';
