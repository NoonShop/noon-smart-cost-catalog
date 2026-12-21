-- Tests for 0098: the PC's settings carry its person's days off (holidays and approved leaves).
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;

do $$
declare dev uuid := '00000000-0000-0000-0000-00000000d0a9';   -- PC-K (19z)
        emp bigint := (select employee_id from monitor.devices where id = '00000000-0000-0000-0000-00000000d0a9');
        today date := (now() at time zone 'Africa/Cairo')::date; c jsonb; v1 text; hr uuid;
begin
  c := app_private.monitor_config(dev);
  assert c->'settings'->'off_days' = '[]', 'no days off yet: ' || (c->'settings')::text;
  v1 := c->>'version';
  insert into public.hr_holidays (day, name) values (today + 3, 'عيد');
  hr := (select h.id from public.hr_employees h join monitor.employees e on e.profile_id = h.profile_id where e.id = emp);
  insert into public.hr_requests (employee_id, type, start_date, end_date, status) values
    (hr, 'annual', today + 10, today + 11, 'approved'), (hr, 'sick', today + 20, today + 20, 'pending'), (hr, 'annual', today + 90, today + 90, 'approved');
  c := app_private.monitor_config(dev);
  assert c->'settings'->'off_days' = jsonb_build_array(to_char(today + 3, 'YYYY-MM-DD'), to_char(today + 10, 'YYYY-MM-DD'), to_char(today + 11, 'YYYY-MM-DD')),
    'holiday + approved leave in the next 45 days: ' || (c->'settings'->'off_days')::text;
  assert c->>'version' <> v1, 'a new version: the PC fetches it';
  -- a PC with nobody on it: the holidays only
  update monitor.devices set employee_id = null where id = dev;
  assert app_private.monitor_config(dev)->'settings'->'off_days' = jsonb_build_array(to_char(today + 3, 'YYYY-MM-DD')), 'holidays only';
  update monitor.devices set employee_id = emp where id = dev;
  delete from public.hr_requests where employee_id = hr;
  delete from public.hr_holidays where day = today + 3;
end $$;

select '19zzzz agent off days: ok';
