-- agent/tests/e2e.sh: an admin, one employee and an enrollment code for them
insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000a1', 'admin@e2e');
update public.profiles set role = 'admin', active = true where email = 'admin@e2e';
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false),
       set_config('request.jwt.claim.role', 'authenticated', false);
create table e2e_code as
  select public.monitor_enroll_code_create(public.monitor_employee_save(null, 'موظف تجربة'))->>'code' as v;
