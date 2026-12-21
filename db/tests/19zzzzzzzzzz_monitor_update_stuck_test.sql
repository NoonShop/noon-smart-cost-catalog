-- Tests for 0106: a PC that does not take its update. PC-K (كريم) on Thursday 2026-01-22.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;

do $$
declare k bigint := (select id from monitor.employees where profile_id = '00000000-0000-0000-0000-00000000ab09');
        dev uuid := '00000000-0000-0000-0000-00000000d0a9'; a monitor.alerts;
        v_old text; v_seen timestamptz; v_ring text;
begin
  select agent_version, last_seen_at, ring into v_old, v_seen, v_ring from monitor.devices where id = dev;
  update monitor.devices set status = 'active', employee_id = k, agent_version = '8.0.0', ring = 'stable',
         last_seen_at = '2026-01-22 10:00+02' where id = dev;
  insert into monitor.releases (version, ring, rollout_percent, url, sha256, size, signature, created_at)
  values ('9.0.0', 'stable', 100, 'https://example.test/a.msi', repeat('a', 64), 100, 'sig', '2026-01-22 09:00+02');

  -- on and offered 9.0.0, but only 10 minutes of work since: nothing yet
  insert into monitor.activity_minutes (device_id, minute, employee_id, mouse, keys, active_seconds)
  select dev, '2026-01-22 09:00+02'::timestamptz + i * interval '1 minute', k, 5, 5, 60 from generate_series(0, 9) i;
  perform app_private.monitor_scan(true, '2026-01-22 10:00+02');
  assert not exists (select 1 from monitor.alerts where kind = 'update_stuck'), 'not yet';

  -- 5 failures today: the alert, with the PC's reason
  insert into monitor.events (device_id, at, kind, data)
  select dev, '2026-01-22 09:30+02'::timestamptz + i * interval '1 minute', 'update_failed',
         jsonb_build_object('to', '9.0.0', 'why', 'download: HTTP 502: release download failed (403)') from generate_series(0, 4) i;
  perform app_private.monitor_scan(true, '2026-01-22 10:00+02');
  select * into a from monitor.alerts where kind = 'update_stuck' and device_id = dev;
  assert a.id is not null and a.title like '% لسه على 8.0.0 والمتاح 9.0.0 — فشل 5 مرة النهارده (آخر سبب: download: HTTP 502%', 'failures: ' || coalesce(a.title, 'none');
  assert a.severity = 'medium', 'medium';
  delete from monitor.alerts where kind = 'update_stuck';
  delete from monitor.events where device_id = dev and kind = 'update_failed' and at >= '2026-01-22' and at < '2026-01-23';

  -- no failure, but 40 minutes of work since the release: also stuck
  insert into monitor.activity_minutes (device_id, minute, employee_id, mouse, keys, active_seconds)
  select dev, '2026-01-22 09:10+02'::timestamptz + i * interval '1 minute', k, 5, 5, 60 from generate_series(0, 29) i;
  perform app_private.monitor_scan(true, '2026-01-22 10:00+02');
  select * into a from monitor.alerts where kind = 'update_stuck' and device_id = dev;
  assert a.title like '%ماحاولش يتحدّث', 'never tried: ' || coalesce(a.title, 'none');
  delete from monitor.alerts where kind = 'update_stuck';

  -- updated: nothing
  update monitor.devices set agent_version = '9.0.0' where id = dev;
  perform app_private.monitor_scan(true, '2026-01-22 10:00+02');
  assert not exists (select 1 from monitor.alerts where kind = 'update_stuck'), 'up to date';
  -- off for hours: nothing
  update monitor.devices set agent_version = '8.0.0', last_seen_at = '2026-01-22 06:00+02' where id = dev;
  perform app_private.monitor_scan(true, '2026-01-22 10:00+02');
  assert not exists (select 1 from monitor.alerts where kind = 'update_stuck'), 'PC is off';

  delete from monitor.alerts where day = '2026-01-22';
  delete from monitor.releases where version = '9.0.0';
  delete from monitor.activity_minutes where device_id = dev and minute >= '2026-01-22' and minute < '2026-01-23';
  update monitor.devices set agent_version = v_old, last_seen_at = v_seen, ring = v_ring where id = dev;
end $$;

select app_private.monitor_alert_label('update_stuck') = 'الجهاز مش بيتحدّث';
select '19zzzzzzzzzz update stuck: ok';
