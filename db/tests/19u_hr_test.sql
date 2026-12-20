-- =====================================================================
-- Tests for 0090: شؤون الموظفين — who sees what, requests, punches per device, payslips
-- Reuses the users of 10..: admin a1, editor e1, viewer f1.
-- =====================================================================
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000c1', 'hr@test'),
  ('00000000-0000-0000-0000-0000000000c2', 'staff1@test'),
  ('00000000-0000-0000-0000-0000000000c3', 'staff2@test');
update public.profiles set active = true, role = 'editor', permissions = array['hr_manage'] where email = 'hr@test';
update public.profiles set active = true, role = 'viewer' where email in ('staff1@test', 'staff2@test');

-- two employees with the same number on two devices, each linked to an account
insert into public.hr_employees (id, code, full_name, phone, device_sn, device_user_id, profile_id, base_salary) values
  ('10000000-0000-0000-0000-000000000001', '1024', 'محمد', '0100', 'AAA', '2', '00000000-0000-0000-0000-0000000000c2', 6000),
  ('10000000-0000-0000-0000-000000000002', '1030', 'كريم', '0111', 'BBB', '2', '00000000-0000-0000-0000-0000000000c3', 5000);
insert into public.hr_punches (device_sn, device_user_id, punched_at) values
  ('AAA', '2', '2026-12-01 09:00'), ('AAA', '2', '2026-12-01 17:00'),
  ('BBB', '2', '2026-12-01 09:30'), ('BBB', '2', '2026-12-01 17:00');
insert into public.hr_payroll_runs (period_key, data) values ('2026-12', jsonb_build_object('lines', jsonb_build_array(
  jsonb_build_object('employee_id', '10000000-0000-0000-0000-000000000001', 'net', 6000),
  jsonb_build_object('employee_id', '10000000-0000-0000-0000-000000000002', 'net', 5000))));

-- login by code or phone gives the linked account's e-mail (also before signing in)
set role anon;
do $$ begin
  assert public.hr_login_email('1024') = 'staff1@test', 'login by code';
  assert public.hr_login_email(' 0111 ') = 'staff2@test', 'login by phone';
  assert public.hr_login_email('9999') is null, 'unknown code';
end $$;
reset role;

-- ---------- an employee sees only himself ----------
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c2', false);
set role authenticated;
do $$ begin
  assert (select count(*) from public.hr_employees) = 1, 'employee sees one employee';
  assert (select count(*) from public.hr_punches) = 2, 'employee sees only his device punches';
  assert (select count(*) from public.hr_punches where device_sn = 'BBB') = 0, 'not the other device';
  assert (select count(*) from public.hr_payroll_runs) = 0, 'no payroll runs table';
  assert (select count(*) from public.hr_my_payslips()) = 1, 'own payslip';
  assert (select (line->>'net')::numeric from public.hr_my_payslips()) = 6000, 'own net';
  assert (public.hr_access()->>'manage')::boolean = false, 'not manager';
  assert (select count(*) from public.hr_settings) = 1, 'reads settings';
  assert (select count(*) from public.hr_device_config) = 0, 'employee cannot see the device token';
end $$;

-- he can ask for leave for himself, pending only, and cancel it
insert into public.hr_requests (employee_id, type, start_date, end_date)
  values ('10000000-0000-0000-0000-000000000001', 'annual', '2026-12-24', '2026-12-26');
do $$ begin
  begin
    insert into public.hr_requests (employee_id, type, start_date, end_date)
      values ('10000000-0000-0000-0000-000000000002', 'annual', '2026-12-24', '2026-12-24');
    assert false, 'must not ask for someone else';
  exception when insufficient_privilege then null; end;
  begin
    insert into public.hr_requests (employee_id, type, start_date, end_date, status)
      values ('10000000-0000-0000-0000-000000000001', 'annual', '2026-12-28', '2026-12-28', 'approved');
    assert false, 'must not approve himself';
  exception when insufficient_privilege then null; end;
  begin
    update public.hr_requests set status = 'approved';
    assert false, 'must not approve by update';
  exception when insufficient_privilege then null; end;
  begin
    update public.hr_employees set base_salary = 99999;
  exception when insufficient_privilege then null; end;
end $$;
update public.hr_requests set status = 'cancelled' where status = 'pending';
reset role;
do $$ begin
  assert (select base_salary from public.hr_employees where code = '1024') = 6000, 'salary unchanged';
  assert (select status from public.hr_requests limit 1) = 'cancelled', 'cancelled own request';
end $$;

-- ---------- a viewer without an employee record sees nothing ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
set role authenticated;
do $$ begin
  assert (select count(*) from public.hr_employees) = 0, 'viewer sees no employees';
  assert (select count(*) from public.hr_punches) = 0, 'viewer sees no punches';
  assert (select count(*) from public.hr_settings) = 0, 'viewer sees no settings';
end $$;
reset role;

-- ---------- HR (hr_manage) sees and changes all, but not payroll runs ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
set role authenticated;
do $$ begin
  assert (select count(*) from public.hr_employees) = 2, 'hr sees all employees';
  assert (select count(*) from public.hr_punches) = 4, 'hr sees all punches';
  assert (public.hr_access()->>'manage')::boolean, 'hr is manager';
  assert (select count(*) from public.hr_payroll_runs) = 0, 'hr_manage alone: no payroll runs';
end $$;
update public.hr_requests set status = 'approved', decided_by = auth.uid();
update public.hr_settings set payroll_start_day = 1;
update public.hr_device_config set token = 'device-token-123';
insert into public.hr_audit_log (actor, action) values (auth.uid(), 'test');
reset role;
do $$ begin
  assert (select status from public.hr_requests limit 1) = 'approved', 'hr approved';
  assert (select payroll_start_day from public.hr_settings) = 1, 'hr changed settings';
  assert (select token from public.hr_device_config) = 'device-token-123', 'hr set the device token';
end $$;

-- ---------- the admin sees payroll ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$ begin
  assert (select count(*) from public.hr_payroll_runs) = 1, 'admin sees payroll';
  assert (public.hr_access()->>'payroll')::boolean, 'admin has payroll';
end $$;
reset role;

-- ---------- unknown permission names are still refused ----------
do $$ begin
  begin
    update public.profiles set permissions = array['hr_everything'] where email = 'hr@test';
    assert false, 'unknown permission refused';
  exception when check_violation then null; end;
end $$;

select set_config('request.jwt.claim.role', '', false), set_config('request.jwt.claim.sub', '', false);
\echo 'hr tests passed'
