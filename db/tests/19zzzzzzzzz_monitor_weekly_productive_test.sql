-- Tests for 0104: «منتج N%» in the Saturday e-mail's monitoring lines. كريم (PC-K), yesterday
-- (the day before when yesterday was Friday, the day off: any work then is overtime).
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;

do $$
declare k bigint := (select id from monitor.employees where profile_id = '00000000-0000-0000-0000-00000000ab09');
        dev uuid := '00000000-0000-0000-0000-00000000d0a9';
        t0 timestamptz := app_private.monitor_day_start((now() at time zone 'Africa/Cairo')::date - case when extract(isodow from (now() at time zone 'Africa/Cairo')::date - 1) = 5 then 2 else 1 end) + interval '9 hours';
        l text;
begin
  update monitor.devices set status = 'active', employee_id = k where id = dev;
  insert into monitor.activity_minutes (device_id, minute, employee_id, mouse, keys, active_seconds, app, title)
  select dev, t0 + i * interval '1 minute', k, 20, 30, 60, case when i < 30 then 'EXCEL.EXE' else 'chrome.exe' end,
         case when i < 30 then 'x.xlsx' else 'YouTube' end
    from generate_series(0, 39) i
  on conflict do nothing;
  select x into l from jsonb_array_elements_text(app_private.monitor_week_lines('00000000-0000-0000-0000-0000000000a1')) x where x like (select full_name from monitor.employees where id = k) || ':%';
  assert l like '%، منتج 75\%%', 'his line: ' || coalesce(l, 'none');
  assert l not like '%إضافي%', 'in hours: no overtime';
  -- 0111: 40 minutes after the shift end yesterday (or on a day off): «إضافي»
  insert into monitor.activity_minutes (device_id, minute, employee_id, mouse, keys, active_seconds, app, title)
  select dev, app_private.monitor_day_start((now() at time zone 'Africa/Cairo')::date - case when extract(isodow from (now() at time zone 'Africa/Cairo')::date - 1) = 5 then 2 else 1 end) + interval '22 hours' + i * interval '1 minute',
         k, 20, 30, 60, 'EXCEL.EXE', 'x.xlsx' from generate_series(0, 39) i on conflict do nothing;
  select x into l from jsonb_array_elements_text(app_private.monitor_week_lines('00000000-0000-0000-0000-0000000000a1')) x
   where x like (select full_name from monitor.employees where id = k) || ':%';
  assert l like '%، إضافي 0 س 40 د', 'overtime: ' || coalesce(l, 'none');
  delete from monitor.activity_minutes where device_id = dev
     and minute >= app_private.monitor_day_start((now() at time zone 'Africa/Cairo')::date - case when extract(isodow from (now() at time zone 'Africa/Cairo')::date - 1) = 5 then 2 else 1 end) + interval '22 hours'
     and minute < app_private.monitor_day_start((now() at time zone 'Africa/Cairo')::date - case when extract(isodow from (now() at time zone 'Africa/Cairo')::date - 1) = 5 then 2 else 1 end) + interval '23 hours';
  delete from monitor.activity_minutes where device_id = dev and minute >= t0 and minute < t0 + interval '40 minutes';
end $$;
select '19zzzzzzzzz weekly productive: ok';
