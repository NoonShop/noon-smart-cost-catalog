-- Tests for 0077: «رقيب» alerts — every rule, one alert per thing, notifications, handling, scope, the rules editor.
-- Runs after 19t (سارة يوسف / PC-76 with a day of minutes on Monday 2026-01-05, the supervisor e7 of her group).
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;

-- the day, at 14:00 Cairo: more signals on her PCs, and a PC of another group's employee
do $$
declare e bigint := (select id from monitor.employees where code = 'E-76');
        mona bigint := (select id from monitor.employees where full_name = 'منى حسن');
        d76 uuid := '00000000-0000-0000-0000-00000000d076'; d77 uuid := '00000000-0000-0000-0000-00000000d077';
        d78 uuid := '00000000-0000-0000-0000-00000000d078'; i int;
begin
  update monitor.devices set last_seen_at = '2026-01-05 12:00+02' where id = d76;   -- quiet since noon
  insert into monitor.devices (id, employee_id, hostname, public_key, last_seen_at, clock_skew_ms)
  values (d77, e, 'PC-77', decode(md5('raqeeb-77') || md5('raqeeb-77b'), 'hex'), '2026-01-05 13:59+02', 600000),
         (d78, mona, 'PC-78', decode(md5('raqeeb-78') || md5('raqeeb-78b'), 'hex'), '2026-01-05 13:59+02', 0);
  -- a USB jiggler on PC-77: 50 minutes of mouse, no keys, one window
  for i in 0..49 loop
    insert into monitor.activity_minutes (device_id, minute, employee_id, mouse, active_seconds, app, title)
    values (d77, '2026-01-05 10:00+02'::timestamptz + make_interval(mins => i), e, 15, 60, 'chrome.exe', 'YouTube');
  end loop;
  -- the service was found stopped; the collector died six times
  insert into monitor.events (device_id, at, kind) values (d76, '2026-01-05 11:00+02', 'guard_started_service');
  for i in 1..6 loop
    insert into monitor.events (device_id, at, kind) values (d76, '2026-01-05 11:00+02'::timestamptz + make_interval(mins => i), 'collector_exit');
  end loop;
  -- a third identical screenshot
  insert into monitor.screenshots (id, device_id, employee_id, taken_at, path, bytes, phash, stored)
  values ('00000000-0000-0000-0000-000000005a04', d76, e, '2026-01-05 09:48+02', 'x/4.webp', 1000, 42, true);
end $$;

select set_config('t.new_alerts', app_private.monitor_scan(true, '2026-01-05 14:00+02')::text, false);
do $$
declare d76 uuid := '00000000-0000-0000-0000-00000000d076'; d77 uuid := '00000000-0000-0000-0000-00000000d077';
        k text;
begin
  assert current_setting('t.new_alerts')::int >= 6, 'new alerts: ' || current_setting('t.new_alerts');
  for k in select unnest(array['mouse_only', 'frozen_screen', 'service_tamper', 'offline_in_hours', 'collector_unstable', 'clock_changed']) loop
    assert exists (select 1 from monitor.alerts where kind = k and day = '2026-01-05'), 'alert ' || k;
  end loop;
  assert (select device_id from monitor.alerts where kind = 'mouse_only' and day = '2026-01-05') = d77, 'jiggler on PC-77';
  assert (select detail->>'minutes' from monitor.alerts where kind = 'mouse_only' and day = '2026-01-05') = '50', 'jiggler minutes';
  assert (select detail->>'repeats' from monitor.alerts where kind = 'frozen_screen' and device_id = d76) = '3', 'three same screenshots';
  assert (select device_id from monitor.alerts where kind = 'offline_in_hours' and day = '2026-01-05') = d76, 'PC-76 went quiet, PC-77 did not';
  assert (select title from monitor.alerts where kind = 'offline_in_hours' and device_id = d76) like '%12:00%', 'quiet since 12:00';
  assert (select severity from monitor.alerts where kind = 'service_tamper' and device_id = d76) = 'high', 'tamper is high';
  assert not exists (select 1 from monitor.alerts where kind = 'injected_input' and day = '2026-01-05'),
    '3 injected minutes are under the default of 5';
  assert not exists (select 1 from monitor.alerts where kind in ('late_start', 'idle_long')), 'rules that are off';
  -- the bell: the admin got the high one (e-mail kind) and the medium ones (site kind); the supervisor nothing (no monitor_alerts)
  assert exists (select 1 from public.notifications n join monitor.alerts a on n.key = 'monitor:alert:' || a.id
                  where a.kind = 'service_tamper' and a.device_id = d76 and n.code = 'monitor_alert'
                    and n.user_id = '00000000-0000-0000-0000-0000000000a1'), 'admin notified (high)';
  assert exists (select 1 from public.notifications n join monitor.alerts a on n.key = 'monitor:alert:' || a.id
                  where a.kind = 'mouse_only' and n.code = 'monitor_alert_low' and n.link = 'monitor/alerts'), 'medium → site only';
  assert not exists (select 1 from public.notifications where user_id = '00000000-0000-0000-0000-0000000000e7' and code like 'monitor_%'),
    'no monitor_alerts permission, no alerts';
end $$;

-- the same scan again: nothing new, nothing doubled
select set_config('t.alerts_before', (select count(*) from monitor.alerts)::text, false),
       set_config('t.notes_before', (select count(*) from public.notifications where code like 'monitor_%')::text, false);
do $$ begin
  assert app_private.monitor_scan(true, '2026-01-05 14:00+02') = 0, 'rescan adds nothing';
  assert (select count(*) from monitor.alerts) = current_setting('t.alerts_before')::int, 'no duplicates';
  assert (select count(*) from public.notifications where code like 'monitor_%') = current_setting('t.notes_before')::int, 'no second notification';
end $$;

-- PC-76 is back: the quiet stretch closes
update monitor.devices set last_seen_at = '2026-01-05 13:55+02' where id = '00000000-0000-0000-0000-00000000d076';
do $$ begin
  perform app_private.monitor_scan(true, '2026-01-05 14:00+02');
  assert (select ended_at from monitor.alerts where kind = 'offline_in_hours' and device_id = '00000000-0000-0000-0000-00000000d076')
         = '2026-01-05 13:55+02', 'stretch closed';
  assert (select title from monitor.alerts where kind = 'offline_in_hours' and device_id = '00000000-0000-0000-0000-00000000d076')
         like '%12:00%13:55%', 'title says from / to';
  assert (select count(*) from monitor.alerts where kind = 'offline_in_hours') = 1, 'still one stretch';
end $$;

-- the automatic scan runs at most once a minute
do $$ begin
  perform app_private.monitor_scan(true, now());
  assert app_private.monitor_scan(false) = 0, 'throttled';
  assert (select last_at from monitor.scan_state) = now(), 'last run kept';
end $$;

-- =====================================================================
-- the admin: rules and alerts
-- =====================================================================
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare j jsonb; v_id bigint;
begin
  j := public.monitor_alert_rules();
  assert jsonb_array_length(j) = 11, 'eleven rules (0100: the fingerprint and the PC)';
  assert j->0->>'kind' = 'injected_input' and (j->0->'params'->>'min_minutes')::int = 5, 'first rule';
  -- lower the jiggler threshold to 3 minutes
  perform public.monitor_alert_rule_set('injected_input', true, 'high', '{"min_minutes": 3}');
  begin perform public.monitor_alert_rule_set('injected_input', true, 'high', '{"drop": 1}'); assert false, 'unknown param';
  exception when invalid_parameter_value then null; end;
  begin perform public.monitor_alert_rule_set('injected_input', true, 'high', '{"min_minutes": 0}'); assert false, 'out of range';
  exception when invalid_parameter_value then null; end;
  begin perform public.monitor_alert_rule_set('injected_input', true, 'urgent'); assert false, 'bad severity';
  exception when invalid_parameter_value then null; end;
  begin perform public.monitor_alert_rule_set('nope', true, 'low'); assert false, 'unknown rule';
  exception when invalid_parameter_value then null; end;

  j := public.monitor_alerts('open', null, '2026-01-05', '2026-01-05');
  assert jsonb_array_length(j) >= 6, 'open alerts of the day';
  assert (select x->>'employee' from jsonb_array_elements(j) x where x->>'kind' = 'mouse_only') = 'سارة يوسف', 'employee name';
  assert (select x->>'label' from jsonb_array_elements(j) x where x->>'kind' = 'mouse_only') like 'ماوس%', 'label';

  select (x->>'id')::bigint into v_id from jsonb_array_elements(j) x where x->>'kind' = 'clock_changed';
  perform public.monitor_alert_handle(v_id, 'dismissed', 'الجهاز ساعته بايظة، اتصلحت');
  assert not exists (select 1 from jsonb_array_elements(public.monitor_alerts('open', null, '2026-01-05', '2026-01-05')) x
                      where (x->>'id')::bigint = v_id), 'dismissed is not open';
  assert (select x->>'note' from jsonb_array_elements(public.monitor_alerts('all', null, '2026-01-05', '2026-01-05')) x
           where (x->>'id')::bigint = v_id) like 'الجهاز%', 'note kept';
  begin perform public.monitor_alert_handle(v_id, 'done'); assert false, 'bad status';
  exception when invalid_parameter_value then null; end;
  assert (public.nav_counts()->>'monitor_alerts')::int > 0, 'sidebar count';
  assert public.monitor_scan_now() >= 0, 'scan now';
end $$;
reset role;
do $$ begin
  assert exists (select 1 from monitor.alerts a join public.notifications n on n.key = 'monitor:alert:' || a.id
                  where a.kind = 'clock_changed' and n.resolved_at is not null), 'handled → bell closed';
  assert exists (select 1 from monitor.audit_log where action = 'alert_handled'), 'audited';
  assert exists (select 1 from monitor.audit_log where action = 'alert_rule_set' and target = 'injected_input'), 'rule change audited';
end $$;

-- the new threshold catches the 3 injected minutes of the morning
do $$ begin
  assert app_private.monitor_scan(true, '2026-01-05 14:00+02') = 1, 'one new alert';
  assert (select detail->>'minutes' from monitor.alerts where kind = 'injected_input' and day = '2026-01-05') = '3', 'injected minutes';
  -- a dismissed alert that happens again the same day stays dismissed (one alert per thing per day)
  assert (select status from monitor.alerts where kind = 'clock_changed' and device_id = '00000000-0000-0000-0000-00000000d077') = 'dismissed', 'stays dismissed';
end $$;

-- =====================================================================
-- the supervisor with monitor_alerts: their group only
-- =====================================================================
update public.profiles set permissions = array['monitor_view_group', 'monitor_alerts'] where email = 'supervisor@test';
-- new things on her PC-77 and on منى's PC-78 (another group)
insert into monitor.events (device_id, at, kind) values ('00000000-0000-0000-0000-00000000d077', '2026-01-05 13:00+02', 'service_reenabled'),
                                                        ('00000000-0000-0000-0000-00000000d078', '2026-01-05 13:00+02', 'update_rejected');
select app_private.monitor_scan(true, '2026-01-05 14:00+02') is not null;
do $$ begin
  assert exists (select 1 from public.notifications n join monitor.alerts a on n.key = 'monitor:alert:' || a.id
                  where n.user_id = '00000000-0000-0000-0000-0000000000e7' and a.device_id = '00000000-0000-0000-0000-00000000d077'),
    'supervisor told about their employee';
  assert not exists (select 1 from public.notifications n join monitor.alerts a on n.key = 'monitor:alert:' || a.id
                      where n.user_id = '00000000-0000-0000-0000-0000000000e7' and a.device_id = '00000000-0000-0000-0000-00000000d078'),
    'not about another group';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e7', false);
set role authenticated;
do $$
declare j jsonb := public.monitor_alerts('all'); v_other bigint;
begin
  assert jsonb_array_length(j) > 0, 'sees alerts';
  assert not exists (select 1 from jsonb_array_elements(j) x where x->>'device' = 'PC-78'), 'not another group';
  assert jsonb_array_length(public.monitor_alert_rules()) = 11, 'may read the rules';
  begin perform public.monitor_alert_rule_set('mouse_only', false, 'low'); assert false, 'rules are for managers';
  exception when insufficient_privilege then null; end;
  begin perform public.monitor_scan_now(); assert false, 'scan now is for managers';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
select set_config('t.other_alert', (select id from monitor.alerts where device_id = '00000000-0000-0000-0000-00000000d078' limit 1)::text, false);
set role authenticated;
do $$ begin
  begin perform public.monitor_alert_handle(current_setting('t.other_alert')::bigint, 'acknowledged'); assert false, 'another group''s alert';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
update public.profiles set permissions = array['monitor_view_group'] where email = 'supervisor@test';

-- without monitor_alerts: nothing
set role authenticated;
do $$ begin
  begin perform public.monitor_alerts(); assert false, 'alerts need the permission';
  exception when insufficient_privilege then null; end;
  assert (public.nav_counts()->>'monitor_alerts')::int = 0, 'no count without the permission';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  begin perform public.monitor_alert_rules(); assert false, 'viewer must not read rules';
  exception when insufficient_privilege then null; end;
end $$;

-- a heartbeat never fails because of the scan
reset role;
do $$ begin
  update monitor.scan_state set last_at = '-infinity';
  update monitor.alert_rules set params = '{"min_minutes": "x"}' where kind = 'mouse_only';   -- a broken rule makes the scan fail
  update monitor.devices set last_seen_at = now() where id = '00000000-0000-0000-0000-00000000d077';
  assert (select last_seen_at from monitor.devices where id = '00000000-0000-0000-0000-00000000d077') = now(), 'heartbeat kept';
  update monitor.alert_rules set params = '{"min_minutes": 45}' where kind = 'mouse_only';
end $$;

select set_config('request.jwt.claim.role', '', false), set_config('request.jwt.claim.sub', '', false);
\echo 'monitor alerts tests passed'
