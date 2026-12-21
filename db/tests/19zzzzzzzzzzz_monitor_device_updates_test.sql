-- Tests for 0107: the devices page shows the offered release and today's failed tries. PC-K.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
select set_config('request.jwt.claim.role', 'service_role', false), set_config('request.jwt.claim.sub', '', false);

do $$
declare dev uuid := '00000000-0000-0000-0000-00000000d0a9'; v_old text; v_ring text; u jsonb;
begin
  select agent_version, ring into v_old, v_ring from monitor.devices where id = dev;
  update monitor.devices set agent_version = '8.0.0', ring = 'stable' where id = dev;
  insert into monitor.releases (version, ring, rollout_percent, url, sha256, size, signature)
  values ('9.0.0', 'stable', 100, 'https://example.test/a.msi', repeat('a', 64), 100, 'sig');
  insert into monitor.events (device_id, at, kind, data) values
    (dev, now() - interval '2 minutes', 'update_failed', '{"to": "9.0.0", "why": "old reason"}'),
    (dev, now() - interval '1 minute', 'update_failed', '{"to": "9.0.0", "why": "download: HTTP 502"}');

  u := (select x->'update' from jsonb_array_elements(public.monitor_devices()) x where x->>'id' = dev::text);
  assert u->>'offered' = '9.0.0' and (u->>'failures_today')::int = 2 and u->>'why' = 'download: HTTP 502', 'update: ' || coalesce(u::text, 'null');

  update monitor.devices set agent_version = '9.0.0' where id = dev;
  u := (select x->'update' from jsonb_array_elements(public.monitor_devices()) x where x->>'id' = dev::text);
  assert u->>'offered' is null, 'up to date: nothing offered';

  delete from monitor.events where device_id = dev and kind = 'update_failed' and at > now() - interval '5 minutes';
  delete from monitor.releases where version = '9.0.0';
  update monitor.devices set agent_version = v_old, ring = v_ring where id = dev;
end $$;
select set_config('request.jwt.claim.role', '', false);
select '19zzzzzzzzzzz device updates: ok';
