-- Tests for 0108: overtime. كريم (PC-K), Friday 2026-01-23 and Monday 2026-01-26.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
select set_config('request.jwt.claim.role', 'service_role', false), set_config('request.jwt.claim.sub', '', false);

do $$
declare k bigint := (select id from monitor.employees where profile_id = '00000000-0000-0000-0000-00000000ab09');
        dev uuid := '00000000-0000-0000-0000-00000000d0a9'; pol jsonb; o jsonb;
begin
  update monitor.devices set status = 'active', employee_id = k where id = dev;
  pol := app_private.monitor_policy_for(k);
  assert app_private.monitor_work_day(k, '2026-01-26', pol) and not app_private.monitor_work_day(k, '2026-01-23', pol), 'Monday on, Friday off';
  insert into monitor.activity_minutes (device_id, minute, employee_id, mouse, keys, active_seconds)
  select dev, m, k, 20, 30, 60 from (
    select generate_series(('2026-01-26 ' || (pol->>'work_start'))::timestamp at time zone 'Africa/Cairo' - interval '30 minutes',
                           ('2026-01-26 ' || (pol->>'work_start'))::timestamp at time zone 'Africa/Cairo' + interval '9 minutes', interval '1 minute')
    union all
    select generate_series(('2026-01-26 ' || (pol->>'work_end'))::timestamp at time zone 'Africa/Cairo',
                           ('2026-01-26 ' || (pol->>'work_end'))::timestamp at time zone 'Africa/Cairo' + interval '44 minutes', interval '1 minute')
    union all
    select generate_series('2026-01-23 11:00+02'::timestamptz, '2026-01-23 11:19+02', interval '1 minute')) x(m);

  o := (select x from jsonb_array_elements(public.monitor_overtime('2026-01-22', '2026-01-27')) x
         where (x->>'employee_id')::bigint = k and x->>'day' = '2026-01-26');
  assert (o->>'before')::int = 30 and (o->>'after')::int = 45 and (o->>'off_day')::int = 0, 'Monday: ' || coalesce(o::text, 'null');
  o := (select x from jsonb_array_elements(public.monitor_overtime('2026-01-22', '2026-01-27')) x
         where (x->>'employee_id')::bigint = k and x->>'day' = '2026-01-23');
  assert (o->>'off_day')::int = 20 and (o->>'before')::int = 0, 'Friday: ' || coalesce(o::text, 'null');
  assert not exists (select 1 from jsonb_array_elements(public.monitor_overtime('2026-01-22', '2026-01-27')) x
                      where (x->>'employee_id')::bigint = k and x->>'day' = '2026-01-24'), 'no work, no row';
  begin perform public.monitor_overtime('2026-01-01', '2026-04-01'); assert false, 'over 62 days';
  exception when invalid_parameter_value then null; end;

  delete from monitor.activity_minutes where device_id = dev and minute >= '2026-01-23' and minute < '2026-01-27';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000ab06', false), set_config('request.jwt.claim.role', 'authenticated', false);
set role authenticated;
do $$ begin
  begin perform public.monitor_overtime('2026-01-22', '2026-01-27'); assert false, 'not for employees';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
select set_config('request.jwt.claim.role', '', false), set_config('request.jwt.claim.sub', '', false);
select '19zzzzzzzzzzzz overtime: ok';
