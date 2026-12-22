-- Tests for 0114: HR's holidays and leaves shown in monitoring. كريم (profile ab09): a leave tomorrow; a holiday in 3 days.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
select set_config('request.jwt.claim.role', 'service_role', false), set_config('request.jwt.claim.sub', '', false);

do $$
declare k bigint := (select id from monitor.employees where profile_id = '00000000-0000-0000-0000-00000000ab09');
        t date := (now() at time zone 'Africa/Cairo')::date;
        he uuid; j jsonb; l jsonb; rid uuid;
begin
  select id into he from public.hr_employees where profile_id = '00000000-0000-0000-0000-00000000ab09';
  if he is null then
    insert into public.hr_employees (profile_id, code, full_name) values ('00000000-0000-0000-0000-00000000ab09', 'T-AB09', 'كريم اختبار') returning id into he;
  end if;
  insert into public.hr_requests (employee_id, type, start_date, end_date, status) values (he, 'annual', t + 1, t + 2, 'approved') returning id into rid;
  insert into public.hr_holidays (day, name) values (t + 3, 'عيد اختبار') on conflict (day) do update set name = excluded.name;

  j := public.monitor_days_off(t, t + 7);
  assert exists (select 1 from jsonb_array_elements(j->'holidays') h where h->>'name' = 'عيد اختبار'), 'holiday: ' || j::text;
  assert exists (select 1 from jsonb_array_elements(j->'leaves') x where (x->>'employee_id')::bigint = k and x->>'label' = 'إجازة سنوية'
                   and (x->>'days')::int = 2 and x->>'status' = 'approved'), 'leave: ' || j::text;
  assert jsonb_array_length(public.monitor_days_off(t - 30, t - 20)->'leaves') = 0 or not exists (
           select 1 from jsonb_array_elements(public.monitor_days_off(t - 30, t - 20)->'leaves') x where x->>'from' = (t + 1)::text), 'outside the range';
  begin perform public.monitor_days_off(t, t + 200); assert false, 'too long';
  exception when invalid_parameter_value then null; end;

  -- the morning e-mail of tomorrow's report day (p_day = today): he is off tomorrow → «في إجازة النهارده» is about p_day + 1
  l := app_private.monitor_day_lines('00000000-0000-0000-0000-0000000000a1', t);
  assert exists (select 1 from jsonb_array_elements_text(l) x where x like 'في إجازة النهارده: %إجازة سنوية%'), 'on leave line: ' || l::text;
  assert exists (select 1 from jsonb_array_elements_text(l) x where x like 'إجازة رسمية جاية: عيد اختبار%'), 'holiday line: ' || l::text;

  delete from public.hr_requests where id = rid;
  delete from public.hr_holidays where day = t + 3 and name = 'عيد اختبار';
end $$;
select set_config('request.jwt.claim.role', '', false);
select '19zzzzzzzzzzzzzzz days off: ok';
