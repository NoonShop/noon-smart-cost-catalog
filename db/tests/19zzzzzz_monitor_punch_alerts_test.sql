-- Tests for 0100: alerts when the fingerprint and the PC disagree. كريم (PC-K, followed since 19z) on the company calendar.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;

do $$
declare k bigint := (select id from monitor.employees where profile_id = '00000000-0000-0000-0000-00000000ab09');
        dev uuid := '00000000-0000-0000-0000-00000000d0a9'; a monitor.alerts;
begin
  update public.hr_employees set code = 'K-09', device_user_id = null, device_sn = null, shift_id = null,
         custom_start = null, custom_end = null, custom_work_days = null
   where profile_id = '00000000-0000-0000-0000-00000000ab09';
  update monitor.devices set status = 'active', employee_id = k where id = dev;

  -- Monday 12th: punched 09:00, nothing on the PC
  insert into public.hr_punches (device_sn, device_user_id, punched_at) values ('A1', 'K-09', '2026-01-12 09:00');
  perform app_private.monitor_scan(true, '2026-01-12 09:30+02');
  assert not exists (select 1 from monitor.alerts where kind = 'punch_no_pc' and employee_id = k), 'not yet: half an hour';
  perform app_private.monitor_scan(true, '2026-01-12 10:05+02');
  select * into a from monitor.alerts where kind = 'punch_no_pc' and employee_id = k and day = '2026-01-12';
  assert a.id is not null and a.title like 'بصم 09:00 ومفيش أي شغل على الجهاز%', 'punched, no PC: ' || coalesce(a.title, 'none');

  -- Tuesday 13th: 70 minutes on the PC from 09:00, no punch (he punched yesterday: the fingerprint is in use for him)
  insert into monitor.activity_minutes (device_id, minute, employee_id, mouse, keys, active_seconds)
  select dev, m, k, 20, 30, 60 from generate_series('2026-01-13 09:00+02'::timestamptz, '2026-01-13 10:09+02', interval '1 minute') m;
  perform app_private.monitor_scan(true, '2026-01-13 10:15+02');
  select * into a from monitor.alerts where kind = 'pc_no_punch' and employee_id = k and day = '2026-01-13';
  assert a.id is not null and a.title like 'شغّال على الجهاز من 09:00 (70 دقيقة)%', 'PC, no punch: ' || coalesce(a.title, 'none');
  assert a.severity = 'low', 'low';
  assert not exists (select 1 from monitor.alerts where kind = 'punch_no_pc' and day = '2026-01-13'), 'no punch, no punch_no_pc';

  -- Wednesday 14th: punched 09:00 and worked from 09:10 — nothing
  insert into public.hr_punches (device_sn, device_user_id, punched_at) values ('A1', 'K-09', '2026-01-14 09:00');
  insert into monitor.activity_minutes (device_id, minute, employee_id, mouse, keys, active_seconds)
  select dev, m, k, 20, 30, 60 from generate_series('2026-01-14 09:10+02'::timestamptz, '2026-01-14 10:30+02', interval '1 minute') m;
  perform app_private.monitor_scan(true, '2026-01-14 10:35+02');
  assert not exists (select 1 from monitor.alerts where kind in ('punch_no_pc', 'pc_no_punch') and day = '2026-01-14'), 'all in order';

  -- someone whose fingerprint is not in use never gets pc_no_punch
  delete from public.hr_punches where device_user_id = 'K-09';
  delete from monitor.alerts where kind = 'pc_no_punch';
  perform app_private.monitor_scan(true, '2026-01-13 10:15+02');
  assert not exists (select 1 from monitor.alerts where kind = 'pc_no_punch'), 'no fingerprint in use: no alert';

  delete from monitor.alerts where kind in ('punch_no_pc', 'pc_no_punch');
  delete from monitor.activity_minutes where device_id = dev and minute >= '2026-01-13' and minute < '2026-01-15';
end $$;

select app_private.monitor_alert_label('punch_no_pc') = 'بصم ومفيش شغل على الجهاز';
select '19zzzzzz punch alerts: ok';
