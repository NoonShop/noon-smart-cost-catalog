-- =====================================================================
-- Tests for 0112: approving a month records what each loan actually got; reopening removes it.
-- =====================================================================
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
select set_config('request.jwt.claim.role', '', false);

do $$
declare e uuid; l1 uuid; l2 uuid;
begin
  insert into public.hr_employees (code, full_name) values ('LOAN-T1', 'loan test') returning id into e;
  insert into public.hr_loans (employee_id, amount, installment, start_period) values (e, 9000, 5000, '2031-01') returning id into l1;
  insert into public.hr_loans (employee_id, amount, installment, start_period) values (e, 1000, 500, '2031-01') returning id into l2;

  insert into public.hr_payroll_runs (period_key, data) values ('2031-01', jsonb_build_object('lines', jsonb_build_array(
    jsonb_build_object('employee_id', e, 'net', 0, 'loan_lines', jsonb_build_array(
      jsonb_build_object('id', l1, 'due', 5000, 'taken', 3600), jsonb_build_object('id', l2, 'due', 500, 'taken', 0))))));
  assert (select paid from public.hr_loans where id = l1) = '{"2031-01": 3600}', 'taken recorded';
  assert (select paid from public.hr_loans where id = l2) = '{"2031-01": 0}', 'nothing taken is recorded as 0';

  -- re-approve with other numbers: replaced, not added
  update public.hr_payroll_runs set data = jsonb_build_object('lines', jsonb_build_array(
    jsonb_build_object('employee_id', e, 'loan_lines', jsonb_build_array(jsonb_build_object('id', l1, 'due', 5000, 'taken', 5000)))))
   where period_key = '2031-01';
  assert (select paid from public.hr_loans where id = l1) = '{"2031-01": 5000}', 're-approval replaces';
  assert (select paid from public.hr_loans where id = l2) = '{}', 'a loan no longer in the run is cleared';

  -- an older run without loan_lines does not touch anything
  insert into public.hr_payroll_runs (period_key, data) values ('2030-12', '{"lines": [{"net": 1}]}');
  assert (select paid from public.hr_loans where id = l1) = '{"2031-01": 5000}', 'runs without loan_lines leave loans alone';

  -- reopen
  delete from public.hr_payroll_runs where period_key = '2031-01';
  assert (select paid from public.hr_loans where id = l1) = '{}', 'reopening removes the record';
  delete from public.hr_payroll_runs where period_key = '2030-12';
  delete from public.hr_employees where id = e;
end $$;
\echo 'HR loan paid tests passed'
