-- Tests for 0117: hour by hour. كريم (PC-K): 40 minutes yesterday from 10:00, 10 of them with no hand.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
select set_config('request.jwt.claim.role', 'service_role', false), set_config('request.jwt.claim.sub', '', false);

do $$
declare k bigint := (select id from monitor.employees where profile_id = '00000000-0000-0000-0000-00000000ab09');
        dev uuid := '00000000-0000-0000-0000-00000000d0a9';
        y date := (now() at time zone 'Africa/Cairo')::date - 1;
        t0 timestamptz := app_private.monitor_day_start((now() at time zone 'Africa/Cairo')::date - 1) + interval '10 hours';
        j jsonb; r jsonb;
begin
  update monitor.devices set status = 'active', employee_id = k where id = dev;
  delete from monitor.activity_minutes where device_id = dev and minute >= t0 and minute < t0 + interval '1 hour';
  insert into monitor.activity_minutes (device_id, minute, employee_id, mouse, keys, active_seconds, app, title)
  select dev, t0 + i * interval '1 minute', k, case when i < 30 then 20 else 0 end, case when i < 30 then 30 else 0 end, 60, 'EXCEL.EXE', 'x.xlsx'
    from generate_series(0, 39) i;
  j := public.monitor_hours(y, y, null, k);
  select x into r from jsonb_array_elements(j) x where (x->>'hour')::int = 10;
  assert (r->>'dow')::int = extract(dow from y)::int and (r->>'active')::int = 30 and (r->>'online')::int = 40 and (r->>'days')::int = 1, 'ten o''clock: ' || coalesce(r::text, j::text);
  begin perform public.monitor_hours(y - 200, y); assert false, 'too long';
  exception when invalid_parameter_value then null; end;
  delete from monitor.activity_minutes where device_id = dev and minute >= t0 and minute < t0 + interval '40 minutes';
end $$;
select set_config('request.jwt.claim.role', '', false);
select '19zzzzzzzzzzzzzzzzzz hours: ok';
