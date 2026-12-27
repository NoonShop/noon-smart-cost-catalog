-- =====================================================================
-- Tests for 0119: dated shifts, after-midnight punches, season hours, holiday swaps, half day,
-- last year's leave balance and the attendance alerts. Uses the people of 19u_hr_test. Rolled back.
-- =====================================================================
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
begin;
select set_config('request.jwt.claim.role', '', true), set_config('request.jwt.claim.sub', '', true);
delete from public.hr_punches; delete from public.hr_requests; delete from public.hr_holidays; delete from public.notifications;
update public.hr_employees set active = false where id not in ('10000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000002');
update public.hr_employees set active = true, hire_date = null, end_date = null, shift_id = null, custom_start = null, custom_end = null, custom_work_days = null, custom_grace = null
 where id in ('10000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000002');
insert into public.hr_shifts (id, name, start_time, end_time, grace_minutes, work_days, past_midnight) values
  ('20000000-0000-0000-0000-000000000001', 'صباحي', '09:00', '17:00', 15, '{0,1,2,3,4,6}', false),
  ('20000000-0000-0000-0000-000000000002', 'مسائي', '16:00', '23:59', 15, '{0,1,2,3,4,6}', true),
  ('20000000-0000-0000-0000-000000000003', 'ليلي', '20:00', '04:00', 15, '{0,1,2,3,4,6}', false);
update public.hr_employees set shift_id = '20000000-0000-0000-0000-000000000001' where id = '10000000-0000-0000-0000-000000000001';

do $$ declare e uuid := '10000000-0000-0000-0000-000000000001'; r record; begin
  -- dated shift
  insert into public.hr_shift_assignments (employee_id, from_date, to_date, shift_id) values (e, '2026-09-01', '2026-09-05', '20000000-0000-0000-0000-000000000002');
  assert (select start_time from app_private.hr_schedule(e, '2026-09-03')) = '16:00' and (select start_time from app_private.hr_schedule(e, '2026-09-06')) = '09:00', 'dated shift';
  -- after midnight up to 02:00
  insert into public.hr_punches (device_sn, device_user_id, punched_at) values ('AAA', '2', '2026-09-02 16:00'), ('AAA', '2', '2026-09-03 02:00:40'), ('AAA', '2', '2026-09-03 16:10'), ('AAA', '2', '2026-09-04 02:01');
  select * into r from app_private.hr_day_times(e, '2026-09-02'); assert r.last = '2026-09-03 02:00:40', 'belongs to the day before';
  select * into r from app_private.hr_day_times(e, '2026-09-03'); assert r.first = '2026-09-03 16:10' and r.last = r.first, 'after the limit: not this day';
  select * into r from app_private.hr_day_times(e, '2026-09-04'); assert r.first = '2026-09-04 02:01', 'a new punch';
  -- a shift ending the next day gets two hours after its end
  assert (select night_cut from app_private.hr_schedule('10000000-0000-0000-0000-000000000002', '2026-09-03')) is null, 'ordinary schedule: no night';
  update public.hr_employees set shift_id = '20000000-0000-0000-0000-000000000003' where id = '10000000-0000-0000-0000-000000000002';
  assert (select night_cut from app_private.hr_schedule('10000000-0000-0000-0000-000000000002', '2026-09-03')) = '06:00', 'night shift';
  -- season
  insert into public.hr_season_hours (name, from_date, to_date, hours) values ('رمضان', '2026-10-01', '2026-10-29',
    '[{"shift_id":"20000000-0000-0000-0000-000000000001","start":"10:00","end":"15:00"},{"shift_id":null,"start":"11:00","end":"16:00"}]');
  assert (select start_time from app_private.hr_schedule(e, '2026-10-05')) = '10:00' and (select end_time from app_private.hr_schedule('10000000-0000-0000-0000-000000000002', '2026-10-05')) = '16:00', 'season';
  assert (select start_time from app_private.hr_schedule(e, '2026-10-30')) = '09:00', 'after the season';
  -- holidays
  insert into public.hr_holidays (day, official_day, name) values ('2026-10-06', '2026-10-06', 'أكتوبر');
  insert into public.hr_holiday_swaps (employee_id, holiday_day, taken_on) values (e, '2026-10-06', '2026-10-08');
  assert not app_private.hr_is_holiday(e, '2026-10-06') and app_private.hr_is_holiday(e, '2026-10-08') and app_private.hr_is_holiday('10000000-0000-0000-0000-000000000002', '2026-10-06'), 'swap is his only';
end $$;

-- ---------- changing the schedule from a day: the past stays ----------
select set_config('request.jwt.claim.role', 'authenticated', true), set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c7', true);
set local role authenticated;
do $$ declare e uuid := '10000000-0000-0000-0000-000000000001'; begin
  perform public.hr_set_schedule(array[e], '2026-08-01', null, '{"custom_start":"08:00","custom_end":"14:00"}');
  perform public.hr_set_schedule(array[e], '2026-11-15', null, '{"shift_id":"20000000-0000-0000-0000-000000000001"}');
  perform public.hr_set_schedule(array[e], '2026-07-28', '2026-08-03', '{"custom_start":"12:00","custom_end":"18:00"}');
end $$;
reset role;
do $$ declare e uuid := '10000000-0000-0000-0000-000000000001'; begin
  assert (select array_agg(to_char(s.start_time, 'HH24') order by d) from unnest(array['2026-07-20', '2026-08-02', '2026-08-04', '2026-09-03', '2026-11-14', '2026-11-15']::date[]) d,
          lateral app_private.hr_schedule(e, d) s) = array['09', '12', '08', '16', '08', '09'], 'each day by its own schedule';
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c8', true);
  begin perform public.hr_set_schedule(array[e], '2026-01-01', null, '{}'); assert false, 'employee'; exception when insufficient_privilege then null; end;
  delete from public.hr_shift_assignments where is_history;
end $$;

-- ---------- last year's balance ----------
select set_config('request.jwt.claim.role', 'authenticated', true), set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c8', true);
set local role authenticated;
do $$ declare y int := extract(year from (now() at time zone 'Africa/Cairo'))::int - 1; begin
  perform public.hr_leave_year_choose(y, 'cash');
  assert (select choice from public.hr_leave_years) = 'cash', 'own choice';
  begin perform public.hr_leave_year_choose(y - 1, 'cash'); assert false, 'older year'; exception when raise_exception then null; end;
  begin perform public.hr_leave_year_decide('10000000-0000-0000-0000-000000000001', y, 14, 0, 14, 6000, '2030-01'); assert false, 'employee cannot approve';
  exception when insufficient_privilege then null; end;
  update public.hr_leave_years set carry_days = 100, status = 'approved';
  assert (select carry_days from public.hr_leave_years) = 0, 'employee cannot write the row';
  begin insert into public.hr_shift_assignments (employee_id, from_date, to_date) values ('10000000-0000-0000-0000-000000000001', '2026-01-01', '2026-01-02'); assert false, 'no write';
  exception when insufficient_privilege then null; end;
  begin perform public.hr_attendance_tick(); assert false, 'tick is the server''s'; exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c7', true);
do $$ declare y int := extract(year from (now() at time zone 'Africa/Cairo'))::int - 1; e uuid := '10000000-0000-0000-0000-000000000001'; begin
  assert exists (select 1 from public.notifications where code = 'hr_leave_choice' and resolved_at is null), 'HR is told';
  begin perform public.hr_leave_year_decide(e, y, 10, 5, 6, 100, '2030-01'); assert false, 'more than the balance'; exception when raise_exception then null; end;
  begin perform public.hr_leave_year_decide(e, y, 14, 0, 14, 6000, '2026-12'); assert false, 'approved month'; exception when raise_exception then null; end;
  perform public.hr_leave_year_decide(e, y, 14, 4, 10, 4285.71, '2030-01');
  assert (select amount from public.hr_adjustments where period_key = '2030-01') = 4285.71, 'paid with the month';
  assert not exists (select 1 from public.notifications where code = 'hr_leave_choice' and resolved_at is null), 'done';
  begin perform public.hr_leave_year_decide(e, y, 14, 14, 0, 0, null); assert false, 'twice'; exception when raise_exception then null; end;
  perform public.hr_leave_year_undo(e, y);
  assert not exists (select 1 from public.hr_adjustments where period_key = '2030-01') and (select status from public.hr_leave_years where employee_id = e) = 'chosen', 'undone, choice kept';
end $$;
reset role;

-- ---------- alerts (2026-11-02 is a Monday) ----------
delete from public.notifications; delete from public.hr_punches;
insert into public.hr_devices (serial, name) select x, x from unnest(array['AAA', 'BBB']) x on conflict (serial) do nothing;
update public.hr_devices set last_seen = '2026-11-02 08:00+02';
update public.hr_employees set shift_id = '20000000-0000-0000-0000-000000000001' where id = '10000000-0000-0000-0000-000000000002';
insert into public.hr_punches (device_sn, device_user_id, punched_at) values ('AAA', '2', '2026-11-01 09:00'), ('BBB', '2', '2026-11-01 09:00'), ('BBB', '2', '2026-11-01 17:00');
do $$ declare n text; begin
  perform app_private.hr_attendance_scan('2026-11-02 09:31+02');
  assert not exists (select 1 from public.notifications), 'device silent for long: nobody is accused';
  update public.hr_devices set last_seen = '2026-11-02 09:20+02';
  perform app_private.hr_attendance_scan('2026-11-02 09:20+02');
  assert not exists (select 1 from public.notifications), 'too early';
  perform app_private.hr_attendance_scan('2026-11-02 09:31+02');
  assert (select count(*) from public.notifications where code = 'hr_punch_in') = 2, 'both reminded';
  insert into public.hr_punches (device_sn, device_user_id, punched_at) values ('AAA', '2', '2026-11-02 09:40');
  update public.hr_devices set last_seen = '2026-11-02 09:46+02';
  perform app_private.hr_attendance_scan('2026-11-02 09:46+02');
  assert (select count(*) from public.notifications where code = 'hr_punch_in' and resolved_at is null) = 1, 'the one who came is cleared';
  select title || body into n from public.notifications where code = 'hr_attendance_day' and user_id = '00000000-0000-0000-0000-0000000000c7';
  assert n like '%1 ماحضرش%' and n like '%1 متأخر%' and n like '%كريم%' and n like '%(40 د)%', coalesce(n, 'no summary');
  -- leaves and half days are respected; the check-out reminder
  update public.hr_devices set last_seen = '2026-11-02 17:31+02';
  perform app_private.hr_attendance_scan('2026-11-02 17:31+02');
  assert (select count(*) from public.notifications where code = 'hr_punch_out') = 1, 'forgot to check out';
  insert into public.hr_punches (device_sn, device_user_id, punched_at) values ('AAA', '2', '2026-11-02 17:35');
  perform app_private.hr_attendance_scan('2026-11-02 17:40+02');
  assert not exists (select 1 from public.notifications where code = 'hr_punch_out' and resolved_at is null), 'cleared';
end $$;
-- the ten o'clock summary (0127), same Monday: one late, one missing
delete from public.notifications;
do $$ declare r record; begin
  perform app_private.hr_daily_alerts('2026-11-02 09:59+02'); assert not exists (select 1 from public.notifications), 'before ten';
  update public.hr_devices set last_seen = '2026-11-02 09:58+02';
  perform app_private.hr_daily_alerts('2026-11-02 10:00+02');
  select title, body into r from public.notifications where code = 'hr_daily' and user_id = '00000000-0000-0000-0000-0000000000c7';
  assert r.title = 'ملخص النهارده: 1 من 2 وصلوا، 1 متأخر', coalesce(r.title, 'nothing');
  assert r.body like '%لسه ماجاش:%' and r.body like '%(40 د)%' and r.body not like '%مقطوع%', r.body;
  delete from public.notifications; update public.hr_devices set last_seen = '2026-11-02 08:00+02';
  perform app_private.hr_daily_alerts('2026-11-02 10:20+02');
  assert exists (select 1 from public.notifications where body like '%مقطوع%'), 'a silent device is said';
  delete from public.notifications; update public.hr_settings set rules = jsonb_set(coalesce(rules, '{}'), '{alerts}', '{"summary_hour": -1}') where id = 1;
  perform app_private.hr_daily_alerts('2026-11-02 11:00+02'); assert not exists (select 1 from public.notifications), 'turned off';
  update public.hr_settings set rules = rules - 'alerts' where id = 1;
end $$;
delete from public.notifications;
insert into public.hr_requests (employee_id, type, half, start_date, end_date, status) values
  ('10000000-0000-0000-0000-000000000001', 'half', 'first', '2026-11-03', '2026-11-03', 'approved');
insert into public.hr_requests (employee_id, type, start_date, end_date, status) values
  ('10000000-0000-0000-0000-000000000002', 'annual', '2026-11-03', '2026-11-03', 'approved');
update public.hr_devices set last_seen = '2026-11-03 10:00+02';
do $$ begin
  perform app_private.hr_attendance_scan('2026-11-03 10:05+02');
  assert not exists (select 1 from public.notifications where code in ('hr_punch_in', 'hr_attendance_day')), 'leave and first-half permission: no alert';
  assert (select app_private.hr_request_label(r) from public.hr_requests r where type = 'half') = 'إذن نص يوم (أول النهار) يوم 03/11', 'label';
  assert public.hr_attendance_tick() and not public.hr_attendance_tick(), 'throttled';
end $$;
rollback;
\echo 'hr year tests passed'
