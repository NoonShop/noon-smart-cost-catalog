-- =====================================================================
-- Tests for 0090: شؤون الموظفين — who sees what, requests, punches per device, payslips
-- Reuses the users of 10..: admin a1, editor e1, viewer f1.
-- =====================================================================
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;

insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000c7', 'hr@test'),
  ('00000000-0000-0000-0000-0000000000c8', 'staff1@test'),
  ('00000000-0000-0000-0000-0000000000c9', 'staff2@test');
update public.profiles set active = true, role = 'editor', permissions = array['hr_manage'] where email = 'hr@test';
update public.profiles set active = true, role = 'viewer' where email in ('staff1@test', 'staff2@test');

-- every account is already an employee (0092); give the two staff codes, devices and pay
do $$ begin
  assert (select needs_review from public.hr_employees where profile_id = '00000000-0000-0000-0000-0000000000c8'), 'new account = new employee to review';
end $$;
update public.hr_employees set id = '10000000-0000-0000-0000-000000000001', code = '1024', full_name = 'محمد', phone = '0100',
  device_sn = 'AAA', device_user_id = '2', base_salary = 6000, needs_review = false
  where profile_id = '00000000-0000-0000-0000-0000000000c8';
update public.hr_employees set id = '10000000-0000-0000-0000-000000000002', code = '1030', full_name = 'كريم', phone = '0111',
  device_sn = 'BBB', device_user_id = '2', base_salary = 5000, needs_review = false
  where profile_id = '00000000-0000-0000-0000-0000000000c9';
do $$ begin
  assert (select full_name from public.profiles where email = 'staff1@test') = 'محمد', 'name goes to the account';
end $$;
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
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c8', false);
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

-- ---------- any other account sees only his own employee record ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
set role authenticated;
do $$ begin
  assert (select count(*) from public.hr_employees) = 1, 'viewer sees only himself';
  assert (select profile_id from public.hr_employees) = auth.uid(), 'his own record';
  assert (select count(*) from public.hr_punches) = 0, 'viewer sees no punches';
  assert (select count(*) from public.hr_employee_links()) = 0, 'viewer sees no links';
end $$;
-- he completes his own name and phone, nothing else
select public.hr_update_my_info('فيروز', '0123');
do $$ begin
  begin
    perform public.hr_update_my_info('فيروز', '0100');
    assert false, 'phone of someone else refused';
  exception when others then null; end;
end $$;
reset role;

-- ---------- HR (hr_manage) sees and changes all, but not payroll runs ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c7', false);
set role authenticated;
do $$ begin
  assert (select count(*) from public.hr_employees) >= 4, 'hr sees all employees';
  assert (select count(*) from public.hr_employee_links()) >= 4, 'hr sees the links';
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

do $$ begin
  assert (select full_name from public.hr_employees where profile_id = '00000000-0000-0000-0000-0000000000f1') = 'فيروز', 'own name saved';
end $$;

-- ---------- teams and Noon buyers come from the employees ----------
update public.hr_employees set team_id = (select id from public.hr_teams where code = 'noon'), odoo_name = 'Mohamed Odoo'
  where code = '1024';
update public.hr_employees set team_id = (select id from public.hr_teams where code = 'amazon'), odoo_name = 'Karim Odoo'
  where code = '1030';
do $$ begin
  assert (select active from public.noon_buyers where display_name_ar = 'Mohamed Odoo'), 'noon employee is a noon buyer';
  assert not exists (select 1 from public.noon_buyers where display_name_ar = 'Karim Odoo' and active), 'amazon employee is not';
  begin
    update public.hr_employees set odoo_name = 'Mohamed Odoo' where code = '1030';
    assert false, 'same odoo name twice refused';
  exception when unique_violation then null; end;
end $$;
update public.noon_buyers set odoo_user_id = 77 where display_name_ar = 'Mohamed Odoo';
update public.hr_employees set odoo_name = 'Mohamed N' where code = '1024';
do $$ begin
  assert (select odoo_user_id from public.noon_buyers where employee_id = '10000000-0000-0000-0000-000000000001') is null, 'new odoo name: matched again';
  assert (select display_name_ar from public.noon_buyers where employee_id = '10000000-0000-0000-0000-000000000001') = 'Mohamed N', 'renamed';
end $$;
update public.hr_employees set active = false where code = '1024';
do $$ begin
  assert not (select active from public.noon_buyers where employee_id = '10000000-0000-0000-0000-000000000001'), 'left: no longer a buyer';
end $$;
update public.hr_employees set active = true where code = '1024';

-- HR switches a plain account on or off from the employee page, never an admin's
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c7', false);
set role authenticated;
select public.hr_set_account_active((select id from public.hr_employees where profile_id = '00000000-0000-0000-0000-0000000000f1'), false);
do $$ begin
  begin
    perform public.hr_set_account_active((select id from public.hr_employees where profile_id = '00000000-0000-0000-0000-0000000000a1'), false);
    assert false, 'hr cannot switch off an admin';
  exception when raise_exception then null; end;
end $$;
reset role;
do $$ begin
  assert not (select active from public.profiles where id = '00000000-0000-0000-0000-0000000000f1'), 'viewer switched off by hr';
end $$;
update public.profiles set active = true where id = '00000000-0000-0000-0000-0000000000f1';

-- an account made by the HR for an employee is linked, not doubled
insert into public.hr_employees (id, code, full_name, email) values ('10000000-0000-0000-0000-000000000003', '2000', 'سامي', 'sami@test');
insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000ca', 'sami@test'), ('00000000-0000-0000-0000-0000000000cb', '2001@staff.hr.local');
do $$ begin
  assert (select profile_id from public.hr_employees where code = '2000') = '00000000-0000-0000-0000-0000000000ca', 'same e-mail: linked';
  assert not exists (select 1 from public.hr_employees where profile_id = '00000000-0000-0000-0000-0000000000cb'), 'internal login: left for hr-user';
end $$;

-- ---------- existing buyers are linked to employees (0093) ----------
insert into public.noon_buyers (display_name_ar, odoo_user_id, active) values ('Old Buyer', 55, true);
insert into public.hr_employees (id, code, full_name) values ('10000000-0000-0000-0000-000000000004', '3000', 'منى');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c7', false);
set role authenticated;
do $$ begin
  assert (select count(*) from public.team_people()) >= 4, 'team list';
end $$;
select public.link_buyer((select id from public.noon_buyers where display_name_ar = 'Old Buyer'), '10000000-0000-0000-0000-000000000004');
do $$ begin
  begin
    perform public.link_buyer((select id from public.noon_buyers where display_name_ar = 'Mohamed N'), '10000000-0000-0000-0000-000000000004');
    assert false, 'one buyer per employee';
  exception when raise_exception then null; end;
end $$;
reset role;
do $$ declare b public.noon_buyers; begin
  select * into b from public.noon_buyers where display_name_ar = 'Old Buyer';
  assert b.employee_id = '10000000-0000-0000-0000-000000000004' and b.odoo_user_id = 55 and b.active, 'linked, odoo match kept, active';
  assert (select odoo_name from public.hr_employees where code = '3000') = 'Old Buyer', 'employee got the odoo name';
  assert (select t.code from public.hr_employees e join public.hr_teams t on t.id = e.team_id where e.code = '3000') = 'noon', 'went to the noon team';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c7', false);
select public.link_buyer((select id from public.noon_buyers where display_name_ar = 'Old Buyer'), null);
do $$ begin
  assert (select employee_id from public.noon_buyers where display_name_ar = 'Old Buyer') is null, 'unlinked';
  assert (select odoo_name from public.hr_employees where code = '3000') is null, 'employee lost the odoo name';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
set role authenticated;
do $$ begin
  begin
    perform public.link_buyer((select id from public.noon_buyers where display_name_ar = 'Old Buyer'), '10000000-0000-0000-0000-000000000004');
    assert false, 'a viewer cannot link buyers';
  exception when raise_exception then null; end;
end $$;
reset role;

-- ---------- loans, salary history, files, settlement (0095) ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c7', false);
set role authenticated;
insert into public.hr_loans (employee_id, amount, installment, start_period) values ('10000000-0000-0000-0000-000000000001', 3000, 1000, '2026-12');
insert into public.hr_salary_changes (employee_id, effective_from, base_salary) values ('10000000-0000-0000-0000-000000000001', '2026-01-01', 6000);
insert into public.hr_documents (employee_id, kind, name, path, expires_on) values ('10000000-0000-0000-0000-000000000001', 'contract', 'عقد.pdf', 'x/docs/a.pdf', '2027-01-10');
reset role;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c8', false);
set role authenticated;
do $$ begin
  assert (select count(*) from public.hr_loans) = 1, 'employee sees his loan';
  assert (select count(*) from public.hr_documents) = 0, 'files are for hr only';
  assert (select count(*) from public.hr_salary_changes) = 1, 'employee sees his salary history';
  begin
    insert into public.hr_loans (employee_id, amount, installment, start_period) values ('10000000-0000-0000-0000-000000000001', 1, 1, '2026-12');
    assert false, 'employee cannot add a loan';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c9', false);
set role authenticated;
do $$ begin
  assert (select count(*) from public.hr_loans) = 0, 'not someone else''s loan';
end $$;
reset role;

-- ---------- notifications, who decided, letters, the change log (0098) ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c8', false);
set role authenticated;
insert into public.hr_requests (id, employee_id, type, start_date, end_date, reason)
values ('20000000-0000-0000-0000-000000000009', '10000000-0000-0000-0000-000000000001', 'annual', '2026-12-30', '2026-12-31', 'سفر');
reset role;
do $$ begin
  assert exists (select 1 from public.notifications where user_id = '00000000-0000-0000-0000-0000000000c7' and code = 'hr_request_new' and resolved_at is null), 'hr gets the new request';
  assert not exists (select 1 from public.notifications where user_id = '00000000-0000-0000-0000-0000000000c8' and code = 'hr_request_new'), 'not the one who asked';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c7', false);
set role authenticated;
update public.hr_requests set status = 'approved', decided_by = auth.uid() where id = '20000000-0000-0000-0000-000000000009';
reset role;
do $$ begin
  assert (select decided_by_name from public.hr_requests where id = '20000000-0000-0000-0000-000000000009') is not null, 'who approved is kept';
  assert exists (select 1 from public.notifications where user_id = '00000000-0000-0000-0000-0000000000c8' and code = 'hr_request_decided'), 'employee hears back';
  assert not exists (select 1 from public.notifications where code = 'hr_request_new' and key = 'hr_req:20000000-0000-0000-0000-000000000009' and resolved_at is null), 'closed for the managers';
  assert exists (select 1 from public.hr_audit_log where tbl = 'hr_requests' and op = 'update' and employee_id = '10000000-0000-0000-0000-000000000001'
                 and details ? 'status' and actor = '00000000-0000-0000-0000-0000000000c7'), 'the change is logged with who did it';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c7', false);
set role authenticated;
insert into public.hr_letters (employee_id, kind, title) values ('10000000-0000-0000-0000-000000000001', 'warning', 'إنذار أول');
do $$ begin
  assert (select count(*) from public.hr_audit('10000000-0000-0000-0000-000000000001')) >= 2, 'hr reads the log';
end $$;
reset role;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c8', false);
set role authenticated;
do $$ begin
  assert (select count(*) from public.hr_letters) = 1, 'employee sees his letter';
  assert (select count(*) from public.hr_audit(null)) = 0, 'employee cannot read the log';
  assert jsonb_typeof(public.hr_my_work()->'tasks') = 'array', 'my work';
end $$;
reset role;
-- the app's «مهامي» (0109): my open tasks with who sent them, and not the ones scheduled for later
insert into public.team_tasks (from_user, to_user, type, note, send_at) values
  ('00000000-0000-0000-0000-0000000000c7', '00000000-0000-0000-0000-0000000000c8', 'مهمة دلوقتي', 'ملاحظة', null),
  ('00000000-0000-0000-0000-0000000000c7', '00000000-0000-0000-0000-0000000000c8', 'مهمة بكرة', null, now() + interval '1 day'),
  ('00000000-0000-0000-0000-0000000000c7', '00000000-0000-0000-0000-0000000000c9', 'مهمة لحد تاني', null, null);
set role authenticated;
do $$ declare w jsonb := public.hr_my_work(); begin
  assert jsonb_array_length(w->'tasks') = 1 and w->'tasks'->0->>'type' = 'مهمة دلوقتي' and w->'tasks'->0->>'note' = 'ملاحظة', 'only my task that is due to show';
  assert jsonb_typeof(w->'work') = 'array', 'section work list';
end $$;
insert into public.push_subscriptions (user_id, endpoint, p256dh, auth) values (auth.uid(), 'https://push.example/1', 'k', 'a');
do $$ begin
  begin
    insert into public.push_subscriptions (user_id, endpoint, p256dh, auth) values ('00000000-0000-0000-0000-0000000000c9', 'https://push.example/2', 'k', 'a');
    assert false, 'not for someone else';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
  assert exists (select 1 from public.notifications where user_id = '00000000-0000-0000-0000-0000000000c8' and code = 'hr_letter'), 'letter notifies';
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
