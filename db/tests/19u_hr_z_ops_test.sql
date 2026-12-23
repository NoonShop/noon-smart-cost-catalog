-- =====================================================================
-- Tests for 0122: salary payments, appeals, announcements, custody, onboarding, candidates.
-- Uses the people of 19u_hr_test. Rolled back.
-- =====================================================================
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
begin;
select set_config('request.jwt.claim.role', '', true), set_config('request.jwt.claim.sub', '', true);
delete from public.hr_payroll_runs; delete from public.notifications; delete from public.hr_punches; delete from public.hr_exceptions;
update public.hr_employees set active = true where id = '10000000-0000-0000-0000-000000000001';
select set_config('t.today', (now() at time zone 'Africa/Cairo')::date::text, true);
insert into public.hr_payroll_runs (period_key, data) values ('2020-01', '{"lines":[{"employee_id":"10000000-0000-0000-0000-000000000001","net":5000.456},{"employee_id":"10000000-0000-0000-0000-000000000002","net":100}]}');
delete from public.notifications;

select set_config('request.jwt.claim.role', 'authenticated', true), set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c8', true);
set local role authenticated;
do $$ declare d date := current_setting('t.today')::date; v uuid; begin
  -- employee: cannot pay himself, cannot write anything directly
  begin perform public.hr_mark_paid('2020-01', array['10000000-0000-0000-0000-000000000001'::uuid], 'cash', d); assert false, 'pay'; exception when insufficient_privilege then null; end;
  begin insert into public.hr_salary_payments (period_key, employee_id, amount, method, paid_on) values ('2020-01', '10000000-0000-0000-0000-000000000001', 1, 'cash', d); assert false, 'write'; exception when insufficient_privilege then null; end;
  begin insert into public.hr_appeals (employee_id, day, reason, status) values ('10000000-0000-0000-0000-000000000001', d, 'xx', 'approved'); assert false, 'write'; exception when insufficient_privilege then null; end;
  begin insert into public.hr_announcements (title) values ('مني'); assert false, 'announce'; exception when insufficient_privilege then null; end;
  begin insert into public.hr_assets (employee_id, name) values ('10000000-0000-0000-0000-000000000001', 'x'); assert false, 'asset'; exception when insufficient_privilege then null; end;
  begin insert into public.hr_candidates (full_name) values ('حد'); assert false, 'candidate'; exception when insufficient_privilege then null; end;
  -- appeals
  v := public.hr_appeal_add(d - 1, 'نسيت أبصم انصراف', null, '17:00');
  begin perform public.hr_appeal_add(d - 1, 'تاني'); assert false, 'twice'; exception when raise_exception then null; end;
  begin perform public.hr_appeal_add(d + 1, 'بكرة'); assert false, 'future'; exception when raise_exception then null; end;
  begin perform public.hr_appeal_add(d - 90, 'قديم'); assert false, 'old'; exception when raise_exception then null; end;
  begin perform public.hr_appeal_decide(v, 'exception'); assert false, 'decide own'; exception when insufficient_privilege then null; end;
  perform public.hr_appeal_add(d - 2, 'كنت في مأمورية');
  perform public.hr_appeal_add(d - 3, 'مش أنا');
end $$;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c7', true);
do $$ declare d date := current_setting('t.today')::date; e uuid := '10000000-0000-0000-0000-000000000001'; a uuid; begin
  assert (select count(*) from public.notifications where code = 'hr_appeal_new' and resolved_at is null) = 3, 'HR is told';
  select id into a from public.hr_appeals where day = d - 1; perform public.hr_appeal_decide(a, 'punch', null, null, '17:00');
  assert exists (select 1 from public.hr_punches where punched_at = (d - 1) + time '17:00' and source = 'manual' and device_user_id = '2'), 'the punch is added';
  begin perform public.hr_appeal_decide(a, 'reject'); assert false, 'decided once'; exception when raise_exception then null; end;
  select id into a from public.hr_appeals where day = d - 2; perform public.hr_appeal_decide(a, 'exception', 'تمام');
  assert (select waive_deduction from public.hr_exceptions where employee_id = e and day = d - 2), 'the exception is made';
  select id into a from public.hr_appeals where day = d - 3; perform public.hr_appeal_decide(a, 'reject', 'لأ');
  assert not exists (select 1 from public.hr_exceptions where day = d - 3) and not exists (select 1 from public.notifications where code = 'hr_appeal_new' and resolved_at is null), 'rejected, and all closed';
end $$;
reset role;
do $$ begin assert (select count(*) from public.notifications where code = 'hr_appeal_decided' and user_id = '00000000-0000-0000-0000-0000000000c8') = 3, 'he gets the answers'; end $$;
-- the payer: an admin (hr_payroll)
update public.profiles set role = 'admin' where id = '00000000-0000-0000-0000-0000000000c7';
set local role authenticated;
do $$ declare d date := current_setting('t.today')::date; e uuid := '10000000-0000-0000-0000-000000000001'; an uuid; begin
  begin perform public.hr_mark_paid('2020-02', array[e], 'cash', d); assert false, 'not approved'; exception when raise_exception then null; end;
  begin perform public.hr_mark_paid('2020-01', array[e], 'cash', d + 1); assert false, 'future'; exception when raise_exception then null; end;
  assert public.hr_mark_paid('2020-01', array[e], 'instapay', d) = 1 and public.hr_mark_paid('2020-01', array[e], 'cash', d) = 0, 'once';
  assert (select amount || method from public.hr_salary_payments) = '5000.46instapay', 'the approved net';
  begin delete from public.hr_payroll_runs where period_key = '2020-01'; assert false, 'a paid month stays closed'; exception when foreign_key_violation or restrict_violation then null; end;
  insert into public.hr_announcements (title, body) values ('اجتماع', 'بكرة 10') returning id into an; perform set_config('t.an', an::text, true);
  insert into public.hr_assets (employee_id, name, serial) values (e, 'لابتوب', 'SN1');
  begin insert into public.hr_settlements (employee_id, last_day, data) values (e, d, '{}'); assert false, 'custody first'; exception when raise_exception then null; end;
  update public.hr_assets set returned_on = d, outcome = 'returned';
  insert into public.hr_settlements (employee_id, last_day, data) values (e, d, '{}');
  insert into public.hr_onboarding (employee_id, step) values (e, 'مضى عقد العمل');
  insert into public.hr_candidates (full_name, job) values ('مرشح', 'مبيعات');
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c8', true);
do $$ begin
  assert (select count(*) from public.hr_salary_payments) = 1 and (select count(*) from public.hr_assets) = 1 and (select count(*) from public.hr_candidates) = 0, 'he sees his own only';
  assert exists (select 1 from public.notifications where code = 'hr_paid') and exists (select 1 from public.notifications where code = 'hr_announcement' and resolved_at is null), 'told';
  perform public.hr_announcement_read(current_setting('t.an')::uuid); perform public.hr_announcement_read(current_setting('t.an')::uuid);
  assert (select count(*) from public.hr_announcement_reads) = 1 and not exists (select 1 from public.notifications where code = 'hr_announcement' and resolved_at is null), 'read once';
end $$;
reset role;
do $$ begin
  update public.hr_announcements set team_id = (select id from public.hr_teams where code = 'salla');
  update public.hr_employees set team_id = (select id from public.hr_teams where code = 'noon') where id = '10000000-0000-0000-0000-000000000001';
  update public.hr_settings set payroll_start_day = 28;
  assert app_private.hr_period_key('2026-12-27') = '2026-12' and app_private.hr_period_key('2026-12-28') = '2027-01', 'period';
end $$;
set local role authenticated;
do $$ begin assert not exists (select 1 from public.hr_announcements), 'another team''s announcement is hidden'; end $$;
reset role;
rollback;
\echo 'hr ops tests passed'
