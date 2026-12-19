-- Tests for 0075: «رقيب» monitoring core — permissions, enrollment, agent calls, policies, releases.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;

-- a supervisor (editor) of one group, another editor with nothing, the viewer from 10_
insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000e7', 'supervisor@test'),
                                          ('00000000-0000-0000-0000-0000000000e8', 'plain-editor@test'),
                                          ('00000000-0000-0000-0000-00000000ab01', 'ahmed@test'),
                                          ('00000000-0000-0000-0000-00000000ab02', 'mona@test');
-- the two employees are team members (0082): their monitoring rows come from their profiles
update public.profiles set full_name = 'أحمد علي', role = 'editor', active = true where email = 'ahmed@test';
update public.profiles set full_name = 'منى حسن', role = 'editor', active = true where email = 'mona@test';
-- the departments are the team's sections: the supervisor runs «خدمة العملاء» where أحمد works; منى is in «المخزن»
insert into public.team_sections (name, check_kind, sort) values ('خدمة العملاء', 'human', 101), ('المخزن', 'human', 102);
insert into public.team_section_members (section_id, user_id, role)
select s.id, u.id::uuid, u.role from (values ('خدمة العملاء', '00000000-0000-0000-0000-0000000000e7', 'supervisor'),
                                             ('خدمة العملاء', '00000000-0000-0000-0000-00000000ab01', 'employee'),
                                             ('المخزن', '00000000-0000-0000-0000-00000000ab02', 'employee')) u(sec, id, role)
  join public.team_sections s on s.name = u.sec;
do $$ begin
  assert (select full_name from monitor.employees where profile_id = '00000000-0000-0000-0000-00000000ab01') = 'أحمد علي',
    'every team member has a monitoring row named like their profile';
  assert not (select active from monitor.employees where profile_id = '00000000-0000-0000-0000-00000000ab01'),
    'not followed until a PC is theirs';
end $$;
update public.profiles set role = 'editor', active = true, permissions = array['monitor_view_group']
 where email = 'supervisor@test';
update public.profiles set role = 'editor', active = true where email = 'plain-editor@test';

do $$ begin
  assert not (select 'monitor_view_all' = any (permissions) from public.profiles where email = 'plain-editor@test'),
    'nobody gets a monitor permission by default';
  assert app_private.permission_label('monitor_screenshots') = 'يشوف لقطات الشاشة', 'label';
end $$;

-- =====================================================================
-- 1) the admin sets up groups, employees, an enrollment code
-- =====================================================================
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
create temp table t_ids (k text primary key, v text);
grant all on t_ids to public;
set role authenticated;

do $$
declare g1 bigint; g2 bigint; e1 bigint; e2 bigint; c jsonb;
begin
  g1 := (select id from public.team_sections where name = 'خدمة العملاء');
  g2 := (select id from public.team_sections where name = 'المخزن');
  e1 := (select (x->>'id')::bigint from jsonb_array_elements(public.monitor_employees()) x where x->>'full_name' = 'أحمد علي');
  e2 := (select (x->>'id')::bigint from jsonb_array_elements(public.monitor_employees()) x where x->>'full_name' = 'منى حسن');
  assert e1 is not null and e2 is not null, 'the team is listed for the manager';
  assert (select x->>'group' from jsonb_array_elements(public.monitor_employees()) x where (x->>'id')::bigint = e1) = 'خدمة العملاء',
    'their department is their section';
  assert exists (select 1 from jsonb_array_elements(public.monitor_groups()) x where (x->>'id')::bigint = g1
                   and x->'supervisors' @> '["00000000-0000-0000-0000-0000000000e7"]'), 'sections with their supervisors';
  perform public.monitor_employee_set(e1, true, '2026-12-01', 'وقّع الموافقة');
  perform public.monitor_employee_set(e2, true);
  c := public.monitor_enroll_code_create(e1, 'pilot');
  assert c->>'code' ~ '^[A-Z2-9]{5}-[A-Z2-9]{5}$', 'code format: ' || (c->>'code');
  insert into t_ids values ('g1', g1), ('g2', g2), ('e1', e1), ('e2', e2), ('code', c->>'code'),
                           ('code2', public.monitor_enroll_code_create(e2)->>'code');
end $$;

-- authenticated users can't call the agent functions or read the schema
do $$ begin
  begin
    perform public.agent_key(gen_random_uuid());
    assert false, 'authenticated must not call agent_key';
  exception when insufficient_privilege then null;
  end;
  begin
    perform count(*) from monitor.devices;
    assert false, 'authenticated must not read monitor tables';
  exception when insufficient_privilege then null;
  end;
end $$;

-- the plain editor and the viewer: nothing
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e8', false);
do $$ begin
  begin perform public.monitor_devices(); assert false, 'plain editor must not list devices';
  exception when insufficient_privilege then null; end;
  begin perform public.monitor_enroll_code_create(null); assert false, 'plain editor must not make codes';
  exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  begin perform public.monitor_employees(); assert false, 'viewer must not list employees';
  exception when insufficient_privilege then null; end;
end $$;

-- =====================================================================
-- 2) the agent enrolls and talks to the server (as service_role, like the Edge Functions)
-- =====================================================================
reset role;
select set_config('request.jwt.claim.role', 'service_role', false), set_config('request.jwt.claim.sub', '', false);
-- service_role may call the agent functions but not read the tables; the checks below read the tables, so they run as the owner
set role service_role;
do $$ begin
  perform public.agent_key(gen_random_uuid());
  begin
    perform count(*) from monitor.devices;
    assert false, 'service_role must not read monitor tables directly';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;

do $$
declare r jsonb; d uuid; v_key text := encode(sha256('device-1'), 'base64'); code text := (select v from t_ids where k = 'code');
begin
  begin
    perform public.agent_enroll('WRONG-CODE1', v_key, '{"hostname": "PC-1"}');
    assert false, 'a wrong code must fail';
  exception when invalid_authorization_specification then null;
  end;
  begin
    perform public.agent_enroll(code, encode('short', 'base64'), '{"hostname": "PC-1"}');
    assert false, 'a short key must fail';
  exception when invalid_parameter_value then null;
  end;
  r := public.agent_enroll(lower(replace(code, '-', ' ')), v_key, '{"hostname": "PC-1", "os": "Windows 10 22H2", "agent_version": "1.0.0", "cpu": "i3-3220"}');
  d := (r->>'device_id')::uuid;
  assert (r->'config'->'settings'->>'screenshots_per_hour')::int = 6, 'config comes back: ' || r::text;
  assert (select info->>'cpu' from monitor.devices where id = d) = 'i3-3220', 'extra info kept';
  begin
    perform public.agent_enroll(code, encode(sha256('device-x'), 'base64'), '{"hostname": "PC-X"}');
    assert false, 'a code works once';
  exception when invalid_authorization_specification then null;
  end;
  assert public.agent_key(d) = v_key, 'key';
  insert into t_ids values ('d1', d);
  insert into t_ids values ('d2', public.agent_enroll((select v from t_ids where k = 'code2'), encode(sha256('device-2'), 'base64'),
                                                      '{"hostname": "PC-2", "agent_version": "1.0.0"}')->>'device_id');
end $$;

do $$
declare d uuid := (select v from t_ids where k = 'd1'); n uuid := gen_random_uuid(); r jsonb; c bigint;
begin
  -- heartbeat; the PC clock is 5 minutes fast
  r := public.agent_heartbeat(d, n, now(), '10.0.0.5',
         jsonb_build_object('agent_version', '1.0.0', 'local_time', ((extract(epoch from now()) + 300) * 1000)::bigint,
                            'config_version', 'old'));
  assert r->'commands' = '[]' and r->'update' = 'null', 'nothing waiting: ' || r::text;
  assert (select clock_skew_ms between 299000 and 301000 from monitor.devices where id = d), 'skew';
  assert (select count(*) from monitor.events where device_id = d and kind = 'clock_skew') = 1, 'clock skew logged';
  -- replay
  begin
    perform public.agent_heartbeat(d, n, now(), null, '{}');
    assert false, 'the same nonce twice must fail';
  exception when invalid_authorization_specification then null;
  end;
  -- stale time
  begin
    perform public.agent_heartbeat(d, gen_random_uuid(), now() - interval '20 minutes', null, '{}');
    assert false, 'an old timestamp must fail';
  exception when datetime_field_overflow then null;
  end;
  assert public.agent_config(d, gen_random_uuid(), now())->>'version' = r->>'config_version', 'same config version';
end $$;

-- ingest: minutes, events, a duplicate batch, a minute from a second Windows account
do $$
declare d uuid := (select v from t_ids where k = 'd1'); b uuid := gen_random_uuid(); r jsonb;
        m0 timestamptz := date_trunc('minute', now()) - interval '10 minutes';
begin
  r := public.agent_ingest(d, gen_random_uuid(), now(), b, jsonb_build_object(
         'minutes', jsonb_build_array(
            jsonb_build_object('t', m0, 'sid', 'S-1-5-21-1', 'user', 'PC-1\ahmed', 'm', 40, 'k', 120, 'mi', 0, 'ki', 0, 'a', 55,
                               'app', 'chrome.exe', 'title', 'Noon Seller'),
            jsonb_build_object('t', m0 + interval '1 minute', 'sid', 'S-1-5-21-1', 'm', 900, 'k', 0, 'mi', 900, 'ki', 0, 'a', 60,
                               'app', 'excel.exe'),
            jsonb_build_object('t', m0 + interval '2 minute 20 seconds', 'sid', 'S-1-5-21-2', 'user', 'PC-1\guest', 'a', 10),
            jsonb_build_object('t', now() - interval '60 days', 'sid', 'S-1-5-21-1', 'a', 10),     -- too old
            jsonb_build_object('t', 'garbage', 'a', 10)),                                        -- no time
         'events', jsonb_build_array(jsonb_build_object('t', m0, 'kind', 'logon', 'data', jsonb_build_object('sid', 'S-1-5-21-1')),
                                     jsonb_build_object('t', m0, 'kind', 'Bad Kind'))));
  assert r = '{"duplicate": false, "minutes": 3, "events": 1, "rejected": 3}', 'ingest result: ' || r::text;
  assert (select employee_id from monitor.activity_minutes where device_id = d and minute = m0) = (select v::bigint from t_ids where k = 'e1'),
    'the minute belongs to the device''s employee';
  assert (select mouse_injected from monitor.activity_minutes where device_id = d and minute = m0 + interval '1 minute') = 900, 'injected';
  assert exists (select 1 from monitor.activity_minutes where device_id = d and minute = m0 + interval '2 minute'), 'truncated to the minute';
  assert (select count(*) from monitor.device_users where device_id = d) = 2, 'two Windows accounts';

  r := public.agent_ingest(d, gen_random_uuid(), now(), b, '{"minutes": [], "events": []}');
  assert (r->>'duplicate')::boolean, 'the same batch twice is ignored';
end $$;

-- screenshots: step 1 → path, a retry → same path, step 2 → stored
do $$
declare d uuid := (select v from t_ids where k = 'd1'); d2 uuid := (select v from t_ids where k = 'd2'); s uuid := gen_random_uuid(); r jsonb;
begin
  r := public.agent_screenshot(d, gen_random_uuid(), now(),
         jsonb_build_object('id', s, 'taken_at', now(), 'sid', 'S-1-5-21-1', 'bytes', 95000, 'width', 1280, 'height', 720,
                            'phash', '-1234567890123', 'is_black', false));
  assert r->>'path' like d::text || '/____/__/__/' || s::text || '.webp' and not (r->>'stored')::boolean, 'path: ' || r::text;
  assert public.agent_screenshot(d, gen_random_uuid(), now(), jsonb_build_object('id', s, 'taken_at', now(), 'bytes', 95000))->>'path' = r->>'path',
    'a retry gets the same path';
  begin
    perform public.agent_screenshot(d2, gen_random_uuid(), now(), jsonb_build_object('id', s, 'taken_at', now(), 'bytes', 1));
    assert false, 'another device can''t take the id';
  exception when unique_violation then null;
  end;
  perform public.agent_screenshot_stored(d, s);
  assert (select stored from monitor.screenshots where id = s), 'stored';
end $$;

-- =====================================================================
-- 3) scope: the supervisor sees only their group's devices; mapping a Windows account moves its minutes
-- =====================================================================
reset role;
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e7', false);
set role authenticated;
do $$ declare j jsonb := public.monitor_devices(); begin
  assert jsonb_array_length(j) = 1 and j->0->>'hostname' = 'PC-1', 'supervisor sees only PC-1: ' || j::text;
  assert j->0->>'last_ip' is null, 'only managers see the IP';
  assert jsonb_array_length(public.monitor_employees()) = 1, 'and only their employee';
  begin perform public.monitor_command((j->0->>'id')::uuid, 'screenshot_now'); assert false, 'supervisor can''t send commands';
  exception when insufficient_privilege then null; end;
end $$;

reset role;  -- the admin's calls; the checks read the tables
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$
declare d uuid := (select v from t_ids where k = 'd1'); e2 bigint := (select v from t_ids where k = 'e2'); r jsonb; c bigint;
begin
  assert jsonb_array_length(public.monitor_devices()) = 2, 'admin sees both';
  perform public.monitor_device_user_set(d, 'S-1-5-21-2', e2);
  assert (select employee_id from monitor.activity_minutes where device_id = d and win_sid = 'S-1-5-21-2') = e2,
    'the guest account''s minutes now belong to e2';

  -- policy: an employee override on the company's; unknown keys, bad values and the old department level refused
  perform public.monitor_policy_set('employee', (select v::bigint from t_ids where k = 'e1'), '{"screenshots_per_hour": 10, "screenshot_blur": true}');
  r := public.monitor_policies((select v::bigint from t_ids where k = 'e1'))->'effective';
  assert (r->>'screenshots_per_hour')::int = 10 and (r->>'screenshot_blur')::boolean and r->>'work_start' = '09:00', 'merged: ' || r::text;
  begin perform public.monitor_policy_set('group', 1, '{"screenshots_per_hour": 10}'); assert false, 'no department level any more';
  exception when invalid_parameter_value then null; end;
  begin perform public.monitor_policy_set('employee', (select v::bigint from t_ids where k = 'e2'), '{"keylogger": true}'); assert false, 'unknown key';
  exception when invalid_parameter_value then null; end;
  begin perform public.monitor_policy_set('employee', (select v::bigint from t_ids where k = 'e2'), '{"screenshots_per_hour": 500}'); assert false, 'out of range';
  exception when invalid_parameter_value then null; end;
  begin perform public.monitor_policy_set('employee', (select v::bigint from t_ids where k = 'e2'), '{"work_start": "18:00", "work_end": "10:00"}');
    assert false, 'a shift must start before it ends';
  exception when invalid_parameter_value then null; end;
  begin perform public.monitor_policy_set('company', null, '{"screenshots_per_hour": 4}'); assert false, 'company must be complete';
  exception when invalid_parameter_value then null; end;

  -- a command
  c := public.monitor_command(d, 'screenshot_now');
  insert into t_ids values ('cmd', c);

  -- releases: 1.1.0 pilot → only the pilot device (d1 enrolled with a pilot code)
  perform public.monitor_release_publish('1.1.0', 'https://example.test/raqeeb-1.1.0.msi', repeat('ab', 32), 4000000, 'sig');
end $$;

reset role;
select set_config('request.jwt.claim.role', 'service_role', false), set_config('request.jwt.claim.sub', '', false);
do $$
declare d uuid := (select v from t_ids where k = 'd1'); d2 uuid := (select v from t_ids where k = 'd2'); r jsonb;
begin
  r := public.agent_heartbeat(d, gen_random_uuid(), now(), null, '{"agent_version": "1.0.0"}');
  assert r->'update'->>'version' = '1.1.0', 'pilot device gets 1.1.0: ' || r::text;
  assert jsonb_array_length(r->'commands') = 1 and r->'commands'->0->>'kind' = 'screenshot_now', 'command delivered';
  r := public.agent_heartbeat(d, gen_random_uuid(), now(), null,
         jsonb_build_object('agent_version', '1.1.0', 'done_commands', jsonb_build_array(jsonb_build_object('id', (r->'commands'->0->>'id')::bigint, 'ok', true))));
  assert r->'commands' = '[]' and r->'update' = 'null', 'delivered once; on 1.1.0 nothing newer: ' || r::text;
  assert (select ok from monitor.commands where id = (select v::bigint from t_ids where k = 'cmd')), 'command done';
  assert public.agent_update(d2, gen_random_uuid(), now()) is null, 'stable device does not get a pilot release';
end $$;

reset role;
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$ begin
  perform public.monitor_release_set('1.1.0', 'stable', 100, false);
end $$;
reset role;
select set_config('request.jwt.claim.role', 'service_role', false), set_config('request.jwt.claim.sub', '', false);
do $$
declare d2 uuid := (select v from t_ids where k = 'd2');
begin
  assert public.agent_update(d2, gen_random_uuid(), now())->>'version' = '1.1.0', 'stable now';
end $$;

-- revoke → the device is locked out
reset role;
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$ begin
  perform public.monitor_device_set((select v::uuid from t_ids where k = 'd2'), (select v::bigint from t_ids where k = 'e2'), 'stable', 'revoked');
end $$;
reset role;
do $$
declare d2 uuid := (select v from t_ids where k = 'd2');
begin
  assert public.agent_key(d2) is null, 'revoked: no key';
  begin
    perform public.agent_heartbeat(d2, gen_random_uuid(), now(), null, '{}');
    assert false, 'revoked device';
  exception when invalid_authorization_specification then null;
  end;
  -- the audit log is append-only, and recorded what happened
  assert (select count(*) from monitor.audit_log where action in ('device_enrolled', 'device_set', 'policy_set', 'release_published')) >= 5,
    'audit entries';
  begin
    update monitor.audit_log set action = 'x';
    assert false, 'audit log must be append-only';
  exception when insufficient_privilege then null;
  end;
end $$;

select set_config('request.jwt.claim.role', '', false), set_config('request.jwt.claim.sub', '', false);
\echo 'monitor core tests passed'
