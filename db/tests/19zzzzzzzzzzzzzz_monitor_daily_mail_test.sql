-- Tests for 0112: «متابعة الأجهزة — امبارح» in the morning e-mail. كريم (PC-K), 40 minutes yesterday.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
select set_config('request.jwt.claim.role', '', false), set_config('request.jwt.claim.sub', '', false);

do $$
declare k bigint := (select id from monitor.employees where profile_id = '00000000-0000-0000-0000-00000000ab09');
        dev uuid := '00000000-0000-0000-0000-00000000d0a9';
        y date := (now() at time zone 'Africa/Cairo')::date - 1;
        t0 timestamptz := app_private.monitor_day_start((now() at time zone 'Africa/Cairo')::date - 1) + interval '9 hours';
        l jsonb; j jsonb; s jsonb;
begin
  update monitor.devices set status = 'active', employee_id = k where id = dev;
  insert into monitor.activity_minutes (device_id, minute, employee_id, mouse, keys, active_seconds, app, title)
  select dev, t0 + i * interval '1 minute', k, 20, 30, 60, case when i < 30 then 'EXCEL.EXE' else 'chrome.exe' end,
         case when i < 30 then 'x.xlsx' else 'YouTube' end
    from generate_series(0, 39) i
  on conflict do nothing;

  l := app_private.monitor_day_lines('00000000-0000-0000-0000-0000000000a1', y);
  assert exists (select 1 from jsonb_array_elements_text(l) x where x like 'متوسط الشغل على الجهاز %، نشاط %'), 'work line: ' || l::text;
  assert jsonb_array_length(app_private.monitor_day_lines('00000000-0000-0000-0000-0000000000a1', y - 400)) = 0
      or exists (select 1 from jsonb_array_elements_text(app_private.monitor_day_lines('00000000-0000-0000-0000-0000000000a1', y - 400)) x where x like 'حضر 0 من %'),
         'a year ago: nobody';

  -- the manager's morning e-mail has the section, after the store
  j := public.notify_digest();
  select e->'sections' into s from jsonb_array_elements(j) e where e->>'user' = '00000000-0000-0000-0000-0000000000a1';
  assert s is not null and exists (select 1 from jsonb_array_elements(s) x where x->>'title' = 'متابعة الأجهزة — امبارح'
                                     and x->>'link' = format('monitor/attendance?from=%s&to=%s', y, y)), 'in the digest: ' || coalesce(s::text, 'none');
  assert s->0->>'title' = 'المتجر', 'the store stays first';
  -- muted: gone
  insert into public.notify_mutes (user_id, code) values ('00000000-0000-0000-0000-0000000000a1', 'monitor_daily');
  assert not exists (select 1 from jsonb_array_elements(public.notify_digest()) e, jsonb_array_elements(e->'sections') x
                      where e->>'user' = '00000000-0000-0000-0000-0000000000a1' and x->>'title' = 'متابعة الأجهزة — امبارح'), 'muted';
  delete from public.notify_mutes where user_id = '00000000-0000-0000-0000-0000000000a1' and code = 'monitor_daily';
  -- the timing can only be the summary
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', true);
  begin perform public.notify_type_save('monitor_daily', 'instant', null, null); assert false, 'instant refused';
  exception when invalid_parameter_value then null; end;
  perform set_config('request.jwt.claim.role', '', true);
  perform set_config('request.jwt.claim.sub', '', true);

  delete from monitor.activity_minutes where device_id = dev and minute >= t0 and minute < t0 + interval '40 minutes';
end $$;
select '19zzzzzzzzzzzzzz daily mail: ok';
