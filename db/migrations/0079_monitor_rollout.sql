-- =====================================================================
-- Noon Smart Cost Catalog — 0079: «رقيب» ready for the pilot (2026-12-17)
--
-- 1) What the agent costs each PC: every heartbeat carries `health` (memory and CPU of the service and the
--    collector, free RAM and disk, the local queue). The last one is on the device; a daily roll-up
--    (monitor.device_health_daily) answers «is it really light on the old PCs?» for the pilot week.
-- 2) «ابعت السجلات»: the upload_logs command — the agent answers with the tail of its log files in the next
--    heartbeat (monitor.device_logs, last 5 per device, managers only, opening one is audited).
-- 3) Retention: screenshots older than the policy's screenshot_keep_days (default 90) leave storage and the
--    database; minutes after 400 days, events after 180. The work is handed, a little at a time (≤ 300 files every
--    10 minutes), to the agent Edge Function with a heartbeat reply: it deletes the files and confirms
--    (agent_purge_done). No new job, secret or schedule.
-- 4) Policy checks move to app_private.monitor_policy_valid so later migrations add keys without copying
--    monitor_policy_set again.
-- =====================================================================

alter table monitor.devices add column health jsonb, add column health_at timestamptz;

create table monitor.device_health_daily (
  device_id    uuid not null references monitor.devices(id) on delete cascade,
  day          date not null,                     -- Cairo day
  samples      int not null default 0,            -- heartbeats with a health reading
  cpu_samples  int not null default 0,            -- … with a CPU figure (not the first after a start)
  mem_mb_sum   numeric not null default 0,        -- service + collector
  mem_mb_max   numeric,
  cpu_sum      numeric not null default 0,        -- % of the whole PC, service + collector
  cpu_max      numeric,
  ram_mb       int,
  ram_free_min int,
  disk_free_mb bigint,
  queue_mb_max numeric,
  primary key (device_id, day)
);

create table monitor.device_logs (
  id          bigint generated always as identity primary key,
  device_id   uuid not null references monitor.devices(id) on delete cascade,
  command_id  bigint references monitor.commands(id) on delete set null,
  at          timestamptz not null default now(),
  files       jsonb not null                      -- { "service.log": "…last 64 KB…", … }
);
create index on monitor.device_logs (device_id, at desc);

create table monitor.purge_state (
  id      boolean primary key default true check (id),
  last_at timestamptz not null default '-infinity'
);
insert into monitor.purge_state default values;

alter table monitor.device_health_daily enable row level security;
alter table monitor.device_logs enable row level security;
alter table monitor.purge_state enable row level security;

-- the new company setting (a key of the company policy = a key any level may set)
update monitor.policies set settings = settings || jsonb_build_object('screenshot_keep_days', 90) where scope = 'company';

-- ---------- policy values: one place ----------
create function app_private.monitor_policy_valid(v_s jsonb)
returns boolean language sql immutable set search_path = '' as $$
  select not (
        (v_s ? 'screenshots_per_hour' and not (jsonb_typeof(v_s->'screenshots_per_hour') = 'number'
                                               and (v_s->>'screenshots_per_hour')::numeric between 0 and 30))
     or (v_s ? 'idle_after_seconds' and not (jsonb_typeof(v_s->'idle_after_seconds') = 'number'
                                             and (v_s->>'idle_after_seconds')::numeric between 30 and 3600))
     or (v_s ? 'heartbeat_seconds' and not (jsonb_typeof(v_s->'heartbeat_seconds') = 'number'
                                            and (v_s->>'heartbeat_seconds')::numeric between 30 and 300))
     or (v_s ? 'upload_seconds' and not (jsonb_typeof(v_s->'upload_seconds') = 'number'
                                         and (v_s->>'upload_seconds')::numeric between 30 and 3600))
     or (v_s ? 'screenshot_max_width' and not (jsonb_typeof(v_s->'screenshot_max_width') = 'number'
                                               and (v_s->>'screenshot_max_width')::numeric between 640 and 3840))
     or (v_s ? 'screenshot_quality' and not (jsonb_typeof(v_s->'screenshot_quality') = 'number'
                                             and (v_s->>'screenshot_quality')::numeric between 20 and 95))
     or (v_s ? 'screenshot_keep_days' and not (jsonb_typeof(v_s->'screenshot_keep_days') = 'number'
                                               and (v_s->>'screenshot_keep_days')::numeric between 7 and 365))
     or (v_s ? 'work_start' and not coalesce(v_s->>'work_start' ~ '^([01]\d|2[0-3]):[0-5]\d$', false))
     or (v_s ? 'work_end' and not coalesce(v_s->>'work_end' ~ '^([01]\d|2[0-3]):[0-5]\d$', false)))
$$;
revoke all on function app_private.monitor_policy_valid(jsonb) from public, anon, authenticated;

create or replace function public.monitor_policy_set(p_scope text, p_target bigint, p_settings jsonb)
returns jsonb language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_require('monitor_manage'); v_bad text; v_s jsonb := coalesce(p_settings, '{}');
begin
  if jsonb_typeof(v_s) <> 'object' then raise exception 'الإعدادات لازم تكون object' using errcode = '22023'; end if;
  if p_scope not in ('company', 'group', 'employee') then raise exception 'مستوى مش معروف: %', p_scope using errcode = '22023'; end if;
  select string_agg(k, '، ') into v_bad from jsonb_object_keys(v_s) k where not k = any (app_private.monitor_policy_keys());
  if v_bad is not null then raise exception 'إعدادات مش معروفة: %', v_bad using errcode = '22023'; end if;
  if not app_private.monitor_policy_valid(v_s) then
    raise exception 'قيمة مش مسموحة في الإعدادات' using errcode = '22023';
  end if;
  if p_scope = 'company' then
    if (select count(*) from jsonb_object_keys(v_s)) <> cardinality(app_private.monitor_policy_keys()) then
      raise exception 'إعدادات الشركة لازم تكون كاملة' using errcode = '22023';
    end if;
    update monitor.policies set settings = v_s, updated_at = now(), updated_by = v_me where scope = 'company';
  elsif v_s = '{}' then
    delete from monitor.policies where scope = p_scope and coalesce(group_id, employee_id) = p_target;
  else
    insert into monitor.policies (scope, group_id, employee_id, settings, updated_by)
    values (p_scope, case when p_scope = 'group' then p_target end, case when p_scope = 'employee' then p_target end, v_s, v_me)
    on conflict (scope, coalesce(group_id, 0), coalesce(employee_id, 0))
    do update set settings = excluded.settings, updated_at = now(), updated_by = v_me;
  end if;
  perform app_private.monitor_audit(v_me, 'policy_set', p_scope || ':' || coalesce(p_target::text, ''), v_s);
  return v_s;
end $$;

-- ---------- retention ----------
-- At most every 10 minutes: drops old rows that have no file, and returns up to 300 screenshot paths to delete from
-- storage (their rows go when the Edge Function confirms). null = not now.
create function app_private.monitor_purge_due(p_now timestamptz default now())
returns text[] language plpgsql volatile security definer set search_path = '' as $$
declare v_paths text[];
begin
  perform 1 from monitor.purge_state where last_at < p_now - interval '10 minutes' for update skip locked;
  if not found then return null; end if;
  update monitor.purge_state set last_at = p_now;

  delete from monitor.activity_minutes where minute < p_now - interval '400 days';
  delete from monitor.events where at < p_now - interval '180 days';
  delete from monitor.batches where received_at < p_now - interval '60 days';
  delete from monitor.device_health_daily where day < (p_now - interval '180 days')::date;
  delete from monitor.device_logs where at < p_now - interval '30 days';

  with keep as (   -- each employee's own setting; screenshots of nobody's PC use the company's
    select e.id employee_id, coalesce((app_private.monitor_policy_for(e.id)->>'screenshot_keep_days')::int, 90) days
      from monitor.employees e
    union all
    select null, coalesce((app_private.monitor_policy_for(null)->>'screenshot_keep_days')::int, 90)
  )
  select array_agg(path) into v_paths
    from (select s.path
            from monitor.screenshots s
            join keep k on k.employee_id is not distinct from s.employee_id
           where s.taken_at < p_now - make_interval(days => greatest(k.days, 7))
              or (not s.stored and s.created_at < p_now - interval '2 days')   -- never reached storage
           order by s.taken_at
           limit 300) x;
  return v_paths;
end $$;
revoke all on function app_private.monitor_purge_due(timestamptz) from public, anon, authenticated;

-- the Edge Function deleted these files (or they were never there)
create function public.agent_purge_done(p_paths text[])
returns int language sql volatile security definer set search_path = '' as $$
  with d as (delete from monitor.screenshots where path = any (p_paths) returning 1) select count(*)::int from d
$$;

-- ---------- heartbeat: + health, + logs, + purge ----------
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

  with sent as (
    update monitor.commands set delivered_at = now()
     where device_id = p_device and delivered_at is null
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

revoke all on function public.agent_purge_done(text[]) from public, anon, authenticated;
grant execute on function public.agent_purge_done(text[]) to service_role;

-- ---------- dashboard ----------
create or replace function public.monitor_devices()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_viewer(); v_scope bigint[] := app_private.monitor_scope(v_me);
        v_manage boolean := v_me is null or app_private.team_can(v_me, 'monitor_manage');
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', d.id, 'hostname', d.hostname, 'employee_id', d.employee_id, 'employee', e.full_name, 'group', g.name,
             'os', d.os, 'agent_version', d.agent_version, 'status', d.status, 'ring', d.ring,
             'enrolled_at', d.enrolled_at, 'last_seen_at', d.last_seen_at,
             'online', d.status = 'active' and d.last_seen_at > now() - interval '3 minutes',
             'clock_skew_ms', d.clock_skew_ms,
             'config_ok', d.config_sent = app_private.monitor_config(d.id)->>'version',
             'last_ip', case when v_manage then d.last_ip end,
             'health', d.health, 'health_at', d.health_at,
             -- the last 7 days, for the pilot: average and worst of the agent on this PC
             'health_7d', (select jsonb_build_object('mem_avg', round(sum(mem_mb_sum) / nullif(sum(samples), 0), 1),
                                                      'mem_max', max(mem_mb_max),
                                                      'cpu_avg', round(sum(cpu_sum) / nullif(sum(cpu_samples), 0), 2),
                                                      'cpu_max', max(cpu_max))
                             from monitor.device_health_daily where device_id = d.id and day > current_date - 7 and samples > 0),
             'users', (select coalesce(jsonb_agg(jsonb_build_object('win_sid', u.win_sid, 'win_name', u.win_name,
                                                                    'employee_id', u.employee_id, 'last_seen', u.last_seen)
                                                 order by u.last_seen desc), '[]')
                         from monitor.device_users u where u.device_id = d.id))
           order by d.status, e.full_name nulls first, d.hostname)
      from monitor.devices d
      left join monitor.employees e on e.id = d.employee_id
      left join monitor.groups g on g.id = e.group_id
     where v_scope is null or d.employee_id = any (v_scope)), '[]');
end $$;

create or replace function public.monitor_device_detail(p_device uuid)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_viewer(); d monitor.devices;
        v_manage boolean := v_me is null or app_private.team_can(v_me, 'monitor_manage');
begin
  select * into d from monitor.devices where id = p_device;
  if not found then raise exception 'الجهاز ده مش موجود' using errcode = 'P0002'; end if;
  if not (v_manage or app_private.monitor_sees(v_me, d.employee_id)) then
    raise exception 'الجهاز ده مش في الأقسام اللي بتتابعها' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'device', to_jsonb(d) - 'public_key' - case when v_manage then '' else 'last_ip' end,
    'events', (select coalesce(jsonb_agg(jsonb_build_object('at', at, 'kind', kind, 'data', data) order by at desc), '[]')
                 from (select * from monitor.events where device_id = p_device order by at desc limit 80) x),
    'commands', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'kind', c.kind, 'created_at', c.created_at,
                                                              'by', p.full_name, 'delivered_at', c.delivered_at, 'done_at', c.done_at,
                                                              'ok', c.ok, 'result', c.result) order by c.id desc), '[]')
                   from (select * from monitor.commands where device_id = p_device order by id desc limit 20) c
                   left join public.profiles p on p.id = c.created_by),
    'queue', (select jsonb_build_object('batches_7d', count(*), 'rejected_7d', coalesce(sum(rejected), 0))
                from monitor.batches where device_id = p_device and received_at > now() - interval '7 days'),
    'health_days', (select coalesce(jsonb_agg(jsonb_build_object(
                                      'day', day, 'samples', samples,
                                      'mem_avg', round(mem_mb_sum / nullif(samples, 0), 1), 'mem_max', mem_mb_max,
                                      'cpu_avg', round(cpu_sum / nullif(cpu_samples, 0), 2), 'cpu_max', cpu_max,
                                      'ram_mb', ram_mb, 'ram_free_min', ram_free_min, 'disk_free_mb', disk_free_mb,
                                      'queue_mb_max', queue_mb_max) order by day desc), '[]')
                      from (select * from monitor.device_health_daily where device_id = p_device order by day desc limit 14) h),
    -- the uploaded logs: names and sizes only here; the text through monitor_device_log (managers, audited)
    'logs', case when v_manage then
              (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'at', l.at,
                                                            'files', (select jsonb_object_agg(k, length(v)) from jsonb_each_text(l.files) f(k, v)))
                                         order by l.at desc), '[]')
                 from monitor.device_logs l where l.device_id = p_device) end);
end $$;

create function public.monitor_device_log(p_id bigint)
returns jsonb language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_require('monitor_manage'); l monitor.device_logs;
begin
  select * into l from monitor.device_logs where id = p_id;
  if not found then raise exception 'السجلات دي مش موجودة' using errcode = 'P0002'; end if;
  perform app_private.monitor_audit(v_me, 'logs_viewed', l.device_id::text, jsonb_build_object('id', p_id));
  return jsonb_build_object('id', l.id, 'device_id', l.device_id, 'at', l.at, 'files', l.files);
end $$;
revoke all on function public.monitor_device_log(bigint) from public, anon;
grant execute on function public.monitor_device_log(bigint) to authenticated, service_role;
