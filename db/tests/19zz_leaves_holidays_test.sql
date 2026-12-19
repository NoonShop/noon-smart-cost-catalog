-- Tests for 0084: official holidays and leaves — the team's calendar and «رقيب» skip them.
-- Runs after 19z (سارة worked on Monday 2026-01-05; the calendar is Saturday–Thursday 9–5).
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;

-- ---------- holidays: managers add them, the calendar skips them ----------
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e7', false);
set role authenticated;
do $$ begin
  begin perform public.holiday_set('2026-01-06', 'عيد الميلاد'); assert false, 'a supervisor does not add holidays';
  exception when insufficient_privilege then null; end;
  begin perform public.team_leave_save(null, '00000000-0000-0000-0000-00000000ab06', '2026-01-07', '2026-01-08', 'sick'); assert false, 'nor leaves';
  exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare v jsonb;
begin
  perform public.holiday_set('2026-01-06', 'عيد');
  perform public.holiday_set('2026-01-06', ' عيد الميلاد ');          -- renamed in place
  perform public.holiday_set('2026-01-20', 'يوم تاني');
  perform public.holiday_set('2026-01-20', '');                      -- empty name: removed
  begin perform public.holiday_set('2026-01-21', 'x'); assert false, 'a one-letter name';
  exception when check_violation then null; end;
  v := public.work_hours()->'holidays';
  assert v @> '[{"day": "2026-01-06", "name": "عيد الميلاد"}]' and not v @> '[{"day": "2026-01-20"}]', 'holidays: ' || v::text;
end $$;
reset role;
do $$ begin
  assert not app_private.work_day('2026-01-06'), 'a holiday is not a work day';
  assert app_private.work_day('2026-01-07'), 'the day after is';
  -- Monday 16:00 + 2 work hours → over the Tuesday holiday → Wednesday 10:00
  assert app_private.add_work_hours('2026-01-05 16:00+02', 2) = '2026-01-07 10:00+02',
    'deadline skips the holiday: ' || app_private.add_work_hours('2026-01-05 16:00+02', 2);
  assert app_private.work_ms('2026-01-06 09:00+02', '2026-01-06 17:00+02') = 0, 'no work time on a holiday';
end $$;

-- ---------- leaves ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare v_id bigint; v jsonb;
begin
  v_id := public.team_leave_save(null, '00000000-0000-0000-0000-00000000ab06', '2026-01-07', '2026-01-08', 'annual', ' سفر ');
  begin perform public.team_leave_save(null, '00000000-0000-0000-0000-00000000ab06', '2026-01-08', '2026-01-09', 'sick');
        assert false, 'overlapping leaves';
  exception when unique_violation then null; end;
  begin perform public.team_leave_save(null, '00000000-0000-0000-0000-00000000ab06', '2026-01-09', '2026-01-08', 'sick');
        assert false, 'to before from';
  exception when invalid_parameter_value then null; end;
  begin perform public.team_leave_save(null, '00000000-0000-0000-0000-00000000ab06', '2026-01-10', '2026-01-10', 'holiday');
        assert false, 'unknown kind';
  exception when check_violation then null; end;
  perform public.team_leave_save(v_id, '00000000-0000-0000-0000-00000000ab06', '2026-01-07', '2026-01-08', 'sick', null);  -- edited in place
  v := public.team_leaves('2026-01-01', '2026-01-31');
  assert jsonb_array_length(v) = 1 and v->0->>'label' = 'إجازة مرضي' and v->0->>'name' = 'سارة يوسف'
     and (v->0->>'days')::int = 2 and v->0->>'note' is null, 'leaves: ' || v::text;
  perform set_config('t.leave', v_id::text, false);
end $$;
-- سارة sees her own, أحمد sees none
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000ab06', false);
do $$ begin
  assert jsonb_array_length(public.team_leaves('2026-01-01', '2026-01-31')) = 1, 'her own leave';
  begin perform public.team_leave_delete(current_setting('t.leave')::bigint); assert false, 'she cannot remove it';
  exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000ab01', false);
do $$ begin
  assert public.team_leaves('2026-01-01', '2026-01-31') = '[]', 'not someone else''s';
end $$;

-- ---------- «رقيب»: the holiday and the leave are not absence ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
reset role;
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
  assert (s->>'off_days')::int = 3, 'holiday + two days of leave: ' || coalesce(s::text, 'null');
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

-- ---------- the team's «في إجازة» follows today's leave ----------
do $$
declare ahmed uuid := '00000000-0000-0000-0000-00000000ab01'; today date := (now() at time zone 'Africa/Cairo')::date;
begin
  update public.profiles set team_away = false, team_away_leave = false where id = ahmed;
  insert into public.team_leaves (user_id, from_day, to_day, kind) values (ahmed, today, today, 'casual');
  perform app_private.team_leave_sync();
  assert (select team_away and team_away_leave from public.profiles where id = ahmed), 'on leave today: away';
  delete from public.team_leaves where user_id = ahmed;
  perform app_private.team_leave_sync();
  assert (select not team_away from public.profiles where id = ahmed), 'leave over: back';
  -- a hand-set flag is the manager's: the leaves leave it alone
  update public.profiles set team_away = true where id = ahmed;
  perform app_private.team_leave_sync();
  assert (select team_away and not team_away_leave from public.profiles where id = ahmed), 'hand-set stays';
  update public.profiles set team_away = false where id = ahmed;
end $$;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$ begin
  perform public.team_leave_delete(current_setting('t.leave')::bigint);
  perform public.holiday_set('2026-01-06', null);
  assert public.team_leaves('2026-01-01', '2026-01-31') = '[]', 'removed';
end $$;
reset role;

select '19zz leaves and holidays: ok';
