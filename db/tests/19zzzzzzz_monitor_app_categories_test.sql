-- Tests for 0101: which programs and sites count as work. كريم (PC-K) on Tuesday 2026-01-20.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;

do $$
declare k bigint := (select id from monitor.employees where profile_id = '00000000-0000-0000-0000-00000000ab09');
        dev uuid := '00000000-0000-0000-0000-00000000d0a9';
begin
  update monitor.devices set status = 'active', employee_id = k where id = dev;
  -- 30 min Excel, 20 min Chrome on Noon Seller, 10 min Chrome on YouTube, 5 min Notepad
  insert into monitor.activity_minutes (device_id, minute, employee_id, mouse, keys, active_seconds, app, title)
  select dev, '2026-01-20 09:00+02'::timestamptz + i * interval '1 minute', k, 20, 30, 60,
         case when i < 30 then 'EXCEL.EXE' when i < 60 then 'chrome.exe' else 'notepad.exe' end,
         case when i < 30 then 'المخزون.xlsx' when i < 50 then 'Noon Seller Center — Orders'
              when i < 60 then 'cats - YouTube - Google Chrome' else 'notes.txt' end
    from generate_series(0, 64) i;

  assert app_private.monitor_app_kind('EXCEL.EXE', 'x') = 'productive', 'the program';
  assert app_private.monitor_app_kind('chrome.exe', 'Funny - YouTube') = 'unproductive', 'a title word';
  assert app_private.monitor_app_kind('EXCEL.EXE', 'youtube links.xlsx') = 'unproductive', 'a title word wins over the program';
  assert app_private.monitor_app_kind(null, null) = 'neutral', 'nothing known';
end $$;

-- a manager
select set_config('test.k', (select id from monitor.employees where profile_id = '00000000-0000-0000-0000-00000000ab09')::text, false);
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare k bigint := current_setting('test.k')::bigint;
        p jsonb; a jsonb;
begin
  p := public.monitor_productivity('2026-01-20', '2026-01-20', k)->0;
  assert (p->>'active')::int = 65 and (p->>'productive')::int = 50 and (p->>'unproductive')::int = 10
     and (p->>'neutral')::int = 5 and (p->>'pct')::int = 77, 'his day: ' || coalesce(p::text, 'null');
  a := (select x from jsonb_array_elements(public.monitor_apps('2026-01-20', '2026-01-20', k)) x where x->>'app' = 'chrome.exe');
  assert (a->>'minutes')::int = 30 and (a->>'productive')::int = 20 and (a->>'unproductive')::int = 10
     and (a->>'employees')::int = 1 and a->>'app_kind' is null, 'chrome split: ' || coalesce(a::text, 'null');

  -- 0102: the same split in the report
  p := public.monitor_report('2026-01-20', '2026-01-20', null, k)->'employees'->0->'kinds';
  assert p = '{"productive": 50, "unproductive": 10, "neutral": 5}', 'report kinds: ' || coalesce(p::text, 'null');
  assert public.monitor_report('2026-01-20', '2026-01-20')->'employees'->0 ? 'kinds', 'team report too';

  perform public.monitor_app_category_set('app', '  NOTEPAD.EXE ', 'productive');
  assert (public.monitor_productivity('2026-01-20', '2026-01-20', k)->0->>'productive')::int = 55, 'notepad now counts';
  assert exists (select 1 from jsonb_array_elements(public.monitor_app_categories()) x
                  where x->>'pattern' = 'notepad.exe' and x->>'kind' = 'productive'), 'kept lower-case';
  perform public.monitor_app_category_set('app', 'notepad.exe', null);
  assert not exists (select 1 from jsonb_array_elements(public.monitor_app_categories()) x where x->>'pattern' = 'notepad.exe'), 'removed';
  begin perform public.monitor_app_category_set('site', 'x.com', 'productive'); assert false, 'bad match';
  exception when invalid_parameter_value then null; end;
  begin perform public.monitor_app_category_set('title', 'a', 'productive'); assert false, 'too short';
  exception when invalid_parameter_value then null; end;
  begin perform public.monitor_app_category_set('title', 'reddit', 'fun'); assert false, 'bad kind';
  exception when invalid_parameter_value then null; end;
  begin perform public.monitor_productivity('2026-01-01', '2026-04-01'); assert false, 'over 62 days';
  exception when invalid_parameter_value then null; end;
end $$;

-- someone who may view but not manage
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e7', false);
do $$ begin
  assert jsonb_array_length(public.monitor_app_categories()) >= 9, 'may read the list';
  begin perform public.monitor_app_category_set('title', 'reddit', 'unproductive'); assert false, 'only managers';
  exception when insufficient_privilege then null; end;
end $$;
-- an ordinary employee sees nothing
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000ab06', false);
do $$ begin
  begin perform public.monitor_productivity('2026-01-20', '2026-01-20'); assert false, 'not for employees';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
select set_config('request.jwt.claim.role', '', false), set_config('request.jwt.claim.sub', '', false);
delete from monitor.activity_minutes where device_id = '00000000-0000-0000-0000-00000000d0a9'
   and minute >= '2026-01-20' and minute < '2026-01-21';
select (select action from monitor.audit_log order by id desc limit 1) = 'app_category_set';
select '19zzzzzzz app categories: ok';
