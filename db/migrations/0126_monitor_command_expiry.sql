-- «رقيب»: a command a PC has not picked up within 24 hours is dropped (done, not ok, «expired»), not sent days later.
-- A manager once sent «uninstall» to a PC that was down; when it came back five days later, after being repaired,
-- it uninstalled itself. agent_heartbeat as in 0079, plus the expiry just before the commands are handed out.
create or replace function public.agent_heartbeat(p_device uuid, p_nonce uuid, p_ts timestamptz, p_ip text, p_body jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare d monitor.devices; v_cmds jsonb; v_cfg jsonb; v_skew bigint; v_local text := p_body->>'local_time';
        v_h jsonb := case when jsonb_typeof(p_body->'health') = 'object' and length((p_body->'health')::text) <= 2000
                          then p_body->'health' end;
        v_logs jsonb := p_body->'logs';
        v_mem numeric; v_cpu numeric; v_purge text[];
  c_num constant text := '^-?\d{1,9}(\.\d+)?$';
begin
  d := app_private.monitor_auth(p_device, p_nonce, p_ts);
  if v_local ~ '^\d{10,14}$' then
    v_skew := v_local::bigint - (extract(epoch from now()) * 1000)::bigint;
  end if;
  update monitor.devices set
    last_seen_at  = now(),
    last_ip       = left(p_ip, 64),
    agent_version = coalesce(left(p_body->>'agent_version', 20), agent_version),
    os            = coalesce(left(p_body->>'os', 200), os),
    hostname      = coalesce(nullif(left(btrim(coalesce(p_body->>'hostname', '')), 100), ''), hostname),
    boot_at       = case when p_body->>'boot_time' ~ '^\d{10,14}$'
                         then to_timestamp((p_body->>'boot_time')::bigint / 1000.0) else boot_at end,
    clock_skew_ms = coalesce(v_skew, clock_skew_ms),
    config_sent   = coalesce(left(p_body->>'config_version', 64), config_sent),
    health        = coalesce(v_h, health),
    health_at     = case when v_h is not null then now() else health_at end
  where id = p_device;

  if v_skew is not null and abs(v_skew) > 120000 and abs(coalesce(d.clock_skew_ms, 0)) <= 120000 then
    insert into monitor.events (device_id, at, kind, data) values (p_device, now(), 'clock_skew', jsonb_build_object('skew_ms', v_skew));
  end if;

  -- the day's roll-up (numbers only; anything else in the object is ignored)
  if v_h is not null then
    v_mem := case when coalesce(v_h->>'svc_mb', '') ~ c_num then (v_h->>'svc_mb')::numeric end;
    if v_mem is not null and coalesce(v_h->>'col_mb', '') ~ c_num then v_mem := v_mem + (v_h->>'col_mb')::numeric; end if;
    v_cpu := case when coalesce(v_h->>'svc_cpu', '') ~ c_num then (v_h->>'svc_cpu')::numeric end;
    if v_cpu is not null and coalesce(v_h->>'col_cpu', '') ~ c_num then v_cpu := v_cpu + (v_h->>'col_cpu')::numeric; end if;
    if v_mem is not null then
      insert into monitor.device_health_daily as h (device_id, day, samples, cpu_samples, mem_mb_sum, mem_mb_max, cpu_sum, cpu_max,
                                                    ram_mb, ram_free_min, disk_free_mb, queue_mb_max)
      values (p_device, (now() at time zone 'Africa/Cairo')::date, 1, (v_cpu is not null)::int, v_mem, v_mem,
              coalesce(v_cpu, 0), v_cpu,
              case when coalesce(v_h->>'ram_mb', '') ~ '^\d{1,9}$' then (v_h->>'ram_mb')::int end,
              case when coalesce(v_h->>'ram_free_mb', '') ~ '^\d{1,9}$' then (v_h->>'ram_free_mb')::int end,
              case when coalesce(v_h->>'disk_free_mb', '') ~ '^\d{1,12}$' then (v_h->>'disk_free_mb')::bigint end,
              case when coalesce(v_h->>'queue_mb', '') ~ c_num then (v_h->>'queue_mb')::numeric end)
      on conflict (device_id, day) do update set
        samples      = h.samples + 1,
        cpu_samples  = h.cpu_samples + excluded.cpu_samples,
        mem_mb_sum   = h.mem_mb_sum + excluded.mem_mb_sum,
        mem_mb_max   = greatest(h.mem_mb_max, excluded.mem_mb_max),
        cpu_sum      = h.cpu_sum + excluded.cpu_sum,
        cpu_max      = greatest(h.cpu_max, excluded.cpu_max),
        ram_mb       = coalesce(excluded.ram_mb, h.ram_mb),
        ram_free_min = least(h.ram_free_min, excluded.ram_free_min),
        disk_free_mb = coalesce(excluded.disk_free_mb, h.disk_free_mb),
        queue_mb_max = greatest(h.queue_mb_max, excluded.queue_mb_max);
    end if;
  end if;

  -- the answer to «ابعت السجلات»: only for a command this device was really sent
  if jsonb_typeof(v_logs) = 'object' and jsonb_typeof(v_logs->'files') = 'object' and length((v_logs->'files')::text) <= 1500000
     and coalesce(v_logs->>'command', '') ~ '^\d{1,18}$'
     and exists (select 1 from monitor.commands c where c.id = (v_logs->>'command')::bigint and c.device_id = p_device
                    and c.kind = 'upload_logs' and c.delivered_at is not null)
     and not exists (select 1 from monitor.device_logs l where l.command_id = (v_logs->>'command')::bigint) then
    insert into monitor.device_logs (device_id, command_id, files) values (p_device, (v_logs->>'command')::bigint, v_logs->'files');
    delete from monitor.device_logs where device_id = p_device
       and id not in (select id from monitor.device_logs where device_id = p_device order by at desc limit 5);
  end if;

  update monitor.commands c set done_at = now(), ok = coalesce((x->>'ok')::boolean, false), result = left(x->>'result', 2000)
    from jsonb_array_elements(case when jsonb_typeof(p_body->'done_commands') = 'array' then p_body->'done_commands' else '[]' end) x
   where c.device_id = p_device and c.done_at is null and (x->>'id') ~ '^\d{1,18}$' and c.id = (x->>'id')::bigint;

  update monitor.commands set done_at = now(), ok = false, result = 'expired: not picked up within 24 hours'
   where device_id = p_device and delivered_at is null and done_at is null and created_at < now() - interval '24 hours';

  with sent as (
    update monitor.commands set delivered_at = now()
     where device_id = p_device and delivered_at is null and done_at is null
    returning id, kind, payload)
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'kind', kind, 'payload', payload) order by id), '[]') into v_cmds from sent;

  delete from monitor.nonces where device_id = p_device and at < now() - interval '15 minutes';
  v_cfg := app_private.monitor_config(p_device);
  v_purge := app_private.monitor_purge_due();
  return jsonb_build_object('server_time', (extract(epoch from now()) * 1000)::bigint,
                            'config_version', v_cfg->>'version',
                            'commands', v_cmds,
                            'update', app_private.monitor_release_for(p_device))
         -- for the Edge Function only (it removes the key before answering the PC)
         || case when v_purge is not null then jsonb_build_object('purge', to_jsonb(v_purge)) else '{}' end;
end $$;
