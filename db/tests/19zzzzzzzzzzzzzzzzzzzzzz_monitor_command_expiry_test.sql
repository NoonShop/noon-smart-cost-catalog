-- Tests for 0126: a command not picked up within 24 hours is dropped, not sent days later.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
do $$
declare d uuid := (select id from monitor.devices where hostname = 'PC-76');
        old_id bigint; new_id bigint; r jsonb;
begin
  update monitor.commands set done_at = now() where device_id = d and done_at is null;
  update monitor.commands set delivered_at = now() where device_id = d and delivered_at is null;
  insert into monitor.commands (device_id, kind, created_at) values (d, 'uninstall', now() - interval '5 days') returning id into old_id;
  insert into monitor.commands (device_id, kind, created_at) values (d, 'screenshot_now', now() - interval '1 hour') returning id into new_id;
  r := public.agent_heartbeat(d, gen_random_uuid(), now(), null, '{}');
  assert jsonb_array_length(r->'commands') = 1, 'only the fresh command: ' || (r->'commands')::text;
  assert (r->'commands'->0->>'id')::bigint = new_id, 'the fresh one';
  assert (select done_at is not null and ok = false and result like 'expired%' and delivered_at is null
            from monitor.commands where id = old_id), 'the old one expired, never delivered';
  r := public.agent_heartbeat(d, gen_random_uuid(), now(), null, '{}');
  assert jsonb_array_length(r->'commands') = 0, 'nothing sent twice';
end $$;
select 'monitor command expiry tests passed';
