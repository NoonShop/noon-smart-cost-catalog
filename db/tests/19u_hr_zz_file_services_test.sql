-- =====================================================================
-- Tests for 0124: employee file, service requests, complaints, policies, reviews, trainings, daily reminder.
-- Uses the people of 19u_hr_test. Rolled back.
-- =====================================================================
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
begin;
select set_config('request.jwt.claim.role', '', true), set_config('request.jwt.claim.sub', '', true);
delete from public.hr_payroll_runs; delete from public.notifications; delete from public.hr_loans; delete from public.hr_adjustments;
update public.hr_employees set active = true where id in ('10000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000002');
select set_config('t.today', (now() at time zone 'Africa/Cairo')::date::text, true);

select set_config('request.jwt.claim.role', 'authenticated', true), set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c8', true);
set local role authenticated;
do $$ declare d date := current_setting('t.today')::date; e uuid := '10000000-0000-0000-0000-000000000001'; v uuid; begin
  -- nothing can be written directly
  begin insert into public.hr_services (employee_id, kind, status) values (e, 'loan', 'approved'); assert false, 'service'; exception when insufficient_privilege then null; end;
  begin insert into public.hr_employee_info (employee_id) values (e); assert false, 'info'; exception when insufficient_privilege then null; end;
  begin insert into public.hr_reviews (employee_id, title) values (e, 'xx'); assert false, 'review'; exception when insufficient_privilege then null; end;
  begin insert into public.hr_policies (title, body) values ('xx', 'xx'); assert false, 'policy'; exception when insufficient_privilege then null; end;
  begin insert into public.hr_trainings (employee_id, title, start_on) values (e, 'xx', d); assert false, 'training'; exception when insufficient_privilege then null; end;
  -- his file: the national id and the pay account once
  begin perform public.hr_save_my_file('{"national_id":"123"}'); assert false, 'bad id'; exception when raise_exception then null; end;
  perform public.hr_save_my_file('{"national_id":"29001011234567","birth_date":"1990-01-01","pay_method":"instapay","pay_account":"a@instapay","address":"القاهرة"}');
  begin perform public.hr_save_my_file('{"national_id":"29001011234567","pay_method":"instapay","pay_account":"b@instapay"}'); assert false, 'account locked'; exception when raise_exception then null; end;
  begin perform public.hr_save_my_file('{"national_id":"29001011234568","pay_method":"instapay","pay_account":"a@instapay"}'); assert false, 'id locked'; exception when raise_exception then null; end;
  perform public.hr_save_my_file('{"national_id":"29001011234567","birth_date":"1990-01-01","pay_method":"instapay","pay_account":"a@instapay","address":"الجيزة","contract_end":"2030-01-01","manager_id":"10000000-0000-0000-0000-000000000002"}');
  assert (select address = 'الجيزة' and contract_end is null and manager_id is null from public.hr_employee_info), 'the contract and the manager stay HR''s';
  -- services
  begin perform public.hr_service_add('loan', '{"amount":"3000"}'); assert false, 'needs an installment'; exception when raise_exception then null; end;
  begin perform public.hr_service_add('expense', '{"amount":"100"}'); assert false, 'needs a day'; exception when raise_exception then null; end;
  begin perform public.hr_service_add('expense', jsonb_build_object('amount', 100, 'on_date', d, 'file_path', 'someone/else.jpg')); assert false, 'not his file'; exception when raise_exception then null; end;
  begin perform public.hr_service_add('other', '{"details":"باسم حد"}', '10000000-0000-0000-0000-000000000002'); assert false, 'for another'; exception when insufficient_privilege then null; end;
  perform set_config('t.loan', public.hr_service_add('loan', '{"amount":"3000","installment":"1000","details":"ظرف"}')::text, true);
  perform set_config('t.exp', public.hr_service_add('expense', jsonb_build_object('amount', 250.5, 'on_date', d, 'subtype', 'مواصلات'))::text, true);
  perform set_config('t.exp2', public.hr_service_add('expense', jsonb_build_object('amount', 90, 'on_date', d))::text, true);
  perform set_config('t.cert', public.hr_service_add('certificate', '{"subtype":"مفردات مرتب","to_whom":"البنك"}')::text, true);
  v := public.hr_service_add('other', '{"details":"كارت شخصي"}'); perform public.hr_service_cancel(v);
  begin perform public.hr_service_cancel(v); assert false, 'cancelled once'; exception when raise_exception then null; end;
  begin perform public.hr_service_decide(current_setting('t.loan')::uuid, true); assert false, 'decide own'; exception when insufficient_privilege then null; end;
  -- complaints
  perform public.hr_complaint_add('complaint', 'التكييف مش شغال');
  perform public.hr_complaint_add('suggestion', 'نعمل يوم ترفيهي', true);
  assert (select count(*) from public.hr_complaints) = 1, 'he sees the one with his name only';
  begin delete from public.hr_complaints; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
  assert (select count(*) from public.hr_complaints) = 2, 'an employee deletes nothing';
  assert not exists (select 1 from public.hr_audit_log where details::text like '%يوم ترفيهي%' or tbl = 'hr_complaints'), 'no trace of who wrote it';
  assert (select count(*) from public.notifications where code = 'hr_service_new' and resolved_at is null) = 4 * (select count(*) from app_private.hr_managers()), 'HR is told';
  assert exists (select 1 from public.notifications where code = 'hr_complaint_new' and title = 'اقتراح جديد من غير اسم'), 'anonymous';
  -- this month is approved already: the money goes to the next one
  insert into public.hr_payroll_runs (period_key, data) values (app_private.hr_period_key(current_setting('t.today')::date), '{"lines":[]}');
end $$;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c7', true);
set local role authenticated;
do $$ declare d date := current_setting('t.today')::date; e uuid := '10000000-0000-0000-0000-000000000001'; o uuid := '10000000-0000-0000-0000-000000000002'; v uuid; begin
  begin perform public.hr_service_decide(current_setting('t.loan')::uuid, true, null, 2000, 5000); assert false, 'installment over the loan'; exception when raise_exception then null; end;
  perform public.hr_service_decide(current_setting('t.loan')::uuid, true, null, 2000, 500);
  begin perform public.hr_service_decide(current_setting('t.loan')::uuid, false); assert false, 'decided once'; exception when raise_exception then null; end;
  assert (select amount || '|' || installment from public.hr_loans where employee_id = e) = '2000.00|500.00', 'the loan is made with what HR approved';
  perform public.hr_service_decide(current_setting('t.exp')::uuid, true);
  perform public.hr_service_decide(current_setting('t.exp2')::uuid, true, null, null, null, 'cash');
  perform public.hr_service_decide(current_setting('t.cert')::uuid, false, 'كلمني');
  assert (select count(*) || '|' || max(kind) || '|' || sum(amount) from public.hr_adjustments) = '1|expense|250.50', 'one goes with the pay, the cash one does not';
  assert (select count(distinct period_key) = 1 from (select start_period period_key from public.hr_loans union all select period_key from public.hr_adjustments) x), 'same month';
  -- the file
  insert into public.hr_employee_info (employee_id, manager_id) values (o, e);
  begin update public.hr_employee_info set manager_id = o where employee_id = e; assert false, 'a loop'; exception when raise_exception then null; end;
  update public.hr_employee_info set contract_end = d + 14, birth_date = d - 10000 where employee_id = e;
  -- complaints
  assert (select count(*) from public.hr_complaints) = 2, 'HR sees both';
  select id into v from public.hr_complaints where employee_id is not null; perform public.hr_complaint_reply(v, 'اتصلح');
  select id into v from public.hr_complaints where employee_id is null; perform public.hr_complaint_reply(v, 'فكرة حلوة');
  -- policies, reviews, trainings
  insert into public.hr_policies (title, body) values ('لايحة الحضور', 'الميعاد 9') returning id into v; perform set_config('t.pol', v::text, true);
  insert into public.hr_reviews (employee_id, title, total, hr_note) values (e, 'ربع سنوي', 82, 'سر') returning id into v; perform set_config('t.rev', v::text, true);
  insert into public.hr_trainings (employee_id, title, start_on) values (e, 'خدمة عملاء', d + 3);
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c8', true);
do $$ begin
  assert (select count(*) from public.hr_my_reviews()) = 0, 'a draft is hidden';
  assert not exists (select 1 from public.hr_reviews), 'the table itself stays closed (HR''s note)';
  assert (select count(*) from public.hr_trainings) = 1 and (select count(*) from public.hr_policies) = 1 and (select count(*) from public.hr_employee_info) = 1, 'his own only';
  perform public.hr_policy_read(current_setting('t.pol')::uuid); perform public.hr_policy_read(current_setting('t.pol')::uuid);
  assert (select count(*) from public.hr_policy_reads) = 1, 'read once';
end $$;
reset role;
do $$ declare c8 uuid := '00000000-0000-0000-0000-0000000000c8'; begin
  assert (select count(*) from public.hr_loans) = 1 and (select start_period from public.hr_loans) > app_private.hr_period_key(current_setting('t.today')::date), 'the approved month is left alone';
  assert (select count(*) from public.notifications where user_id = c8 and code = 'hr_service_decided') = 4, 'answered';
  assert (select count(*) from public.notifications where user_id = c8 and code = 'hr_complaint_reply') = 1, 'the reply reaches him';
  assert not exists (select 1 from public.notifications where code in ('hr_service_new', 'hr_complaint_new') and resolved_at is null), 'all closed';
  assert not exists (select 1 from public.notifications where user_id = c8 and code = 'hr_policy' and resolved_at is null), 'read closes it';
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c7', true);
  update public.hr_policies set version = 2;
  assert (select count(*) from public.notifications where user_id = c8 and code = 'hr_policy' and resolved_at is null) = 1, 'a new version is read again';
  update public.hr_reviews set status = 'final';
  assert (select count(*) from public.notifications where user_id = c8 and code = 'hr_review_ready') = 1, 'the review is ready';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c8', true);
set local role authenticated;
do $$ begin
  assert (select total from public.hr_my_reviews()) = 82, 'his review';
  perform public.hr_review_ack(current_setting('t.rev')::uuid, 'شكراً');
  begin perform public.hr_review_ack(current_setting('t.rev')::uuid); assert false, 'once'; exception when raise_exception then null; end;
end $$;
reset role;
-- the morning summary: at 10, once a day
do $$ declare t timestamptz := (current_setting('t.today')::date + time '08:00') at time zone 'Africa/Cairo'; n int; begin
  update public.hr_employee_info set birth_date = (to_char(current_setting('t.today')::date, '"2000"-MM-DD'))::date where employee_id = '10000000-0000-0000-0000-000000000002';
  perform app_private.hr_daily_alerts(t); assert not exists (select 1 from public.notifications where code = 'hr_daily'), 'not before 10';
  perform app_private.hr_daily_alerts(t + interval '2 hours'); perform app_private.hr_daily_alerts(t + interval '3 hours');
  select count(*) into n from public.notifications where code = 'hr_daily' and body like '%عقود بتخلص%' and body like '%عيد ميلاد%';
  assert n = (select count(*) from app_private.hr_managers()) and n > 0, 'once, with the contract (14 days left) and the birthday';
end $$;
rollback;
\echo 'hr file and services tests passed'
