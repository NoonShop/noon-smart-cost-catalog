-- Tests for 0099: «جهازي» — a person sees their own «رقيب» days, nobody else's, and no suspicious minutes.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;

select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000ab06', false);   -- سارة (followed, worked 2026-01-05)
set role authenticated;
do $$
declare j jsonb := public.monitor_me('2026-01-04', '2026-01-10');
        d jsonb := (select x from jsonb_array_elements(j->'days') x where x->>'day' = '2026-01-05');
begin
  assert (j->>'followed')::boolean, 'she is followed';
  assert jsonb_array_length(j->'days') = 7, 'one row a day: ' || jsonb_array_length(j->'days');
  assert (d->>'work')::int > 0 and d->>'first' is not null, 'her Monday: ' || coalesce(d::text, 'null');
  assert not (d ? 'suspicious') and not (j::text like '%suspicious%'), 'no suspicious minutes shown';
  assert j->'collects' ? 'screenshots_per_hour' and jsonb_typeof(j->'devices') = 'array', 'what is collected and her PCs';
  assert not (j::text like '%screenshot_path%') and not (j::text like '%monitor-shots%'), 'never screenshots';
  begin perform public.monitor_me('2026-01-01', '2026-04-01'); assert false, 'a range over 62 days';
  exception when invalid_parameter_value then null; end;
  -- she cannot read the dashboard's functions
  begin perform public.monitor_attendance('2026-01-04', '2026-01-10'); assert false, 'not the team''s attendance';
  exception when insufficient_privilege then null; end;
end $$;
-- someone not followed: just «not followed»
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000ab01', false);   -- أحمد (followed, 19s)
do $$ begin
  assert (public.monitor_me()->>'followed')::boolean, 'أحمد is followed';
end $$;
reset role;
update monitor.employees set active = false where profile_id = '00000000-0000-0000-0000-00000000ab01';
set role authenticated;
do $$ begin
  assert public.monitor_me() = '{"followed": false}', 'not followed: nothing else';
end $$;
reset role;
update monitor.employees set active = true where profile_id = '00000000-0000-0000-0000-00000000ab01';

select '19zzzzz my PC: ok';
