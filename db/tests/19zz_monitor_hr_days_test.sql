-- Tests for 0096: the team and «رقيب» follow شؤون الموظفين's official holidays and approved leaves.
-- Runs after 19z (سارة worked on Monday 2026-01-05; the calendar is Saturday–Thursday 9–5).
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;

-- HR: Tuesday the 6th is a holiday; سارة has two days of approved sick leave, a pending one and a short permission
insert into public.hr_holidays (day, name) values ('2026-01-06', 'عيد الميلاد');
do $$
declare sara uuid := (select id from public.hr_employees where profile_id = '00000000-0000-0000-0000-00000000ab06');
begin
  assert sara is not null, 'every account is an HR employee (0092)';
  insert into public.hr_requests (employee_id, type, start_date, end_date, status) values
    (sara, 'sick', '2026-01-07', '2026-01-08', 'approved'),
    (sara, 'annual', '2026-01-10', '2026-01-10', 'pending'),
    (sara, 'late', '2026-01-05', '2026-01-05', 'approved');
end $$;

do $$ begin
  assert not app_private.work_day('2026-01-06'), 'a holiday is not a work day';
  assert app_private.work_day('2026-01-07'), 'the day after is';
  -- Monday 16:00 + 2 work hours → over the Tuesday holiday → Wednesday 10:00
  assert app_private.add_work_hours('2026-01-05 16:00+02', 2) = '2026-01-07 10:00+02',
    'deadline skips the holiday: ' || app_private.add_work_hours('2026-01-05 16:00+02', 2);
  assert app_private.work_ms('2026-01-06 09:00+02', '2026-01-06 17:00+02') = 0, 'no work time on a holiday';
  assert app_private.leave_on('00000000-0000-0000-0000-00000000ab06', '2026-01-08') = 'sick', 'approved leave';
  assert app_private.leave_on('00000000-0000-0000-0000-00000000ab06', '2026-01-10') is null, 'a pending request is not a leave';
  assert app_private.leave_on('00000000-0000-0000-0000-00000000ab06', '2026-01-05') is null, 'a late permission is not a day off';
end $$;

-- the site's calendar carries the holidays
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$ begin
  assert public.work_hours()->'holidays' @> '[{"day": "2026-01-06", "name": "عيد الميلاد"}]', 'holidays: ' || (public.work_hours()->'holidays')::text;
end $$;
reset role;

-- ---------- «رقيب»: the holiday and the leave are not absence ----------
select set_config('t.sara', (select id::text from monitor.employees where profile_id = '00000000-0000-0000-0000-00000000ab06'), false);
set role authenticated;
do $$
declare sara bigint := current_setting('t.sara')::bigint;
        j jsonb := public.monitor_report('2026-01-04', '2026-01-10', null, sara);
        s jsonb := (select x from jsonb_array_elements(j->'employees') x where (x->>'id')::bigint = sara);
        d jsonb := (select x from jsonb_array_elements(j->'detail') x where x->>'day' = '2026-01-06');
        a jsonb := public.monitor_attendance('2026-01-04', '2026-01-10');
        r jsonb;
begin
  -- + Sunday the 4th, before her first activity: «قبل المراقبة» (0113)
  assert (s->>'off_days')::int = 4, 'holiday + two days of leave + before monitoring: ' || coalesce(s::text, 'null');
  assert (select x->>'off' from jsonb_array_elements(j->'detail') x where x->>'day' = '2026-01-04') = 'قبل المراقبة', 'Sunday: before monitoring';
  assert d->>'off' = 'إجازة رسمية: عيد الميلاد' and not (d->>'work_day')::boolean, 'Tuesday: ' || coalesce(d::text, 'null');
  d := (select x from jsonb_array_elements(j->'detail') x where x->>'day' = '2026-01-07');
  assert d->>'off' = 'إجازة مرضي' and not (d->>'work_day')::boolean, 'Wednesday: ' || coalesce(d::text, 'null');
  d := (select x from jsonb_array_elements(j->'detail') x where x->>'day' = '2026-01-05');
  assert d->>'off' is null and (d->>'work_day')::boolean, 'Monday she worked: ' || coalesce(d::text, 'null');
  r := (select x from jsonb_array_elements(a) x where (x->>'employee_id')::bigint = sara and x->>'day' = '2026-01-08');
  assert r->>'off' = 'إجازة مرضي' and not (r->>'absent')::boolean, 'attendance Thursday: ' || coalesce(r::text, 'null');
  r := (select x from jsonb_array_elements(a) x where (x->>'employee_id')::bigint <> sara and x->>'day' = '2026-01-06' limit 1);
  assert r->>'off' like 'إجازة رسمية%' and not (r->>'absent')::boolean, 'the holiday is everyone''s: ' || coalesce(r::text, 'null');
  d := public.monitor_day(sara, '2026-01-07');
  assert d->'shift'->>'off' = 'إجازة مرضي' and not (d->'shift'->>'work_day')::boolean, 'her day: ' || left(d::text, 200);
end $$;
reset role;

-- ---------- the team's «في إجازة» follows today's approved leave ----------
do $$
declare ahmed uuid := '00000000-0000-0000-0000-00000000ab01'; today date := (now() at time zone 'Africa/Cairo')::date;
        emp uuid := (select id from public.hr_employees where profile_id = '00000000-0000-0000-0000-00000000ab01'); req uuid;
begin
  update public.profiles set team_away = false, team_away_leave = false where id = ahmed;
  insert into public.hr_requests (employee_id, type, start_date, end_date, status) values (emp, 'casual', today, today, 'pending') returning id into req;
  perform app_private.team_leave_sync();
  assert (select not team_away from public.profiles where id = ahmed), 'pending: still at work';
  update public.hr_requests set status = 'approved' where id = req;
  perform app_private.team_leave_sync();
  assert (select team_away and team_away_leave from public.profiles where id = ahmed), 'approved for today: away';
  update public.hr_requests set status = 'cancelled' where id = req;
  perform app_private.team_leave_sync();
  assert (select not team_away from public.profiles where id = ahmed), 'cancelled: back';
  -- a hand-set flag is the manager's: the leaves leave it alone
  update public.profiles set team_away = true where id = ahmed;
  perform app_private.team_leave_sync();
  assert (select team_away and not team_away_leave from public.profiles where id = ahmed), 'hand-set stays';
  update public.profiles set team_away = false where id = ahmed;
  delete from public.hr_requests where id = req;
end $$;

delete from public.hr_requests where employee_id = (select id from public.hr_employees where profile_id = '00000000-0000-0000-0000-00000000ab06');
delete from public.hr_holidays where day = '2026-01-06';

select '19zz monitor follows HR days: ok';
