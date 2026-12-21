-- Tests for 0103: too long on unproductive programs and sites. كريم (PC-K) on Wednesday 2026-01-21.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;

do $$
declare k bigint := (select id from monitor.employees where profile_id = '00000000-0000-0000-0000-00000000ab09');
        dev uuid := '00000000-0000-0000-0000-00000000d0a9'; a monitor.alerts;
begin
  update monitor.devices set status = 'active', employee_id = k where id = dev;
  -- 50 min YouTube in Chrome, 20 min Facebook, 30 min Excel
  insert into monitor.activity_minutes (device_id, minute, employee_id, mouse, keys, active_seconds, app, title)
  select dev, '2026-01-21 09:00+02'::timestamptz + i * interval '1 minute', k, 20, 30, 60,
         case when i < 70 then 'chrome.exe' else 'EXCEL.EXE' end,
         case when i < 50 then 'cats - YouTube' when i < 70 then 'Facebook' else 'المخزون.xlsx' end
    from generate_series(0, 99) i;

  assert not (select enabled from monitor.alert_rules where kind = 'unproductive_long'), 'off by default';
  perform app_private.monitor_scan(true, '2026-01-21 10:45+02');
  assert not exists (select 1 from monitor.alerts where kind = 'unproductive_long'), 'off: nothing';

  update monitor.alert_rules set enabled = true where kind = 'unproductive_long';
  perform app_private.monitor_scan(true, '2026-01-21 09:40+02');
  assert not exists (select 1 from monitor.alerts where kind = 'unproductive_long'), 'not yet: 40 minutes';
  perform app_private.monitor_scan(true, '2026-01-21 10:45+02');
  select * into a from monitor.alerts where kind = 'unproductive_long' and employee_id = k and day = '2026-01-21';
  assert a.id is not null and a.title like '70 دقيقة النهارده على برامج ومواقع غير منتجة (أكترها: chrome.exe — cats - YouTube%', 'alert: ' || coalesce(a.title, 'none');
  assert a.severity = 'low' and (a.detail->>'minutes')::int = 70, 'low, 70 minutes';
  perform app_private.monitor_scan(true, '2026-01-21 10:50+02');
  assert (select count(*) from monitor.alerts where kind = 'unproductive_long') = 1, 'one a day';

  update monitor.alert_rules set enabled = false where kind = 'unproductive_long';
  delete from monitor.alerts where kind = 'unproductive_long';
  delete from monitor.activity_minutes where device_id = dev and minute >= '2026-01-21' and minute < '2026-01-22';
end $$;

select app_private.monitor_alert_label('unproductive_long') = 'وقت كتير على حاجات غير منتجة';
select '19zzzzzzzz unproductive alert: ok';
