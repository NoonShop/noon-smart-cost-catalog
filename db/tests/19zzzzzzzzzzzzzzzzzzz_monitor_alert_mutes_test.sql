-- Tests for 0118: pause one alert kind for one employee. كريم, late_start, 3 days.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
select set_config('request.jwt.claim.role', 'service_role', false), set_config('request.jwt.claim.sub', '', false);

do $$
declare k bigint := (select id from monitor.employees where profile_id = '00000000-0000-0000-0000-00000000ab09');
        t date := (now() at time zone 'Africa/Cairo')::date; u date; aid bigint;
begin
  u := public.monitor_alert_mute(k, 'late_start', 3, 'بيشتغل من البيت');
  assert u = t + 2, 'until: ' || u;
  assert exists (select 1 from jsonb_array_elements(public.monitor_alert_mutes()) x where (x->>'employee_id')::bigint = k
                   and x->>'kind' = 'late_start' and x->>'note' = 'بيشتغل من البيت'), 'listed';
  aid := app_private.monitor_alert_raise('late_start', k, null, 'mute-test:' || t, t, now(), now(), 'اختبار', '{}');
  assert aid is null and not exists (select 1 from monitor.alerts where dedupe = 'late_start:mute-test:' || t), 'paused: nothing raised';
  -- another kind still raises
  aid := app_private.monitor_alert_raise('idle_long', k, null, 'mute-test:' || t, t, now(), now(), 'اختبار', '{}');
  assert aid is not null, 'other kinds still raise';
  delete from monitor.alerts where id = aid;
  -- after the pause: raises
  aid := app_private.monitor_alert_raise('late_start', k, null, 'mute-test:' || (t + 3), t + 3, now(), now(), 'اختبار', '{}');
  assert aid is not null, 'after the pause';
  delete from monitor.alerts where dedupe like '%mute-test%';
  -- resume now
  perform public.monitor_alert_mute(k, 'late_start', null);
  assert not exists (select 1 from monitor.alert_mutes where employee_id = k), 'resumed';
  begin perform public.monitor_alert_mute(k, 'late_start', 200); assert false, 'too long';
  exception when invalid_parameter_value then null; end;
end $$;
select set_config('request.jwt.claim.role', '', false);
select '19zzzzzzzzzzzzzzzzzzz alert mutes: ok';
