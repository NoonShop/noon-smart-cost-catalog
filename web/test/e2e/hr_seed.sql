-- Seed for the HR screen test (web/test/e2e/hr_test.py). Dates follow "today" in Cairo,
-- so the numbers below hold whatever day the test runs.
--
-- Last payroll period (28 → 27), salary 6000, 30-day divisor (a day = 200):
--   أحمد  : every work day punched                     → net 6000
--   بسمة  : 3 work days missing → 2 from balance, 3rd = 1 day deduction + 1 day penalty → net 5600
--   منى   : one day in at 10:30 (90 min late); the pay uses 2 of her 4 unused permission hours to waive it → net 6000
--   كريم  : never punched → «مش على البصمة», no deduction                              → net 6000
--   هاني  : punched on the first work day, then stopped (left, inactive) → deductions > salary → net 0, not negative
--   the admin: an account without a fingerprint                                      → net 0 (salary 0), no absence
-- Users: admin@test (HR + payroll), emp@test (أحمد himself, an ordinary employee).
\set ON_ERROR_STOP 1
delete from public.hr_holidays;   -- the 2027 calendar comes with 0119; the numbers below count every work day
insert into public.hr_employees (code, full_name, email, base_salary, device_sn, device_user_id, shift_id)
select x.code, x.name, x.email, 6000, 'E2E-SN', x.code, (select id from public.hr_shifts order by created_at limit 1)
  from (values ('101', 'أحمد', 'emp@test'), ('102', 'بسمة', null), ('103', 'منى', null), ('104', 'كريم', null), ('105', 'هاني', null)) x(code, name, email);
update public.hr_employees set active = false where code = '105';

-- every account is an employee (0092): emp@test links to أحمد by e-mail; the admin becomes a 5th employee
-- without a fingerprint, like the real site, so he too is «مش على البصمة», never absent.
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'admin@test'),
  ('00000000-0000-0000-0000-00000000e201', 'emp@test');
update public.profiles set role = 'admin', active = true, full_name = 'مدير الاختبار' where email = 'admin@test';
update public.profiles set role = 'viewer', active = true, full_name = 'أحمد' where email = 'emp@test';
-- 0137: شوب is opened only by those given it (the users here are made after the migrations)
insert into public.account_access (profile_id, account_code) select id, 'shop' from public.profiles where active and role <> 'admin' on conflict do nothing;


create temp table d as
with t as (select app_private.cairo_today() as today),
     c as (select today, case when extract(day from today) >= 28 then date_trunc('month', today)::date + 27
                              else (date_trunc('month', today) - interval '1 month')::date + 27 end as cur_from from t)
select today, (cur_from - interval '1 month')::date as prev_from, cur_from - 1 as prev_to from c;

-- work days (not Friday) from the start of the last period to today (today too, so the result does not depend on the hour)
create temp table w as
select g::date as day, row_number() over (order by g) as n
  from d, generate_series(d.prev_from, d.today, interval '1 day') g
 where extract(dow from g) <> 5;

insert into public.hr_punches (device_sn, device_user_id, punched_at, source)
select 'E2E-SN', e.code, w.day + t.at, 'device'
  from w cross join (values ('101'), ('102'), ('103')) e(code)
  cross join (values (time '08:58'), (time '17:03')) t(at)
 where not (e.code = '102' and w.n in (5, 10, 15))      -- بسمة: 3 absences, all inside the last period
   and not (e.code = '103' and w.n = 7 and t.at = '08:58');
insert into public.hr_punches (device_sn, device_user_id, punched_at, source)
select 'E2E-SN', '103', w.day + time '10:30', 'device' from w where w.n = 7;   -- منى: 90 min late once
insert into public.hr_punches (device_sn, device_user_id, punched_at, source)
select 'E2E-SN', '105', w.day + t.at, 'device' from w, (values (time '08:58'), (time '17:03')) t(at) where w.n = 1;   -- هاني: once

-- هاني has a loan whose installment his pay cannot cover: approving the month defers it (0112)
insert into public.hr_loans (employee_id, amount, installment, start_period)
select e.id, 3000, 1000, to_char(d.prev_to, 'YYYY-MM') from public.hr_employees e, d where e.code = '105';

-- the dates the browser test reads back (psql, not through the site)
create schema e2e;
create table e2e.expect as select d.*, (select day from w where n = 5) as absent1, (select day from w where n = 7) as late_day from d;
