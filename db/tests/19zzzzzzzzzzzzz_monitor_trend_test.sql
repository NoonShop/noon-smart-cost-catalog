-- Tests for 0109: one employee's last weeks. كريم (PC-K): 40 minutes on Monday of last week.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
select set_config('request.jwt.claim.role', 'service_role', false), set_config('request.jwt.claim.sub', '', false);

do $$
declare k bigint := (select id from monitor.employees where profile_id = '00000000-0000-0000-0000-00000000ab09');
        dev uuid := '00000000-0000-0000-0000-00000000d0a9';
        v_today date := (now() at time zone 'Africa/Cairo')::date;
        v_sat date := v_today - ((extract(dow from v_today)::int + 1) % 7) - 7;   -- last week's Saturday
        t0 timestamptz := app_private.monitor_day_start(v_sat + 2) + interval '10 hours';   -- its Monday 10:00
        j jsonb; w jsonb;
begin
  update monitor.devices set status = 'active', employee_id = k where id = dev;
  insert into monitor.activity_minutes (device_id, minute, employee_id, mouse, keys, active_seconds, app, title)
  select dev, t0 + i * interval '1 minute', k, 20, 30, 60, 'EXCEL.EXE', 'x.xlsx' from generate_series(0, 39) i on conflict do nothing;

  j := public.monitor_trend(k);
  assert jsonb_array_length(j) = 8, 'eight weeks: ' || jsonb_array_length(j);
  assert (j->7->>'week')::date = v_sat + 7 and (j->0->>'week')::date = v_sat - 42, 'oldest first, this week last';
  w := j->6;
  assert (w->>'week')::date = v_sat and (w->>'work')::int >= 40 and (w->>'present')::int >= 1
     and (w->'kinds'->>'productive')::int >= 40, 'last week: ' || w::text;
  assert jsonb_array_length(public.monitor_trend(k, 3)) = 3, 'three weeks';
  -- 0110: the team, the same week includes him
  w := public.monitor_team_trend(null, 8)->6;
  assert (w->>'week')::date = v_sat and (w->>'work')::int >= 40 and (w->>'people')::int >= 1
     and (w->'kinds'->>'productive')::int >= 40, 'team last week: ' || w::text;
  assert jsonb_array_length(public.monitor_team_trend(null, 2)) = 2, 'two weeks';
  begin perform public.monitor_trend(k, 40); assert false, 'too many weeks';
  exception when invalid_parameter_value then null; end;

  delete from monitor.activity_minutes where device_id = dev and minute >= t0 and minute < t0 + interval '40 minutes';
end $$;
select set_config('request.jwt.claim.role', '', false);
select '19zzzzzzzzzzzzz trend: ok';
