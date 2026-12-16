-- =====================================================================
-- Noon Smart Cost Catalog — 0075: «رقيب» employee PC monitoring, core (2026-12-16)
--
-- A small Windows agent on each employee PC sends, every few minutes, one row per minute (mouse / key COUNTS only,
-- never what was typed; how many of them were injected by software; foreground app and window title), events
-- (logon, lock, sleep, update …), a heartbeat every minute and a few screenshots per hour.
--
--   * Everything lives in schema «monitor», which PostgREST does not expose: the agent reaches it only through the
--     agent-* Edge Functions (service_role → public.agent_* below), the dashboard only through public.monitor_*
--     functions that check permissions. RLS is on with no policies, so the tables are closed to everyone else.
--   * Each device has its own Ed25519 key (made on the PC at enrollment); the Edge Function checks every request's
--     signature, and the functions here refuse a reused nonce or a timestamp more than 10 minutes off.
--   * Who sees what: five new permissions. Admin has them all; an editor only those the admin gives;
--     a viewer never (monitoring data is not for everyone who can read the catalog). An employee never sees
--     their own data. «monitor_view_group» = only the employees of the groups this person supervises.
--   * The policy (how many screenshots, idle time, work hours …) is company → group → employee, merged here,
--     and the agent picks the change up from the heartbeat's config_version.
--   * Updates: releases with a ring (pilot / stable) and a rollout percentage; a device gets a release only if it
--     falls inside the percentage (stable hash of its id).
--   * monitor.audit_log is append-only (like every other log here).
-- =====================================================================

create schema monitor;
revoke all on schema monitor from public;

-- ---------- permissions ----------
create or replace function app_private.all_permissions()
returns text[] language sql immutable set search_path = '' as $$
  select array['import', 'sync_catalog', 'sync_product', 'edit_details',
               'edit_quantity_discount', 'manual_cost', 'noon_price', 'team_send', 'team_work', 'team_manage',
               'monitor_view_all', 'monitor_view_group', 'monitor_screenshots', 'monitor_alerts', 'monitor_manage']
$$;
revoke all on function app_private.all_permissions() from public, anon, authenticated;

create or replace function app_private.permission_label(p_permission text)
returns text language sql immutable set search_path = '' as $$
  select case p_permission
    when 'import'                 then 'استيراد كتالوج Noon'
    when 'sync_catalog'           then 'مزامنة الكتالوج كله من Odoo'
    when 'sync_product'           then 'مزامنة منتج واحد'
    when 'edit_details'           then 'تعديل بيانات المنتج'
    when 'edit_quantity_discount' then 'تعديل عدد القطع والخصم'
    when 'manual_cost'            then 'التكلفة اليدوية'
    when 'noon_price'             then 'تعديل سعر Noon'
    when 'team_send'              then 'يبعت مهام للفريق'
    when 'team_work'              then 'يستلم مهام ويشتغل عليها'
    when 'team_manage'            then 'يتابع ويدير كل مهام الفريق'
    when 'monitor_view_all'       then 'يشوف متابعة أجهزة كل الموظفين'
    when 'monitor_view_group'     then 'يشوف متابعة موظفين أقسامه بس'
    when 'monitor_screenshots'    then 'يشوف لقطات الشاشة'
    when 'monitor_alerts'         then 'يراجع تنبيهات التلاعب'
    when 'monitor_manage'         then 'يدير الأجهزة والسياسات والتحديثات'
    else p_permission
  end
$$;
revoke all on function app_private.permission_label(text) from public, anon, authenticated;

alter table public.profiles drop constraint profiles_permissions_known;
alter table public.profiles add constraint profiles_permissions_known check (permissions <@ app_private.all_permissions());
-- nobody gets a monitor_* permission by default: the admin gives it

-- ---------- tables ----------
create table monitor.groups (
  id     bigint generated always as identity primary key,
  name   text not null unique check (length(btrim(name)) between 2 and 60),
  active boolean not null default true,
  sort   int not null default 0
);

create table monitor.group_supervisors (
  group_id bigint not null references monitor.groups(id) on delete cascade,
  user_id  uuid not null references public.profiles(id) on delete cascade,
  primary key (group_id, user_id)
);

create table monitor.employees (
  id          bigint generated always as identity primary key,
  full_name   text not null check (length(btrim(full_name)) between 2 and 100),
  code        text unique,                                         -- HR code, optional
  group_id    bigint references monitor.groups(id) on delete set null,
  profile_id  uuid unique references public.profiles(id) on delete set null,   -- if they also use the site
  active      boolean not null default true,
  consent_at  date,                                                -- signed the monitoring consent form
  notes       text,
  created_at  timestamptz not null default now()
);

create table monitor.devices (
  id            uuid primary key default gen_random_uuid(),
  employee_id   bigint references monitor.employees(id) on delete set null,  -- whoever uses it by default
  hostname      text not null,
  os            text,
  agent_version text,
  public_key    bytea not null unique check (length(public_key) = 32),         -- Ed25519
  status        text not null default 'active' check (status in ('active', 'revoked')),
  ring          text not null default 'stable' check (ring in ('pilot', 'stable')),
  enrolled_at   timestamptz not null default now(),
  last_seen_at  timestamptz,
  last_ip       text,
  boot_at       timestamptz,
  clock_skew_ms bigint,                                            -- PC clock minus server clock, last heartbeat
  config_sent   text,                                              -- config_version the agent last confirmed
  info          jsonb not null default '{}'                        -- what the agent reported (CPU, RAM, screens …)
);
create index on monitor.devices (employee_id);

-- a shared PC: each Windows account can belong to a different employee
create table monitor.device_users (
  device_id   uuid not null references monitor.devices(id) on delete cascade,
  win_sid     text not null,
  win_name    text,
  employee_id bigint references monitor.employees(id) on delete set null,
  first_seen  timestamptz not null default now(),
  last_seen   timestamptz not null default now(),
  primary key (device_id, win_sid)
);

create table monitor.enroll_codes (
  id          bigint generated always as identity primary key,
  code_hash   bytea not null unique,
  employee_id bigint references monitor.employees(id) on delete set null,
  ring        text not null default 'stable' check (ring in ('pilot', 'stable')),
  created_by  uuid references public.profiles(id) on delete set null,
  created_at  timestamptz not null default now(),
  expires_at  timestamptz not null,
  used_at     timestamptz,
  device_id   uuid references monitor.devices(id) on delete set null
);

create table monitor.policies (
  id          bigint generated always as identity primary key,
  scope       text not null check (scope in ('company', 'group', 'employee')),
  group_id    bigint references monitor.groups(id) on delete cascade,
  employee_id bigint references monitor.employees(id) on delete cascade,
  settings    jsonb not null default '{}' check (jsonb_typeof(settings) = 'object'),
  updated_at  timestamptz not null default now(),
  updated_by  uuid references public.profiles(id) on delete set null,
  check ((scope = 'company' and group_id is null and employee_id is null)
      or (scope = 'group' and group_id is not null and employee_id is null)
      or (scope = 'employee' and employee_id is not null and group_id is null))
);
create unique index on monitor.policies (scope, coalesce(group_id, 0), coalesce(employee_id, 0));

-- the company defaults; also the list of keys a policy may set
insert into monitor.policies (scope, settings) values ('company', jsonb_build_object(
  'screenshots_per_hour',      6,        -- random moments, 0 = off
  'screenshot_max_width',      1280,
  'screenshot_quality',        60,       -- WebP
  'screenshot_blur',           false,
  'screenshots_outside_hours', false,
  'idle_after_seconds',        180,      -- no input for this long = idle
  'track_titles',              true,
  'heartbeat_seconds',         60,
  'upload_seconds',            300,
  'work_days',                 jsonb_build_array(0, 1, 2, 3, 4, 6),   -- 0 = Sunday … 6 = Saturday; Friday off
  'work_start',                '09:00',
  'work_end',                  '17:00',
  'timezone',                  'Africa/Cairo',
  'tray_icon',                 true
));

create table monitor.activity_minutes (
  device_id      uuid not null references monitor.devices(id) on delete cascade,
  minute         timestamptz not null check (minute = date_trunc('minute', minute)),
  win_sid        text,
  employee_id    bigint references monitor.employees(id) on delete set null,
  mouse          smallint not null default 0 check (mouse >= 0),
  keys           smallint not null default 0 check (keys >= 0),
  mouse_injected smallint not null default 0 check (mouse_injected >= 0),   -- events software made, not a hand
  keys_injected  smallint not null default 0 check (keys_injected >= 0),
  active_seconds smallint not null default 0 check (active_seconds between 0 and 60),
  locked         boolean not null default false,
  app            text,
  title          text,
  primary key (device_id, minute)
);
create index on monitor.activity_minutes (employee_id, minute);

create table monitor.events (
  id          bigint generated always as identity primary key,
  device_id   uuid not null references monitor.devices(id) on delete cascade,
  at          timestamptz not null,
  kind        text not null check (kind ~ '^[a-z][a-z_]{1,39}$'),
  data        jsonb not null default '{}',
  received_at timestamptz not null default now()
);
create index on monitor.events (device_id, at);

create table monitor.screenshots (
  id          uuid primary key,                       -- made by the agent: a retry is the same screenshot
  device_id   uuid not null references monitor.devices(id) on delete cascade,
  employee_id bigint references monitor.employees(id) on delete set null,
  win_sid     text,
  taken_at    timestamptz not null,
  path        text not null unique,                   -- in the private storage bucket «monitor-shots»
  bytes       int not null check (bytes between 1 and 5000000),
  width       int,
  height      int,
  phash       bigint,                                 -- perceptual hash: the same picture again and again
  is_black    boolean not null default false,
  stored      boolean not null default false,         -- the file reached storage
  created_at  timestamptz not null default now()
);
create index on monitor.screenshots (employee_id, taken_at);
create index on monitor.screenshots (device_id, taken_at);

create table monitor.nonces (
  device_id uuid not null references monitor.devices(id) on delete cascade,
  nonce     uuid not null,
  at        timestamptz not null default now(),
  primary key (device_id, nonce)
);

create table monitor.batches (
  id          uuid primary key,                       -- made by the agent: a resend is ignored
  device_id   uuid not null references monitor.devices(id) on delete cascade,
  received_at timestamptz not null default now(),
  minutes     int not null default 0,
  events      int not null default 0,
  rejected    int not null default 0
);

create table monitor.releases (
  version         text primary key check (version ~ '^\d{1,4}\.\d{1,4}\.\d{1,6}$'),
  ring            text not null default 'pilot' check (ring in ('pilot', 'stable')),
  rollout_percent int not null default 100 check (rollout_percent between 0 and 100),
  url             text not null check (url ~ '^https://'),
  sha256          text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  size            bigint not null check (size > 0),
  signature       text not null,                      -- Ed25519 over the sha256, by the release key built into the agent
  notes           text,
  yanked          boolean not null default false,
  created_by      uuid references public.profiles(id) on delete set null,
  created_at      timestamptz not null default now()
);

create table monitor.commands (
  id           bigint generated always as identity primary key,
  device_id    uuid not null references monitor.devices(id) on delete cascade,
  kind         text not null check (kind in ('screenshot_now', 'restart_collector', 'resend_config', 'update_now',
                                             'upload_logs', 'uninstall')),
  payload      jsonb not null default '{}',
  created_by   uuid references public.profiles(id) on delete set null,
  created_at   timestamptz not null default now(),
  delivered_at timestamptz,
  done_at      timestamptz,
  ok           boolean,
  result       text
);
create index on monitor.commands (device_id) where delivered_at is null;

create table monitor.audit_log (
  id     bigint generated always as identity primary key,
  at     timestamptz not null default now(),
  actor  uuid,                                        -- null = the system / an agent
  action text not null,
  target text,
  detail jsonb not null default '{}'
);
create index on monitor.audit_log (at);

create function monitor.audit_log_append_only() returns trigger language plpgsql as $$
begin
  raise exception 'سجل التدقيق للإضافة بس' using errcode = '42501';
end $$;
create trigger audit_log_append_only before update or delete on monitor.audit_log
  for each row execute function monitor.audit_log_append_only();
create trigger audit_log_no_truncate before truncate on monitor.audit_log
  for each statement execute function monitor.audit_log_append_only();

do $$ declare t text; begin
  for t in select tablename from pg_tables where schemaname = 'monitor' loop
    execute format('alter table monitor.%I enable row level security', t);
    execute format('revoke all on monitor.%I from public, anon, authenticated', t);
  end loop;
end $$;

-- ---------- helpers ----------
create function app_private.monitor_audit(p_actor uuid, p_action text, p_target text, p_detail jsonb default '{}')
returns void language sql volatile security definer set search_path = '' as $$
  insert into monitor.audit_log (actor, action, target, detail) values (p_actor, p_action, p_target, coalesce(p_detail, '{}'))
$$;
revoke all on function app_private.monitor_audit(uuid, text, text, jsonb) from public, anon, authenticated;

-- the signed-in user if they have the permission; null for service_role (the system); otherwise an error
create function app_private.monitor_require(p_permission text)
returns uuid language plpgsql stable security definer set search_path = public, app_private as $$
declare v_uid uuid := auth.uid();
begin
  if v_uid is null and coalesce(auth.role(), '') = 'service_role' then return null; end if;
  if v_uid is null or not app_private.team_can(v_uid, p_permission) then
    raise exception 'ليس لديك صلاحية: %', app_private.permission_label(p_permission) using errcode = '42501';
  end if;
  return v_uid;
end $$;
revoke all on function app_private.monitor_require(text) from public, anon, authenticated;

-- which employees this person may follow: null = all of them, an empty array = none
create function app_private.monitor_scope(p_uid uuid)
returns bigint[] language sql stable security definer set search_path = public as $$
  select case
    when p_uid is null and coalesce(auth.role(), '') = 'service_role' then null
    when app_private.team_can(p_uid, 'monitor_view_all') or app_private.team_can(p_uid, 'monitor_manage') then null
    when app_private.team_can(p_uid, 'monitor_view_group') then
      coalesce((select array_agg(e.id) from monitor.employees e
                  join monitor.group_supervisors s on s.group_id = e.group_id
                 where s.user_id = p_uid), '{}')
    else '{}'::bigint[]
  end
$$;
revoke all on function app_private.monitor_scope(uuid) from public, anon, authenticated;

create function app_private.monitor_sees(p_uid uuid, p_employee bigint)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(p_employee = any (s), s is null) from (select app_private.monitor_scope(p_uid) s) x
$$;
revoke all on function app_private.monitor_sees(uuid, bigint) from public, anon, authenticated;

create function app_private.monitor_viewer()
returns uuid language plpgsql stable security definer set search_path = public, app_private as $$
declare v_uid uuid := auth.uid();
begin
  if v_uid is null and coalesce(auth.role(), '') = 'service_role' then return null; end if;
  if v_uid is null or not (app_private.team_can(v_uid, 'monitor_view_all') or app_private.team_can(v_uid, 'monitor_view_group')
                           or app_private.team_can(v_uid, 'monitor_manage')) then
    raise exception 'ليس لديك صلاحية: %', app_private.permission_label('monitor_view_group') using errcode = '42501';
  end if;
  return v_uid;
end $$;
revoke all on function app_private.monitor_viewer() from public, anon, authenticated;

-- 1.10.2 > 1.9.9
create function app_private.monitor_version_key(p_version text)
returns int[] language sql immutable set search_path = '' as $$
  select coalesce(string_to_array(substring(p_version from '^\d+\.\d+\.\d+'), '.')::int[], array[0, 0, 0])
$$;
revoke all on function app_private.monitor_version_key(text) from public, anon, authenticated;

-- every agent call: the device must be active, the nonce new, the timestamp near the server's clock
create function app_private.monitor_auth(p_device uuid, p_nonce uuid, p_ts timestamptz)
returns monitor.devices language plpgsql volatile security definer set search_path = '' as $$
declare d monitor.devices;
begin
  select * into d from monitor.devices where id = p_device;
  if not found or d.status <> 'active' then raise exception 'device not enrolled' using errcode = '28000'; end if;
  if p_ts is null or abs(extract(epoch from now() - p_ts)) > 600 then
    raise exception 'request time too far from server time' using errcode = '22008';
  end if;
  if p_nonce is null then raise exception 'nonce missing' using errcode = '22023'; end if;
  insert into monitor.nonces (device_id, nonce) values (p_device, p_nonce) on conflict do nothing;
  if not found then raise exception 'request replayed' using errcode = '28000'; end if;
  return d;
end $$;
revoke all on function app_private.monitor_auth(uuid, uuid, timestamptz) from public, anon, authenticated;

create function app_private.monitor_policy_keys()
returns text[] language sql stable security definer set search_path = '' as $$
  select array_agg(k order by k) from monitor.policies p, jsonb_object_keys(p.settings) k where p.scope = 'company'
$$;
revoke all on function app_private.monitor_policy_keys() from public, anon, authenticated;

-- company → group → employee
create function app_private.monitor_policy_for(p_employee bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce((select settings from monitor.policies where scope = 'company'), '{}')
      || coalesce((select p.settings from monitor.policies p join monitor.employees e on e.group_id = p.group_id
                    where p.scope = 'group' and e.id = p_employee), '{}')
      || coalesce((select settings from monitor.policies where scope = 'employee' and employee_id = p_employee), '{}')
$$;
revoke all on function app_private.monitor_policy_for(bigint) from public, anon, authenticated;

create function app_private.monitor_config(p_device uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('version', md5(s::text), 'settings', s)
    from (select app_private.monitor_policy_for((select employee_id from monitor.devices where id = p_device)) s) x
$$;
revoke all on function app_private.monitor_config(uuid) from public, anon, authenticated;

-- the release this device should run, or null when it is already on it (or newer)
create function app_private.monitor_release_for(p_device uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select to_jsonb(r) - 'created_by' - 'created_at' - 'yanked' - 'notes' - 'rollout_percent'
    from monitor.devices d
    cross join lateral (
      select * from monitor.releases r
       where not r.yanked
         and (r.ring = 'stable' or d.ring = 'pilot')
         and mod(abs(hashtext(d.id::text))::bigint, 100) < r.rollout_percent
       order by app_private.monitor_version_key(r.version) desc limit 1) r
   where d.id = p_device
     and app_private.monitor_version_key(r.version) > app_private.monitor_version_key(coalesce(d.agent_version, '0.0.0'))
$$;
revoke all on function app_private.monitor_release_for(uuid) from public, anon, authenticated;

create function app_private.monitor_code_hash(p_code text)
returns bytea language sql immutable set search_path = '' as $$
  select sha256(convert_to(upper(regexp_replace(coalesce(p_code, ''), '[^A-Za-z0-9]', '', 'g')), 'UTF8'))
$$;
revoke all on function app_private.monitor_code_hash(text) from public, anon, authenticated;

-- =====================================================================
-- Agent side (Edge Functions with service_role only)
-- =====================================================================

-- one-time code from the dashboard + the PC's public key → a device
create function public.agent_enroll(p_code text, p_public_key text, p_info jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare c monitor.enroll_codes; v_key bytea; v_id uuid; v_host text := left(btrim(coalesce(p_info->>'hostname', '')), 100);
begin
  select * into c from monitor.enroll_codes where code_hash = app_private.monitor_code_hash(p_code) for update;
  if not found or c.used_at is not null or c.expires_at < now() then
    raise exception 'كود التسجيل غلط أو انتهى أو اتستخدم قبل كده' using errcode = '28000';
  end if;
  begin
    v_key := decode(p_public_key, 'base64');
  exception when others then v_key := null;
  end;
  if v_key is null or length(v_key) <> 32 then raise exception 'public key must be 32 bytes (Ed25519)' using errcode = '22023'; end if;
  if v_host = '' then raise exception 'hostname missing' using errcode = '22023'; end if;
  if exists (select 1 from monitor.devices where public_key = v_key) then
    raise exception 'this key is already enrolled' using errcode = '23505';
  end if;

  insert into monitor.devices (employee_id, hostname, os, agent_version, public_key, ring, info)
  values (c.employee_id, v_host, left(p_info->>'os', 200), left(p_info->>'agent_version', 20), v_key, c.ring,
          coalesce(p_info - 'hostname' - 'os' - 'agent_version', '{}'))
  returning id into v_id;
  update monitor.enroll_codes set used_at = now(), device_id = v_id where id = c.id;
  perform app_private.monitor_audit(null, 'device_enrolled', v_id::text,
                                    jsonb_build_object('hostname', v_host, 'employee_id', c.employee_id, 'code_by', c.created_by));
  return jsonb_build_object('device_id', v_id, 'config', app_private.monitor_config(v_id));
end $$;

-- the key the Edge Function checks the signature with (null = unknown or revoked)
create function public.agent_key(p_device uuid)
returns text language sql stable security definer set search_path = '' as $$
  select encode(public_key, 'base64') from monitor.devices where id = p_device and status = 'active'
$$;

create function public.agent_heartbeat(p_device uuid, p_nonce uuid, p_ts timestamptz, p_ip text, p_body jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare d monitor.devices; v_cmds jsonb; v_cfg jsonb; v_skew bigint; v_local text := p_body->>'local_time';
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
    config_sent   = coalesce(left(p_body->>'config_version', 64), config_sent)
  where id = p_device;

  -- the PC clock jumped (more than 2 minutes off, and it was fine last time): log it once
  if v_skew is not null and abs(v_skew) > 120000 and abs(coalesce(d.clock_skew_ms, 0)) <= 120000 then
    insert into monitor.events (device_id, at, kind, data) values (p_device, now(), 'clock_skew', jsonb_build_object('skew_ms', v_skew));
  end if;

  -- results of earlier commands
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
  return jsonb_build_object('server_time', (extract(epoch from now()) * 1000)::bigint,
                            'config_version', v_cfg->>'version',
                            'commands', v_cmds,
                            'update', app_private.monitor_release_for(p_device));
end $$;

create function public.agent_config(p_device uuid, p_nonce uuid, p_ts timestamptz)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin
  perform app_private.monitor_auth(p_device, p_nonce, p_ts);
  return app_private.monitor_config(p_device);
end $$;

create function public.agent_update(p_device uuid, p_nonce uuid, p_ts timestamptz)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
begin
  perform app_private.monitor_auth(p_device, p_nonce, p_ts);
  return app_private.monitor_release_for(p_device);
end $$;

-- a batch of finished minutes and events; the same batch id twice is stored once
create function public.agent_ingest(p_device uuid, p_nonce uuid, p_ts timestamptz, p_batch uuid, p_body jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_min jsonb := case when jsonb_typeof(p_body->'minutes') = 'array' then p_body->'minutes' else '[]' end;
  v_ev  jsonb := case when jsonb_typeof(p_body->'events')  = 'array' then p_body->'events'  else '[]' end;
  v_minutes int := 0; v_events int := 0; v_total int;
begin
  perform app_private.monitor_auth(p_device, p_nonce, p_ts);
  if p_batch is null then raise exception 'batch id missing' using errcode = '22023'; end if;
  if jsonb_array_length(v_min) > 2000 or jsonb_array_length(v_ev) > 1000 then
    raise exception 'batch too big' using errcode = '54000';
  end if;
  insert into monitor.batches (id, device_id) values (p_batch, p_device) on conflict do nothing;
  if not found then
    return jsonb_build_object('duplicate', true, 'minutes', 0, 'events', 0, 'rejected', 0);
  end if;
  v_total := jsonb_array_length(v_min) + jsonb_array_length(v_ev);

  -- Windows accounts seen in this batch
  insert into monitor.device_users as du (device_id, win_sid, win_name, last_seen)
  select p_device, left(x->>'sid', 100), max(left(x->>'user', 100)), now()
    from jsonb_array_elements(v_min) x where nullif(x->>'sid', '') is not null group by 2
  on conflict (device_id, win_sid) do update set win_name = coalesce(excluded.win_name, du.win_name), last_seen = now();

  with rows as (
    select date_trunc('minute', (x->>'t')::timestamptz) as minute, left(nullif(x->>'sid', ''), 100) as sid,
           least(greatest(coalesce((x->>'m')::int, 0), 0), 32000) m,  least(greatest(coalesce((x->>'k')::int, 0), 0), 32000) k,
           least(greatest(coalesce((x->>'mi')::int, 0), 0), 32000) mi, least(greatest(coalesce((x->>'ki')::int, 0), 0), 32000) ki,
           least(greatest(coalesce((x->>'a')::int, 0), 0), 60) a, coalesce((x->>'l')::boolean, false) l,
           left(nullif(x->>'app', ''), 120) app, left(nullif(x->>'title', ''), 300) title
      from jsonb_array_elements(v_min) x
     where x->>'t' ~ '^\d{4}-\d\d-\d\dT\d\d:\d\d'
  ), ok as (
    select distinct on (minute) * from rows
     where minute between now() - interval '30 days' and now() + interval '10 minutes'
     order by minute
  ), ins as (
    insert into monitor.activity_minutes as a (device_id, minute, win_sid, employee_id, mouse, keys, mouse_injected, keys_injected,
                                               active_seconds, locked, app, title)
    select p_device, ok.minute, ok.sid, coalesce(du.employee_id, d.employee_id), ok.m, ok.k, ok.mi, ok.ki, ok.a, ok.l, ok.app, ok.title
      from ok
      join monitor.devices d on d.id = p_device
      left join monitor.device_users du on du.device_id = p_device and du.win_sid = ok.sid
    on conflict (device_id, minute) do update set
      win_sid = excluded.win_sid, employee_id = excluded.employee_id, mouse = excluded.mouse, keys = excluded.keys,
      mouse_injected = excluded.mouse_injected, keys_injected = excluded.keys_injected, active_seconds = excluded.active_seconds,
      locked = excluded.locked, app = excluded.app, title = excluded.title
    returning 1)
  select count(*) into v_minutes from ins;

  with ins as (
    insert into monitor.events (device_id, at, kind, data)
    select p_device, (x->>'t')::timestamptz, x->>'kind',
           case when jsonb_typeof(x->'data') = 'object' and length((x->'data')::text) <= 4000 then x->'data' else '{}' end
      from jsonb_array_elements(v_ev) x
     where x->>'t' ~ '^\d{4}-\d\d-\d\dT\d\d:\d\d' and x->>'kind' ~ '^[a-z][a-z_]{1,39}$'
       and (x->>'t')::timestamptz between now() - interval '30 days' and now() + interval '10 minutes'
    returning 1)
  select count(*) into v_events from ins;

  update monitor.batches set minutes = v_minutes, events = v_events, rejected = v_total - v_minutes - v_events where id = p_batch;
  return jsonb_build_object('duplicate', false, 'minutes', v_minutes, 'events', v_events, 'rejected', v_total - v_minutes - v_events);
end $$;

-- step 1 of a screenshot: the row and where to put the file (a retry of the same id gets the same path)
create function public.agent_screenshot(p_device uuid, p_nonce uuid, p_ts timestamptz, p_meta jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare
  v_id uuid; v_taken timestamptz; v_sid text := left(nullif(p_meta->>'sid', ''), 100); s monitor.screenshots; d monitor.devices;
begin
  d := app_private.monitor_auth(p_device, p_nonce, p_ts);
  begin
    v_id := (p_meta->>'id')::uuid; v_taken := (p_meta->>'taken_at')::timestamptz;
  exception when others then raise exception 'bad screenshot id or time' using errcode = '22023';
  end;
  if v_id is null or v_taken is null or v_taken not between now() - interval '30 days' and now() + interval '10 minutes' then
    raise exception 'bad screenshot id or time' using errcode = '22023';
  end if;
  select * into s from monitor.screenshots where id = v_id;
  if found then
    if s.device_id <> p_device then raise exception 'screenshot id taken' using errcode = '23505'; end if;
    return jsonb_build_object('path', s.path, 'stored', s.stored);
  end if;
  insert into monitor.screenshots (id, device_id, employee_id, win_sid, taken_at, path, bytes, width, height, phash, is_black)
  values (v_id, p_device,
          coalesce((select employee_id from monitor.device_users where device_id = p_device and win_sid = v_sid), d.employee_id),
          v_sid, v_taken,
          p_device::text || '/' || to_char(v_taken at time zone 'UTC', 'YYYY/MM/DD') || '/' || v_id::text || '.webp',
          (p_meta->>'bytes')::int,
          nullif(p_meta->>'width', '')::int, nullif(p_meta->>'height', '')::int,
          case when p_meta->>'phash' ~ '^-?\d{1,19}$' then (p_meta->>'phash')::bigint end,
          coalesce((p_meta->>'is_black')::boolean, false))
  returning * into s;
  return jsonb_build_object('path', s.path, 'stored', false);
end $$;

-- step 2: the Edge Function put the file in storage
create function public.agent_screenshot_stored(p_device uuid, p_id uuid)
returns void language sql volatile security definer set search_path = '' as $$
  update monitor.screenshots set stored = true where id = p_id and device_id = p_device
$$;

do $$ declare f text; begin
  foreach f in array array['public.agent_enroll(text, text, jsonb)', 'public.agent_key(uuid)',
                           'public.agent_heartbeat(uuid, uuid, timestamptz, text, jsonb)',
                           'public.agent_config(uuid, uuid, timestamptz)', 'public.agent_update(uuid, uuid, timestamptz)',
                           'public.agent_ingest(uuid, uuid, timestamptz, uuid, jsonb)',
                           'public.agent_screenshot(uuid, uuid, timestamptz, jsonb)', 'public.agent_screenshot_stored(uuid, uuid)'] loop
    execute format('revoke all on function %s from public, anon, authenticated', f);
    execute format('grant execute on function %s to service_role', f);
  end loop;
end $$;

-- =====================================================================
-- Dashboard side (signed-in users; every function checks the permission)
-- =====================================================================

create function public.monitor_group_save(p_id bigint, p_name text, p_supervisors uuid[] default '{}', p_active boolean default true)
returns bigint language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_require('monitor_manage'); v_id bigint := p_id;
begin
  if v_id is null then
    insert into monitor.groups (name, active) values (btrim(p_name), coalesce(p_active, true)) returning id into v_id;
  else
    update monitor.groups set name = btrim(p_name), active = coalesce(p_active, true) where id = v_id;
    if not found then raise exception 'القسم ده مش موجود' using errcode = 'P0002'; end if;
  end if;
  delete from monitor.group_supervisors where group_id = v_id;
  insert into monitor.group_supervisors (group_id, user_id)
  select distinct v_id, u from unnest(coalesce(p_supervisors, '{}')) u;
  perform app_private.monitor_audit(v_me, 'group_saved', v_id::text,
                                    jsonb_build_object('name', p_name, 'supervisors', p_supervisors, 'active', p_active));
  return v_id;
end $$;

create function public.monitor_employee_save(p_id bigint, p_full_name text, p_group_id bigint default null,
                                             p_code text default null, p_profile_id uuid default null,
                                             p_active boolean default true, p_consent_at date default null, p_notes text default null)
returns bigint language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_require('monitor_manage'); v_id bigint := p_id;
begin
  if v_id is null then
    insert into monitor.employees (full_name, group_id, code, profile_id, active, consent_at, notes)
    values (btrim(p_full_name), p_group_id, nullif(btrim(coalesce(p_code, '')), ''), p_profile_id, coalesce(p_active, true),
            p_consent_at, nullif(btrim(coalesce(p_notes, '')), ''))
    returning id into v_id;
  else
    update monitor.employees set full_name = btrim(p_full_name), group_id = p_group_id, code = nullif(btrim(coalesce(p_code, '')), ''),
           profile_id = p_profile_id, active = coalesce(p_active, true), consent_at = p_consent_at,
           notes = nullif(btrim(coalesce(p_notes, '')), '')
     where id = v_id;
    if not found then raise exception 'الموظف ده مش موجود' using errcode = 'P0002'; end if;
  end if;
  perform app_private.monitor_audit(v_me, 'employee_saved', v_id::text,
                                    jsonb_build_object('full_name', p_full_name, 'group_id', p_group_id, 'active', p_active));
  return v_id;
end $$;

-- a one-time code (valid 48 hours by default) the manager types in the installer on the employee's PC
create function public.monitor_enroll_code_create(p_employee_id bigint default null, p_ring text default 'stable', p_hours int default 48)
returns jsonb language plpgsql volatile security definer set search_path = public, app_private as $$
declare
  v_me uuid := app_private.monitor_require('monitor_manage');
  v_alpha constant text := 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';   -- no 0/O, 1/I/L
  v_raw bytea := uuid_send(gen_random_uuid()) || uuid_send(gen_random_uuid());
  v_code text := ''; v_exp timestamptz := now() + make_interval(hours => least(greatest(coalesce(p_hours, 48), 1), 720));
begin
  if p_employee_id is not null and not exists (select 1 from monitor.employees where id = p_employee_id) then
    raise exception 'الموظف ده مش موجود' using errcode = 'P0002';
  end if;
  for i in 0..9 loop
    v_code := v_code || substr(v_alpha, 1 + get_byte(v_raw, i) % length(v_alpha), 1);
  end loop;
  insert into monitor.enroll_codes (code_hash, employee_id, ring, created_by, expires_at)
  values (app_private.monitor_code_hash(v_code), p_employee_id, coalesce(p_ring, 'stable'), v_me, v_exp);
  perform app_private.monitor_audit(v_me, 'enroll_code_created', p_employee_id::text, jsonb_build_object('expires_at', v_exp));
  return jsonb_build_object('code', substr(v_code, 1, 5) || '-' || substr(v_code, 6, 5), 'expires_at', v_exp);
end $$;

create function public.monitor_device_set(p_device uuid, p_employee_id bigint, p_ring text default 'stable', p_status text default 'active')
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_require('monitor_manage'); d monitor.devices;
begin
  select * into d from monitor.devices where id = p_device for update;
  if not found then raise exception 'الجهاز ده مش موجود' using errcode = 'P0002'; end if;
  update monitor.devices set employee_id = p_employee_id, ring = coalesce(p_ring, ring), status = coalesce(p_status, status)
   where id = p_device;
  -- minutes / screenshots already received for this device's unmapped Windows accounts follow the new owner
  if d.employee_id is distinct from p_employee_id then
    update monitor.activity_minutes a set employee_id = p_employee_id
     where a.device_id = p_device and a.employee_id is not distinct from d.employee_id
       and not exists (select 1 from monitor.device_users u where u.device_id = p_device and u.win_sid = a.win_sid and u.employee_id is not null);
    update monitor.screenshots s set employee_id = p_employee_id
     where s.device_id = p_device and s.employee_id is not distinct from d.employee_id
       and not exists (select 1 from monitor.device_users u where u.device_id = p_device and u.win_sid = s.win_sid and u.employee_id is not null);
  end if;
  perform app_private.monitor_audit(v_me, 'device_set', p_device::text,
                                    jsonb_build_object('employee_id', p_employee_id, 'ring', p_ring, 'status', p_status,
                                                       'was', jsonb_build_object('employee_id', d.employee_id, 'ring', d.ring, 'status', d.status)));
end $$;

-- a Windows account on a shared PC belongs to this employee (null = the device's owner)
create function public.monitor_device_user_set(p_device uuid, p_win_sid text, p_employee_id bigint)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_require('monitor_manage'); v_owner bigint;
begin
  update monitor.device_users set employee_id = p_employee_id where device_id = p_device and win_sid = p_win_sid;
  if not found then raise exception 'الحساب ده مش موجود على الجهاز' using errcode = 'P0002'; end if;
  select employee_id into v_owner from monitor.devices where id = p_device;
  update monitor.activity_minutes set employee_id = coalesce(p_employee_id, v_owner) where device_id = p_device and win_sid = p_win_sid;
  update monitor.screenshots      set employee_id = coalesce(p_employee_id, v_owner) where device_id = p_device and win_sid = p_win_sid;
  perform app_private.monitor_audit(v_me, 'device_user_set', p_device::text,
                                    jsonb_build_object('win_sid', p_win_sid, 'employee_id', p_employee_id));
end $$;

-- p_settings replaces that level's settings; only the company's keys are allowed; {} at group / employee = inherit
create function public.monitor_policy_set(p_scope text, p_target bigint, p_settings jsonb)
returns jsonb language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_require('monitor_manage'); v_bad text; v_s jsonb := coalesce(p_settings, '{}');
begin
  if jsonb_typeof(v_s) <> 'object' then raise exception 'الإعدادات لازم تكون object' using errcode = '22023'; end if;
  if p_scope not in ('company', 'group', 'employee') then raise exception 'مستوى مش معروف: %', p_scope using errcode = '22023'; end if;
  select string_agg(k, '، ') into v_bad from jsonb_object_keys(v_s) k where not k = any (app_private.monitor_policy_keys());
  if v_bad is not null then raise exception 'إعدادات مش معروفة: %', v_bad using errcode = '22023'; end if;
  if (v_s ? 'screenshots_per_hour' and not (jsonb_typeof(v_s->'screenshots_per_hour') = 'number'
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
     or (v_s ? 'work_start' and not coalesce(v_s->>'work_start' ~ '^([01]\d|2[0-3]):[0-5]\d$', false))
     or (v_s ? 'work_end' and not coalesce(v_s->>'work_end' ~ '^([01]\d|2[0-3]):[0-5]\d$', false))
  then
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

create function public.monitor_release_publish(p_version text, p_url text, p_sha256 text, p_size bigint, p_signature text,
                                               p_ring text default 'pilot', p_rollout int default 100, p_notes text default null)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_require('monitor_manage');
begin
  insert into monitor.releases (version, url, sha256, size, signature, ring, rollout_percent, notes, created_by)
  values (p_version, p_url, lower(p_sha256), p_size, p_signature, coalesce(p_ring, 'pilot'), coalesce(p_rollout, 100), p_notes, v_me);
  perform app_private.monitor_audit(v_me, 'release_published', p_version,
                                    jsonb_build_object('ring', p_ring, 'rollout', p_rollout, 'sha256', p_sha256));
end $$;

-- promote to stable, widen the rollout, or pull a bad release (yanked: no device gets it; those on it go back
-- to the newest good release only through a newer one — versions never go down by themselves)
create function public.monitor_release_set(p_version text, p_ring text, p_rollout int, p_yanked boolean)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_require('monitor_manage');
begin
  update monitor.releases set ring = coalesce(p_ring, ring), rollout_percent = coalesce(p_rollout, rollout_percent),
                              yanked = coalesce(p_yanked, yanked)
   where version = p_version;
  if not found then raise exception 'الإصدار ده مش موجود' using errcode = 'P0002'; end if;
  perform app_private.monitor_audit(v_me, 'release_set', p_version,
                                    jsonb_build_object('ring', p_ring, 'rollout', p_rollout, 'yanked', p_yanked));
end $$;

create function public.monitor_command(p_device uuid, p_kind text, p_payload jsonb default '{}')
returns bigint language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_require('monitor_manage'); v_id bigint;
begin
  if not exists (select 1 from monitor.devices where id = p_device and status = 'active') then
    raise exception 'الجهاز ده مش موجود أو موقوف' using errcode = 'P0002';
  end if;
  insert into monitor.commands (device_id, kind, payload, created_by) values (p_device, p_kind, coalesce(p_payload, '{}'), v_me)
  returning id into v_id;
  perform app_private.monitor_audit(v_me, 'command', p_device::text, jsonb_build_object('kind', p_kind, 'id', v_id));
  return v_id;
end $$;

-- devices this person may see, with online state (a heartbeat in the last 3 minutes)
create function public.monitor_devices()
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

create function public.monitor_employees()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_viewer(); v_scope bigint[] := app_private.monitor_scope(v_me);
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', e.id, 'full_name', e.full_name, 'code', e.code, 'group_id', e.group_id,
                                        'group', g.name, 'profile_id', e.profile_id, 'active', e.active, 'consent_at', e.consent_at, 'notes', e.notes,
                                        'devices', (select count(*) from monitor.devices d where d.employee_id = e.id and d.status = 'active'))
           order by e.active desc, e.full_name)
      from monitor.employees e left join monitor.groups g on g.id = e.group_id
     where v_scope is null or e.id = any (v_scope)), '[]');
end $$;

create function public.monitor_groups()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
begin
  perform app_private.monitor_viewer();
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', g.id, 'name', g.name, 'active', g.active,
                                        'supervisors', (select coalesce(jsonb_agg(s.user_id), '[]') from monitor.group_supervisors s
                                                         where s.group_id = g.id))
           order by g.sort, g.name)
      from monitor.groups g), '[]');
end $$;

-- the policy levels as stored, and what one employee ends up with
create function public.monitor_policies(p_employee_id bigint default null)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
begin
  perform app_private.monitor_require('monitor_manage');
  return jsonb_build_object(
    'levels', (select coalesce(jsonb_agg(jsonb_build_object('scope', scope, 'group_id', group_id, 'employee_id', employee_id,
                                                            'settings', settings, 'updated_at', updated_at) order by id), '[]')
                 from monitor.policies),
    'effective', case when p_employee_id is not null then app_private.monitor_policy_for(p_employee_id) end);
end $$;

create function public.monitor_releases()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
begin
  perform app_private.monitor_require('monitor_manage');
  return coalesce((
    select jsonb_agg(jsonb_build_object('version', r.version, 'ring', r.ring, 'rollout_percent', r.rollout_percent,
                                        'yanked', r.yanked, 'notes', r.notes, 'created_at', r.created_at, 'size', r.size,
                                        'devices', (select count(*) from monitor.devices d
                                                     where d.agent_version = r.version and d.status = 'active'))
           order by app_private.monitor_version_key(r.version) desc)
      from monitor.releases r), '[]');
end $$;

do $$ declare f text; begin
  foreach f in array array[
      'public.monitor_group_save(bigint, text, uuid[], boolean)',
      'public.monitor_employee_save(bigint, text, bigint, text, uuid, boolean, date, text)',
      'public.monitor_enroll_code_create(bigint, text, int)',
      'public.monitor_device_set(uuid, bigint, text, text)',
      'public.monitor_device_user_set(uuid, text, bigint)',
      'public.monitor_policy_set(text, bigint, jsonb)',
      'public.monitor_release_publish(text, text, text, bigint, text, text, int, text)',
      'public.monitor_release_set(text, text, int, boolean)',
      'public.monitor_command(uuid, text, jsonb)',
      'public.monitor_devices()', 'public.monitor_employees()', 'public.monitor_groups()',
      'public.monitor_policies(bigint)', 'public.monitor_releases()'] loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated, service_role', f);
  end loop;
end $$;
