-- «رقيب»: what the PCs sent (read-only; the heartbeat try at the end is rolled back)
\pset footer off
\echo '--- devices'
select id, hostname, status, ring, agent_version, employee_id, enrolled_at, last_seen_at, health_at
  from monitor.devices order by enrolled_at;
\echo '--- requests that passed the signature check (nonces), per device'
select device_id, count(*), min(at), max(at) from monitor.nonces group by 1;
\echo '--- batches (uploads)'
select device_id, count(*), sum(minutes) minutes, sum(events) events, sum(rejected) rejected, max(received_at) last
  from monitor.batches group by 1;
\echo '--- events'
select device_id, kind, count(*), max(at) last from monitor.events group by 1, 2 order by 1, 4 desc;
\echo '--- minutes'
select device_id, count(*), min(minute), max(minute) from monitor.activity_minutes group by 1;
\echo '--- breaks and answers'
select id, kind, reason, source, started_at, ended_at, auto_ended from monitor.away_periods order by started_at desc limit 10;
\echo '--- a heartbeat, like the PC sends it (rolled back)'
begin;
do $$
declare d uuid; r jsonb;
begin
  for d in select id from monitor.devices where status = 'active' loop
    begin
      perform set_config('request.jwt.claim.role', 'service_role', true);
      r := public.agent_heartbeat(d, gen_random_uuid(), now(), '1.2.3.4', jsonb_build_object(
        'agent_version', '1.0.1', 'hostname', 'TEST', 'os', 'Windows 10 Pro', 'local_time', (extract(epoch from now()) * 1000)::bigint,
        'boot_time', (extract(epoch from now()) * 1000)::bigint - 3600000, 'config_version', null, 'collector', 'running',
        'queue_minutes', 0, 'queue_shots', 0, 'session', jsonb_build_object('id', 1, 'sid', 'S-1-5-21-1', 'user', 'PC\u'),
        'done_commands', '[]'::jsonb,
        'health', jsonb_build_object('svc_mb', 5.2, 'svc_cpu', 0.1, 'col_mb', 9.1, 'col_cpu', 0.3, 'ram_mb', 8000, 'ram_free_mb', 3000,
                                     'disk_free_mb', 50000, 'queue_mb', 0.0, 'cores', 4)));
      raise notice 'heartbeat OK for %: %', d, left(r::text, 300);
    exception when others then
      raise notice 'heartbeat FAILED for %: % (%)', d, sqlerrm, sqlstate;
    end;
  end loop;
end $$;
rollback;
