-- =====================================================================
-- Tests for 0105: the first punch of each fingerprint number, read under the punches' own permissions.
-- =====================================================================
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
select set_config('request.jwt.claim.role', '', false);

insert into public.hr_punches (device_sn, device_user_id, punched_at) values
  ('FP-SN', 'FP-T1', '2026-03-05 09:01'), ('FP-SN', 'FP-T1', '2026-02-10 08:55'), ('FP-SN', 'FP-T1', '2026-06-01 09:00'),
  ('FP-SN2', 'FP-T1', '2026-01-20 09:00')
on conflict do nothing;

do $$ begin
  assert (select first_day from public.hr_first_punches() where device_sn = 'FP-SN' and device_user_id = 'FP-T1') = '2026-02-10', 'min per device';
  assert (select first_day from public.hr_first_punches() where device_sn = 'FP-SN2' and device_user_id = 'FP-T1') = '2026-01-20', 'other device apart';
  assert (select prosecdef from pg_proc where oid = 'public.hr_first_punches()'::regprocedure) = false, 'security invoker';
end $$;

-- HR sees everyone
select set_config('request.jwt.claim.role', 'authenticated', false), set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$ begin assert exists (select 1 from public.hr_first_punches() where device_user_id = 'FP-T1'), 'HR sees all numbers'; end $$;
reset role;

-- an employee sees only their own numbers
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e1', false);
set role authenticated;
do $$ begin assert not exists (select 1 from public.hr_first_punches() where device_user_id = 'FP-T1'), 'employee does not see others'; end $$;
do $$ begin insert into public.hr_punches (device_sn, device_user_id, punched_at) values ('FP-SN', 'FP-T9', '2026-03-05 09:01');
  raise exception 'employee wrote a punch'; exception when insufficient_privilege then null; end $$;
reset role;
-- 0129: «is this HR?» is asked once per query, not once per punch
do $$ begin assert (select qual like '%SELECT app_private.hr_is_manager()%' from pg_policies where tablename = 'hr_punches' and policyname = 'hr_punches_read'), 'asked once'; end $$;
select set_config('request.jwt.claim.role', '', false);
\echo 'HR first punch tests passed'
