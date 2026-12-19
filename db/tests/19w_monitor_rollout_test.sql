-- Tests for 0079: «رقيب» pilot readiness — health in the heartbeat, «ابعت السجلات», retention, policy checks.
-- Runs after 19t (PC-76 of سارة يوسف).
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
select set_config('t.emp', (select id::text from monitor.employees where code = 'E-76'), false) is not null;

-- an old screenshot (past 90 days) and a fresh one, both «stored»
insert into monitor.screenshots (id, device_id, employee_id, taken_at, path, bytes, stored)
select gen_random_uuid(), d.id, d.employee_id, now() - interval '100 days', 'rt/old-1.webp', 10, true
  from monitor.devices d where d.hostname = 'PC-76';
insert into monitor.screenshots (id, device_id, employee_id, taken_at, path, bytes, stored)
select gen_random_uuid(), d.id, d.employee_id, now() - interval '1 day', 'rt/new-1.webp', 10, true
  from monitor.devices d where d.hostname = 'PC-76';
update monitor.purge_state set last_at = '-infinity';
select set_config('t.dev', (select id::text from monitor.devices where hostname = 'PC-76'), false);

-- the manager asks for the logs
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare d uuid := current_setting('t.dev')::uuid;
begin
  perform set_config('t.cmd', public.monitor_command(d, 'upload_logs')::text, false);
  -- the new setting is checked
  begin perform public.monitor_policy_set('employee', current_setting('t.emp')::bigint, '{"screenshot_keep_days": 3}'); assert false, 'keep at least 7 days';
  exception when invalid_parameter_value then null; end;
  begin perform public.monitor_policy_set('employee', current_setting('t.emp')::bigint, '{"screenshots_per_hour": 500}'); assert false, 'old checks still there';
  exception when invalid_parameter_value then null; end;
end $$;

reset role;
select set_config('request.jwt.claim.role', 'service_role', false), set_config('request.jwt.claim.sub', '', false);
do $$
declare d uuid := current_setting('t.dev')::uuid; r jsonb; c bigint := current_setting('t.cmd')::bigint;
begin
  -- 1st heartbeat: health, the command goes out, and the retention list comes back (for the Edge Function)
  r := public.agent_heartbeat(d, gen_random_uuid(), now(), null, jsonb_build_object('agent_version', '1.0.0',
         'health', jsonb_build_object('svc_mb', 6.5, 'col_mb', 11.5, 'ram_mb', 4096, 'ram_free_mb', 900, 'disk_free_mb', 50000,
                                      'queue_mb', 0.4, 'cores', 2)));
  assert r->'commands'->0->>'kind' = 'upload_logs', 'command delivered: ' || r::text;
  assert r->'purge' ? 'rt/old-1.webp' and not r->'purge' ? 'rt/new-1.webp', 'the old screenshot is due, the new one not: ' || coalesce(r->>'purge', 'null');
  assert (select health->>'svc_mb' from monitor.devices where id = d) = '6.5', 'last health kept';
  assert (select samples = 1 and mem_mb_max = 18 and cpu_samples = 0 from monitor.device_health_daily where device_id = d), 'first roll-up';

  -- 2nd heartbeat: CPU figures now; the logs; the result of the command; no retention for 10 minutes
  r := public.agent_heartbeat(d, gen_random_uuid(), now(), null, jsonb_build_object('agent_version', '1.0.0',
         'health', jsonb_build_object('svc_mb', 7, 'svc_cpu', 0.2, 'col_mb', 12, 'col_cpu', 0.5, 'ram_free_mb', 700, 'note', 'x'),
         'logs', jsonb_build_object('command', c, 'files', jsonb_build_object('service.log', 'line 1' || chr(10) || 'line 2')),
         'done_commands', jsonb_build_array(jsonb_build_object('id', c, 'ok', true, 'result', '1 file(s)'))));
  assert not (r ? 'purge'), 'retention at most every 10 minutes';
  assert (select samples = 2 and cpu_samples = 1 and cpu_sum = 0.7 and cpu_max = 0.7 and mem_mb_max = 19 and ram_free_min = 700
            from monitor.device_health_daily where device_id = d), 'second roll-up';
  assert (select count(*) from monitor.device_logs where device_id = d and command_id = c) = 1, 'logs stored';
  -- the same logs again (a retried heartbeat) are stored once; logs for a command never sent are refused
  perform public.agent_heartbeat(d, gen_random_uuid(), now(), null,
            jsonb_build_object('logs', jsonb_build_object('command', c, 'files', '{"a.log": "x"}'::jsonb)));
  perform public.agent_heartbeat(d, gen_random_uuid(), now(), null,
            jsonb_build_object('logs', jsonb_build_object('command', 999999, 'files', '{"a.log": "x"}'::jsonb)));
  assert (select count(*) from monitor.device_logs where device_id = d) = 1, 'once, and only for a real command';

  -- the Edge Function deleted the file
  assert public.agent_purge_done(array['rt/old-1.webp']) = 1, 'row removed';
  assert not exists (select 1 from monitor.screenshots where path = 'rt/old-1.webp')
     and exists (select 1 from monitor.screenshots where path = 'rt/new-1.webp'), 'only the old one';
end $$;

-- the dashboard
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare d uuid := current_setting('t.dev')::uuid; j jsonb; l bigint;
begin
  select x into j from jsonb_array_elements(public.monitor_devices()) x where x->>'hostname' = 'PC-76';
  assert (j->'health'->>'svc_mb')::numeric = 7 and (j->'health_7d'->>'mem_max')::numeric = 19
     and (j->'health_7d'->>'cpu_avg')::numeric = 0.7, 'devices list: ' || j::text;
  j := public.monitor_device_detail(d);
  assert jsonb_array_length(j->'health_days') = 1 and (j->'health_days'->0->>'mem_avg')::numeric = 18.5, 'per day: ' || (j->'health_days')::text;
  assert (j->'logs'->0->'files'->>'service.log')::int = 13, 'log list has sizes only: ' || (j->'logs')::text;
  l := (j->'logs'->0->>'id')::bigint;
  j := public.monitor_device_log(l);
  assert j->'files'->>'service.log' like 'line 1%', 'the text';
end $$;

-- the supervisor: no logs
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e7', false);
do $$
declare d uuid := current_setting('t.dev')::uuid; j jsonb;
begin
  j := public.monitor_device_detail(d);
  assert j->'logs' = 'null'::jsonb, 'supervisor does not see the logs list';
  begin perform public.monitor_device_log(1); assert false, 'supervisor can''t open logs';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

-- retention of old rows
do $$
declare d uuid := current_setting('t.dev')::uuid;
begin
  insert into monitor.events (device_id, at, kind) values (d, now() - interval '200 days', 'logon');
  update monitor.purge_state set last_at = '-infinity';
  perform app_private.monitor_purge_due();
  assert not exists (select 1 from monitor.events where device_id = d and at < now() - interval '180 days'), 'old events gone';
  assert app_private.monitor_purge_due() is null, 'throttled';
  assert exists (select 1 from monitor.audit_log where action = 'logs_viewed'), 'opening logs is audited';
end $$;

select 'monitor rollout tests passed';
