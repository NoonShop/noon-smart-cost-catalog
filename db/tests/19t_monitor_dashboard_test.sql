-- Tests for 0076: «رقيب» dashboard reads — minute states, the day, attendance, apps, screenshots, scope, audit.
-- Runs after 19s (its sections, employees and the supervisor e7 who follows «خدمة العملاء»).
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;

-- one more employee in the supervised group with a PC, and a day of minutes on Monday 2026-01-05 (Cairo = UTC+2)
do $$
declare e bigint; d uuid := '00000000-0000-0000-0000-00000000d076';
        t0 timestamptz := '2026-01-05 09:30:00+02'; i int;
begin
  insert into auth.users (id, email) values ('00000000-0000-0000-0000-00000000ab06', 'sara@test');
  update public.profiles set full_name = 'سارة يوسف', role = 'editor', active = true where id = '00000000-0000-0000-0000-00000000ab06';
  insert into public.team_section_members (section_id, user_id, role)
  select id, '00000000-0000-0000-0000-00000000ab06', 'employee' from public.team_sections where name = 'خدمة العملاء';
  update monitor.employees set code = 'E-76' where profile_id = '00000000-0000-0000-0000-00000000ab06' returning id into e;
  insert into monitor.devices (id, employee_id, hostname, public_key, last_seen_at)
  values (d, e, 'PC-76', decode(md5('raqeeb-76') || md5('raqeeb-76b'), 'hex'), now());

  -- 09:30–09:39 real work in Excel (50 s of input a minute)
  for i in 0..9 loop
    insert into monitor.activity_minutes (device_id, minute, employee_id, mouse, keys, active_seconds, app, title)
    values (d, t0 + make_interval(mins => i), e, 20, 30, 50, 'EXCEL.EXE', 'تقرير المبيعات.xlsx');
  end loop;
  -- 09:40–09:44 no input: two minutes still count as reading (idle after 180 s), then three idle
  for i in 10..14 loop
    insert into monitor.activity_minutes (device_id, minute, employee_id, app, title)
    values (d, t0 + make_interval(mins => i), e, 'chrome.exe', 'YouTube');
  end loop;
  -- 09:45–09:47 only injected input: a mouse jiggler
  for i in 15..17 loop
    insert into monitor.activity_minutes (device_id, minute, employee_id, mouse_injected, active_seconds, app)
    values (d, t0 + make_interval(mins => i), e, 30, 60, 'explorer.exe');
  end loop;
  -- 09:48–09:49 locked
  for i in 18..19 loop
    insert into monitor.activity_minutes (device_id, minute, employee_id, locked) values (d, t0 + make_interval(mins => i), e, true);
  end loop;

  insert into monitor.events (device_id, at, kind, data) values (d, t0 + interval '16 minutes', 'injected_input', '{"count": 30}');
  -- two stored screenshots of the same picture and one that never reached storage
  insert into monitor.screenshots (id, device_id, employee_id, taken_at, path, bytes, width, height, phash, stored) values
    ('00000000-0000-0000-0000-000000005a01', d, e, t0 + interval '3 minutes 10 seconds', 'x/1.webp', 1000, 1280, 720, 42, true),
    ('00000000-0000-0000-0000-000000005a02', d, e, t0 + interval '16 minutes', 'x/2.webp', 1000, 1280, 720, 42, true),
    ('00000000-0000-0000-0000-000000005a03', d, e, t0 + interval '17 minutes', 'x/3.webp', 1000, 1280, 720, 7, false);
end $$;

-- the minute rule itself
do $$
declare e bigint := (select id from monitor.employees where code = 'E-76'); s text;
begin
  select string_agg(left(state, 1), '' order by minute) into s
    from app_private.monitor_minutes(e, '2026-01-05 09:00+02', '2026-01-05 10:00+02');
  assert s = 'aaaaaaaaaaaaiiisssll', 'minute states: ' || s;
end $$;

-- =====================================================================
-- the admin sees everything
-- =====================================================================
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;

do $$
declare e bigint; j jsonb; sm jsonb; a jsonb; row jsonb;
begin
  select (x->>'id')::bigint into e from jsonb_array_elements(public.monitor_live()) x where x->>'name' = 'سارة يوسف';
  assert e is not null, 'live lists the new employee';

  j := public.monitor_day(e, '2026-01-05');
  sm := j->'summary';
  assert (sm->>'work')::int = 12 and (sm->>'idle')::int = 3 and (sm->>'suspicious')::int = 3 and (sm->>'locked')::int = 2,
    'day summary: ' || sm::text;
  assert (sm->>'online')::int = 20, 'online minutes';
  assert (sm->>'activity')::int = 69, 'activity % = 500 s / 720 s: ' || (sm->>'activity');
  assert (sm->>'first')::timestamptz = '2026-01-05 09:30+02', 'first minute';
  assert jsonb_array_length(j->'minutes') = 20, 'minutes';
  assert j->'apps'->0->>'app' = 'EXCEL.EXE' and (j->'apps'->0->>'minutes')::int = 10, 'top app: ' || (j->'apps')::text;
  assert jsonb_array_length(j->'events') = 1, 'events';
  assert jsonb_array_length(j->'screenshots') = 2, 'only stored screenshots: ' || (j->'screenshots')::text;
  assert (j->'shift'->>'work_day')::boolean, 'Monday is a work day';

  -- a day with nothing
  assert jsonb_array_length(public.monitor_day(e, '2026-01-04')->'minutes') = 0, 'empty day';

  -- attendance: Mon worked (30 min late), Tue absent, Fri off
  a := public.monitor_attendance('2026-01-05', '2026-01-09');
  select x into row from jsonb_array_elements(a) x where (x->>'employee_id')::bigint = e and x->>'day' = '2026-01-05';
  assert (row->>'late')::int = 30 and not (row->>'absent')::boolean and (row->>'work')::int = 12, 'monday: ' || row::text;
  select x into row from jsonb_array_elements(a) x where (x->>'employee_id')::bigint = e and x->>'day' = '2026-01-06';
  assert (row->>'absent')::boolean and row->>'late' is null, 'tuesday absent: ' || row::text;
  select x into row from jsonb_array_elements(a) x where (x->>'employee_id')::bigint = e and x->>'day' = '2026-01-09';
  assert not (row->>'work_day')::boolean and not (row->>'absent')::boolean, 'friday off: ' || row::text;
  assert (select count(*) from jsonb_array_elements(a) x where (x->>'employee_id')::bigint = e) = 5, 'five days';
  begin
    perform public.monitor_attendance('2026-01-01', '2026-06-01');
    assert false, 'more than 62 days';
  exception when invalid_parameter_value then null;
  end;

  -- apps: only work minutes
  a := public.monitor_apps('2026-01-05', '2026-01-05', e);
  assert a->0->>'app' = 'EXCEL.EXE' and (a->0->>'minutes')::int = 10, 'apps: ' || a::text;
  assert (select (x->>'minutes')::int from jsonb_array_elements(a) x where x->>'app' = 'chrome.exe') = 2, 'chrome reading minutes';
  assert not exists (select 1 from jsonb_array_elements(a) x where x->>'app' = 'explorer.exe'), 'jiggler minutes are not work';

  -- screenshots: the second is the same picture as the first
  a := public.monitor_screenshots(e, '2026-01-05');
  assert jsonb_array_length(a) = 2, 'two screenshots';
  assert (a->0->>'same_as_before')::boolean and not (a->1->>'same_as_before')::boolean, 'same picture: ' || a::text;
  assert a->0->>'state' = 'suspicious' and a->1->>'app' = 'EXCEL.EXE', 'screenshot minute: ' || a::text;

  -- opening one: thumbnail is not audited, full size is
  assert public.monitor_shot_open('00000000-0000-0000-0000-000000005a01') = 'x/1.webp', 'path';
  assert public.monitor_shot_open('00000000-0000-0000-0000-000000005a01', true) = 'x/1.webp', 'path (full)';
  begin
    perform public.monitor_shot_open('00000000-0000-0000-0000-000000005a03');
    assert false, 'not stored = not there';
  exception when no_data_found then null;
  end;

  j := public.monitor_device_detail('00000000-0000-0000-0000-00000000d076');
  assert j->'device'->>'hostname' = 'PC-76' and not (j->'device' ? 'public_key'), 'device detail';
  assert jsonb_array_length(j->'events') = 1, 'device events';

  assert jsonb_array_length(public.monitor_audit()) > 0, 'audit list';
  assert public.monitor_audit()->0->>'action' = 'screenshot_viewed', 'latest audit: full view';
  assert jsonb_array_length(public.monitor_people()) > 0, 'people';
  assert jsonb_array_length(public.monitor_enroll_codes()) >= 2, 'enroll codes';
end $$;

reset role;
do $$ begin
  assert (select count(*) from monitor.audit_log where action = 'screenshot_viewed') = 1, 'one full view audited';
end $$;

-- =====================================================================
-- the supervisor: their group only, no screenshots, no audit
-- =====================================================================
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e7', false);
set role authenticated;
do $$
declare e bigint := null; other bigint; j jsonb;
begin
  assert not exists (select 1 from jsonb_array_elements(public.monitor_live()) x where x->>'name' = 'منى حسن'),
    'supervisor sees only their group';
  select (x->>'id')::bigint into e from jsonb_array_elements(public.monitor_live()) x where x->>'name' = 'سارة يوسف';
  assert e is not null, 'supervisor sees their employee';
  j := public.monitor_day(e, '2026-01-05');
  assert j->'screenshots' = 'null'::jsonb or j->'screenshots' is null, 'no screenshots without the permission';
  assert (j->'summary'->>'work')::int = 12, 'supervisor day';
  assert (select count(*) from jsonb_array_elements(public.monitor_attendance('2026-01-05', '2026-01-05')) x
           where x->>'name' = 'منى حسن') = 0, 'attendance in scope';
  begin perform public.monitor_screenshots(e, '2026-01-05'); assert false, 'screenshots need the permission';
  exception when insufficient_privilege then null; end;
  begin perform public.monitor_shot_open('00000000-0000-0000-0000-000000005a01'); assert false, 'shot needs the permission';
  exception when insufficient_privilege then null; end;
  begin perform public.monitor_audit(); assert false, 'audit is for managers';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
select set_config('t.other', (select id from monitor.employees where full_name = 'منى حسن')::text, false);
set role authenticated;
do $$ begin
  begin perform public.monitor_day(current_setting('t.other')::bigint, '2026-01-05'); assert false, 'another group''s day';
  exception when insufficient_privilege then null; end;
end $$;

-- with monitor_screenshots too: screenshots of their own group only
reset role;
update public.profiles set permissions = array['monitor_view_group', 'monitor_screenshots'] where email = 'supervisor@test';
set role authenticated;
do $$ declare e bigint := (select (x->>'id')::bigint from jsonb_array_elements(public.monitor_live()) x where x->>'name' = 'سارة يوسف');
begin
  assert jsonb_array_length(public.monitor_screenshots(null, '2026-01-05')) = 2, 'own group screenshots';
  assert jsonb_array_length(public.monitor_day(e, '2026-01-05')->'screenshots') = 2, 'day screenshots';
end $$;
reset role;
update public.profiles set permissions = array['monitor_view_group'] where email = 'supervisor@test';

-- the viewer: nothing
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
set role authenticated;
do $$ begin
  begin perform public.monitor_live(); assert false, 'viewer must not see live';
  exception when insufficient_privilege then null; end;
  begin perform public.monitor_attendance('2026-01-05', '2026-01-05'); assert false, 'viewer must not see attendance';
  exception when insufficient_privilege then null; end;
end $$;

reset role;
select set_config('request.jwt.claim.role', '', false), set_config('request.jwt.claim.sub', '', false);
\echo 'monitor dashboard tests passed'
