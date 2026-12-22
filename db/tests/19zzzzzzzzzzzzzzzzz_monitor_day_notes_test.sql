-- Tests for 0116: notes on an employee's day. The manager a1 writes on كريم's yesterday; e1 (no monitoring) may not.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
select set_config('test.k', (select id::text from monitor.employees where profile_id = '00000000-0000-0000-0000-00000000ab09'), false);
select set_config('request.jwt.claim.role', 'authenticated', false), set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;

do $$
declare k bigint := current_setting('test.k')::bigint; y date := (now() at time zone 'Africa/Cairo')::date - 1; id bigint; j jsonb;
begin
  id := public.monitor_day_note_add(k, y, '  اتكلمت معاه عن التأخير  ');
  j := public.monitor_day_notes(k, y - 7, y);
  assert jsonb_array_length(j) = 1 and j->0->>'body' = 'اتكلمت معاه عن التأخير' and (j->0->>'mine')::boolean and (j->0->>'can_delete')::boolean, 'listed: ' || j::text;
  begin perform public.monitor_day_note_add(k, y + 5, 'بكرة'); assert false, 'future day';
  exception when invalid_parameter_value then null; end;
  begin perform public.monitor_day_note_add(k, y, '   '); assert false, 'empty';
  exception when invalid_parameter_value then null; end;
  perform set_config('test.note', id::text, false);
end $$;

-- someone without monitoring may not read or write
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e1', false);
do $$
declare k bigint := current_setting('test.k')::bigint;
begin
  begin perform public.monitor_day_notes(k, current_date - 7, current_date); assert false, 'no read';
  exception when insufficient_privilege then null; end;
  begin perform public.monitor_day_note_delete(current_setting('test.note')::bigint); assert false, 'no delete';
  exception when insufficient_privilege then null; end;
end $$;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$
declare k bigint := current_setting('test.k')::bigint;
begin
  perform public.monitor_day_note_delete(current_setting('test.note')::bigint);
  assert jsonb_array_length(public.monitor_day_notes(k, current_date - 30, current_date)) = 0, 'deleted';
end $$;
reset role;
do $$ begin
  assert (select count(*) from monitor.audit_log where action in ('day_note_add', 'day_note_delete')) >= 2, 'audited';
end $$;
select set_config('request.jwt.claim.role', '', false), set_config('request.jwt.claim.sub', '', false);
select '19zzzzzzzzzzzzzzzzz day notes: ok';
