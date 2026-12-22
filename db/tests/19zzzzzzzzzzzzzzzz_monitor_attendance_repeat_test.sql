-- Tests for 0115: late three times in a week → one alert for the week. كريم (PC-K), last week's Saturday to Monday at 10:00.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
select set_config('request.jwt.claim.role', 'service_role', false), set_config('request.jwt.claim.sub', '', false);

do $$
declare k bigint := (select id from monitor.employees where profile_id = '00000000-0000-0000-0000-00000000ab09');
        dev uuid := '00000000-0000-0000-0000-00000000d0a9';
        v_today date := (now() at time zone 'Africa/Cairo')::date;
        ws date := v_today - ((extract(dow from v_today)::int + 1) % 7) - 7;   -- last week's Saturday
        rules jsonb := jsonb_build_object('attendance_repeat', jsonb_build_object('on', true, 'p', jsonb_build_object('absent_days', 2, 'late_days', 3)));
        a monitor.alerts; n int;
begin
  update monitor.devices set status = 'active', employee_id = k where id = dev;
  delete from hr_holidays where day between ws and ws + 5;
  delete from monitor.alerts where kind = 'attendance_repeat';   -- an earlier test's scan can leave this week's one, depending on the hour it runs
  insert into monitor.activity_minutes (device_id, minute, employee_id, mouse, keys, active_seconds, app, title)
  select dev, app_private.monitor_day_start(ws + d) + interval '10 hours' + i * interval '1 minute', k, 20, 30, 60, 'EXCEL.EXE', 'x.xlsx'
    from generate_series(0, 2) d, generate_series(0, 29) i on conflict do nothing;

  -- two late days: nothing yet
  perform app_private.monitor_scan_attendance(rules, ws + 1, app_private.monitor_day_start(ws + 1) + interval '12 hours');
  assert not exists (select 1 from monitor.alerts where kind = 'attendance_repeat' and employee_id = k and title like '%اتأخر%'), 'two is not yet';
  -- the third: one alert for the week
  perform app_private.monitor_scan_attendance(rules, ws + 2, app_private.monitor_day_start(ws + 2) + interval '12 hours');
  select * into a from monitor.alerts where kind = 'attendance_repeat' and employee_id = k;
  assert a.id is not null and a.title like 'الأسبوع ده:%اتأخر 3 مرات:%' and a.severity = 'medium', 'alert: ' || coalesce(a.title, 'none');
  -- again later in the week: the same alert
  perform app_private.monitor_scan_attendance(rules, ws + 3, app_private.monitor_day_start(ws + 3) + interval '12 hours');
  select count(*) into n from monitor.alerts where kind = 'attendance_repeat' and employee_id = k;
  assert n = 1, 'one per week: ' || n;
  assert app_private.monitor_alert_label('attendance_repeat') = 'غياب أو تأخير متكرر الأسبوع ده', 'label';
  -- off: nothing
  delete from monitor.alerts where kind = 'attendance_repeat';
  perform app_private.monitor_scan_attendance(jsonb_set(rules, '{attendance_repeat,on}', 'false'), ws + 2, app_private.monitor_day_start(ws + 2) + interval '12 hours');
  assert not exists (select 1 from monitor.alerts where kind = 'attendance_repeat'), 'off';

  delete from monitor.activity_minutes where device_id = dev and minute >= app_private.monitor_day_start(ws) and minute < app_private.monitor_day_start(ws + 3)
     and extract(hour from minute at time zone 'Africa/Cairo') = 10;
end $$;
select set_config('request.jwt.claim.role', '', false);
select '19zzzzzzzzzzzzzzzz attendance repeat: ok';
