-- =====================================================================
-- Noon Smart Cost Catalog — 0077: «رقيب» alerts — tampering and attendance rules (2026-12-17)
--
-- The rules (monitor.alert_rules, editable in «متابعة الأجهزة ← التنبيهات»):
--   injected_input    high    input made by a program, not a hand (software mouse movers, auto-clickers): minutes today ≥ N
--   mouse_only        medium  the mouse keeps moving but no key is pressed, on the same window, for a long time
--                             (a USB mouse jiggler: its moves look like a real mouse, so only the pattern gives it away)
--   frozen_screen     medium  the same screenshot again and again while the PC reports activity (a still image / a fake screen)
--   service_tamper    high    someone stopped or disabled the agent's service, or a forged update was refused
--   offline_in_hours  medium  the PC stopped reporting during work hours after it had worked today (unplugged network, turned off)
--   clock_changed     medium  the PC clock is far from the server's
--   collector_unstable low    the part that watches the screen kept crashing or hanging (killed from Task Manager?)
--   late_start        low     off by default: first activity after the shift start + grace, or not here yet
--   idle_long         low     off by default: one idle stretch longer than N minutes in work hours
--
-- One alert per thing per day (the same device / employee and day updates the open alert, it does not make a new one);
-- an offline stretch is one alert per stretch and closes itself (ended_at) when the PC is back.
-- New alerts go to the bell (and e-mail for high ones) of everyone with «monitor_alerts» who follows that employee.
-- The scan runs from the agents' own heartbeats (at most once a minute, never failing a heartbeat), and on demand.
-- =====================================================================

create table monitor.alert_rules (
  kind       text primary key,
  enabled    boolean not null default true,
  severity   text not null check (severity in ('high', 'medium', 'low')),
  params     jsonb not null default '{}' check (jsonb_typeof(params) = 'object'),
  sort       int not null default 0,
  updated_at timestamptz not null default now(),
  updated_by uuid references public.profiles(id) on delete set null
);
insert into monitor.alert_rules (kind, enabled, severity, params, sort) values
  ('injected_input',     true,  'high',   '{"min_minutes": 5}', 1),
  ('mouse_only',         true,  'medium', '{"min_minutes": 45}', 2),
  ('frozen_screen',      true,  'medium', '{"min_repeats": 3}', 3),
  ('service_tamper',     true,  'high',   '{}', 4),
  ('offline_in_hours',   true,  'medium', '{"min_minutes": 20}', 5),
  ('clock_changed',      true,  'medium', '{"min_minutes": 5}', 6),
  ('collector_unstable', true,  'low',    '{"min_count": 5}', 7),
  ('late_start',         false, 'low',    '{"grace_minutes": 15}', 8),
  ('idle_long',          false, 'low',    '{"min_minutes": 45}', 9);

create table monitor.alerts (
  id          bigint generated always as identity primary key,
  kind        text not null references monitor.alert_rules(kind) on delete cascade,
  severity    text not null check (severity in ('high', 'medium', 'low')),
  employee_id bigint references monitor.employees(id) on delete cascade,
  device_id   uuid references monitor.devices(id) on delete cascade,
  dedupe      text not null unique,                      -- kind:device-or-employee:day (or :stretch)
  day         date not null,                             -- Cairo day
  started_at  timestamptz not null,                      -- when the thing started
  ended_at    timestamptz,                               -- when it was last seen / the PC came back
  title       text not null,
  detail      jsonb not null default '{}',
  status      text not null default 'open' check (status in ('open', 'acknowledged', 'dismissed')),
  handled_by  uuid references public.profiles(id) on delete set null,
  handled_at  timestamptz,
  note        text,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index on monitor.alerts (status, created_at desc);
create index on monitor.alerts (employee_id, day);

-- the throttle of the automatic scan: one row
create table monitor.scan_state (
  id      boolean primary key default true check (id),
  last_at timestamptz not null default '-infinity'
);
insert into monitor.scan_state default values;

alter table monitor.alert_rules enable row level security;
alter table monitor.alerts enable row level security;
alter table monitor.scan_state enable row level security;

-- the bell / e-mail kinds (Settings → «الإشعارات»): high alerts at once, by e-mail too; the rest in the site only
insert into public.notify_types (code, label, audience, timing, email, locked, params, sort) values
  ('monitor_alert',     'تنبيه تلاعب على جهاز موظف (مهم)',         'manager', 'instant', true,  false, '{}', 50),
  ('monitor_alert_low', 'تنبيهات متابعة الأجهزة الأقل أهمية',       'manager', 'page',    false, false, '{}', 51);

-- ---------- labels (one place; the page uses the same words) ----------
create function app_private.monitor_alert_label(p_kind text)
returns text language sql immutable set search_path = '' as $$
  select case p_kind
    when 'injected_input'     then 'حركة ماوس أو كيبورد من برنامج'
    when 'mouse_only'         then 'ماوس بيتحرك من غير كيبورد لفترة طويلة'
    when 'frozen_screen'      then 'الشاشة نفس الصورة كذا مرة ورا بعض'
    when 'service_tamper'     then 'حد حاول يوقف برنامج المتابعة'
    when 'offline_in_hours'   then 'الجهاز وقف يبعت وقت الشغل'
    when 'clock_changed'      then 'ساعة الجهاز متغيّرة'
    when 'collector_unstable' then 'جامع البيانات بيقف كتير'
    when 'late_start'         then 'تأخير في بداية اليوم'
    when 'idle_long'          then 'خمول طويل وقت الشغل'
    else p_kind end
$$;
revoke all on function app_private.monitor_alert_label(text) from public, anon, authenticated;

-- ---------- raise / refresh one alert, and tell the people who follow that employee ----------
create function app_private.monitor_alert_raise(p_kind text, p_employee bigint, p_device uuid, p_key text, p_day date,
                                                 p_started timestamptz, p_ended timestamptz, p_title text, p_detail jsonb)
returns bigint language plpgsql volatile security definer set search_path = public, app_private as $$
declare r monitor.alert_rules; v_id bigint; v_new boolean; v_name text; v_host text; u uuid;
begin
  select * into r from monitor.alert_rules where kind = p_kind;
  insert into monitor.alerts as a (kind, severity, employee_id, device_id, dedupe, day, started_at, ended_at, title, detail)
  values (p_kind, r.severity, p_employee, p_device, p_kind || ':' || p_key, p_day, p_started, p_ended, left(p_title, 300), coalesce(p_detail, '{}'))
  on conflict (dedupe) do update
     set ended_at = excluded.ended_at, title = excluded.title, detail = excluded.detail,
         updated_at = case when (a.title, a.detail) is distinct from (excluded.title, excluded.detail) then now() else a.updated_at end
  returning id, (xmax = 0) into v_id, v_new;
  if not v_new then return v_id; end if;

  select full_name into v_name from monitor.employees where id = p_employee;
  select hostname into v_host from monitor.devices where id = p_device;
  for u in select p.id from public.profiles p
            where p.active and app_private.team_can(p.id, 'monitor_alerts')
              and (case when p_employee is null then app_private.monitor_scope(p.id) is null
                        else app_private.monitor_sees(p.id, p_employee) end) loop
    perform app_private.notify_push(u, case when r.severity = 'high' then 'monitor_alert' else 'monitor_alert_low' end,
      'monitor:alert:' || v_id,
      coalesce(v_name, v_host, 'جهاز') || ': ' || app_private.monitor_alert_label(p_kind),
      left(p_title, 300), 'monitor/alerts', jsonb_build_object('alert', v_id, 'employee', p_employee));
  end loop;
  return v_id;
end $$;
revoke all on function app_private.monitor_alert_raise(text, bigint, uuid, text, date, timestamptz, timestamptz, text, jsonb) from public, anon, authenticated;

-- 'HH:MM' of a timestamp in Cairo
create function app_private.monitor_hm(p timestamptz)
returns text language sql immutable set search_path = '' as $$ select to_char(p at time zone 'Africa/Cairo', 'HH24:MI') $$;
revoke all on function app_private.monitor_hm(timestamptz) from public, anon, authenticated;

-- ---------- the scan: every rule, for today (Cairo). Returns how many alerts are new ----------
-- p_force: run even if the last automatic scan was less than a minute ago. p_now: «now» (tests).
create function app_private.monitor_scan(p_force boolean default false, p_now timestamptz default now())
returns int language plpgsql volatile security definer set search_path = public, app_private as $$
declare
  v_day date := (p_now at time zone 'Africa/Cairo')::date;
  v_from timestamptz := app_private.monitor_day_start((p_now at time zone 'Africa/Cairo')::date);
  v_before bigint := (select coalesce(max(id), 0) from monitor.alerts);
  r record; p jsonb; v_n int;
  rules jsonb := (select jsonb_object_agg(kind, jsonb_build_object('on', enabled, 'p', params)) from monitor.alert_rules);
begin
  if not p_force then
    perform 1 from monitor.scan_state where last_at < p_now - interval '60 seconds' for update skip locked;
    if not found then return 0; end if;
  end if;
  update monitor.scan_state set last_at = p_now;

  -- 1) input made by a program
  if (rules->'injected_input'->>'on')::boolean then
    v_n := coalesce((rules->'injected_input'->'p'->>'min_minutes')::int, 5);
    for r in select a.employee_id, a.device_id, count(*) n, min(a.minute) t0, max(a.minute) t1,
                    (array_agg(distinct a.app) filter (where a.app is not null))[1:3] apps
               from monitor.activity_minutes a
              where a.minute >= v_from and a.minute <= p_now
                and a.mouse_injected + a.keys_injected >= 10 and a.mouse + a.keys = 0 and not a.locked
              group by 1, 2 having count(*) >= v_n loop
      perform app_private.monitor_alert_raise('injected_input', r.employee_id, r.device_id, r.device_id || ':' || v_day, v_day, r.t0, r.t1 + interval '1 minute',
        format('%s دقيقة فيها حركة من برنامج مش من إيد (من %s لـ %s)', r.n, app_private.monitor_hm(r.t0), app_private.monitor_hm(r.t1)),
        jsonb_build_object('minutes', r.n, 'apps', r.apps));
    end loop;
  end if;

  -- 2) the mouse moves, no key is pressed, the window does not change: the longest such stretch today
  if (rules->'mouse_only'->>'on')::boolean then
    v_n := coalesce((rules->'mouse_only'->'p'->>'min_minutes')::int, 45);
    for r in select distinct on (device_id) device_id, employee_id, app, title, t0, t1, n
               from (select device_id, max(employee_id) employee_id, app, title, min(minute) t0, max(minute) t1, count(*) n
                       from (select a.*, a.minute - make_interval(mins => (row_number() over (partition by a.device_id, a.app, a.title order by a.minute))::int) grp
                               from monitor.activity_minutes a
                              where a.minute >= v_from and a.minute <= p_now and a.mouse > 0 and a.keys = 0 and not a.locked
                                and a.mouse_injected + a.keys_injected < 10) x
                      group by device_id, app, title, grp) s
              where n >= v_n
              order by device_id, n desc loop
      perform app_private.monitor_alert_raise('mouse_only', r.employee_id, r.device_id, r.device_id || ':' || v_day, v_day, r.t0, r.t1 + interval '1 minute',
        format('%s دقيقة ورا بعض الماوس بيتحرك ومفيش ولا زرار اتداس، على نفس الشاشة (%s) من %s لـ %s',
               r.n, coalesce(r.app, '—'), app_private.monitor_hm(r.t0), app_private.monitor_hm(r.t1)),
        jsonb_build_object('minutes', r.n, 'app', r.app, 'title', r.title));
    end loop;
  end if;

  -- 3) the same picture again and again (not black ones)
  if (rules->'frozen_screen'->>'on')::boolean then
    v_n := coalesce((rules->'frozen_screen'->'p'->>'min_repeats')::int, 3);
    for r in select distinct on (device_id) device_id, employee_id, n, t0, t1
               from (select device_id, max(employee_id) employee_id, count(*) n, min(taken_at) t0, max(taken_at) t1
                       from (select s.*, sum(case when s.phash is distinct from s.prev then 1 else 0 end)
                                           over (partition by s.device_id order by s.taken_at) grp
                               from (select s.*, lag(s.phash) over (partition by s.device_id order by s.taken_at) prev
                                       from monitor.screenshots s
                                      where s.taken_at >= v_from and s.taken_at <= p_now and s.stored and not s.is_black) s) x
                      where phash is not null
                      group by device_id, grp) g
              where n >= v_n
              order by device_id, n desc loop
      perform app_private.monitor_alert_raise('frozen_screen', r.employee_id, r.device_id, r.device_id || ':' || v_day, v_day, r.t0, r.t1,
        format('%s لقطات ورا بعض نفس الصورة بالظبط (من %s لـ %s)', r.n, app_private.monitor_hm(r.t0), app_private.monitor_hm(r.t1)),
        jsonb_build_object('repeats', r.n));
    end loop;
  end if;

  -- 4) the service was stopped / disabled, or a forged update was refused
  if (rules->'service_tamper'->>'on')::boolean then
    for r in select e.device_id, d.employee_id, count(*) n, min(e.at) t0, max(e.at) t1, array_agg(distinct e.kind) kinds
               from monitor.events e join monitor.devices d on d.id = e.device_id
              where e.at >= v_from and e.at <= p_now and e.kind in ('guard_started_service', 'service_reenabled', 'update_rejected')
              group by 1, 2 loop
      perform app_private.monitor_alert_raise('service_tamper', r.employee_id, r.device_id, r.device_id || ':' || v_day, v_day, r.t0, r.t1,
        format('%s مرة النهارده (آخرها %s): %s', r.n, app_private.monitor_hm(r.t1),
               array_to_string(array(select case k when 'guard_started_service' then 'الخدمة كانت واقفة والحارس شغّلها'
                                                   when 'service_reenabled' then 'الخدمة اتعطّلت واترجعت'
                                                   else 'تحديث مزوّر اترفض' end from unnest(r.kinds) k), '، ')),
        jsonb_build_object('count', r.n, 'kinds', r.kinds));
    end loop;
  end if;

  -- 5) the PC went quiet in work hours after it had worked today; one alert per quiet stretch, closed when it is back
  if (rules->'offline_in_hours'->>'on')::boolean then
    v_n := coalesce((rules->'offline_in_hours'->'p'->>'min_minutes')::int, 20);
    for r in select d.id device_id, d.employee_id, d.hostname, d.last_seen_at
               from monitor.devices d
               cross join lateral (select app_private.monitor_policy_for(d.employee_id) pol) x
              where d.status = 'active' and d.employee_id is not null
                and d.last_seen_at >= v_from and d.last_seen_at < p_now - make_interval(mins => v_n)
                and (x.pol->'work_days') @> to_jsonb(extract(dow from v_day)::int)
                and (p_now at time zone 'Africa/Cairo')::time between (x.pol->>'work_start')::time and (x.pol->>'work_end')::time
                and (d.last_seen_at at time zone 'Africa/Cairo')::time < (x.pol->>'work_end')::time loop
      perform app_private.monitor_alert_raise('offline_in_hours', r.employee_id, r.device_id,
        r.device_id || ':' || to_char(r.last_seen_at at time zone 'UTC', 'YYYYMMDDHH24MI'), v_day, r.last_seen_at, null,
        format('%s مبعتش أي حاجة من %s (وقت الشغل)', r.hostname, app_private.monitor_hm(r.last_seen_at)),
        jsonb_build_object('last_seen', r.last_seen_at));
    end loop;
    -- back: close the stretch
    update monitor.alerts a set ended_at = d.last_seen_at, updated_at = now(),
           title = format('%s وقف يبعت من %s لـ %s', d.hostname, app_private.monitor_hm(a.started_at), app_private.monitor_hm(d.last_seen_at))
      from monitor.devices d
     where a.kind = 'offline_in_hours' and a.ended_at is null and d.id = a.device_id and d.last_seen_at > a.started_at + interval '1 minute';
  end if;

  -- 6) the PC clock is far off
  if (rules->'clock_changed'->>'on')::boolean then
    v_n := coalesce((rules->'clock_changed'->'p'->>'min_minutes')::int, 5);
    for r in select d.id device_id, d.employee_id, d.hostname, d.clock_skew_ms, d.last_seen_at
               from monitor.devices d
              where d.status = 'active' and d.last_seen_at between v_from and p_now + interval '1 minute' and abs(d.clock_skew_ms) >= v_n * 60000::bigint loop
      perform app_private.monitor_alert_raise('clock_changed', r.employee_id, r.device_id, r.device_id || ':' || v_day, v_day, r.last_seen_at, r.last_seen_at,
        format('ساعة %s %s بـ %s دقيقة عن الوقت الحقيقي', r.hostname, case when r.clock_skew_ms > 0 then 'متقدمة' else 'متأخرة' end,
               round(abs(r.clock_skew_ms) / 60000.0)),
        jsonb_build_object('skew_ms', r.clock_skew_ms));
    end loop;
  end if;

  -- 7) the collector kept dying
  if (rules->'collector_unstable'->>'on')::boolean then
    v_n := coalesce((rules->'collector_unstable'->'p'->>'min_count')::int, 5);
    for r in select e.device_id, d.employee_id, count(*) n, min(e.at) t0, max(e.at) t1
               from monitor.events e join monitor.devices d on d.id = e.device_id
              where e.at >= v_from and e.at <= p_now and e.kind in ('collector_exit', 'collector_hung')
              group by 1, 2 having count(*) >= v_n loop
      perform app_private.monitor_alert_raise('collector_unstable', r.employee_id, r.device_id, r.device_id || ':' || v_day, v_day, r.t0, r.t1,
        format('جامع البيانات وقف أو علّق %s مرة النهارده (آخرها %s) — ممكن حد بيقفله من Task Manager', r.n, app_private.monitor_hm(r.t1)),
        jsonb_build_object('count', r.n));
    end loop;
  end if;

  -- 8) late, or not here yet
  if (rules->'late_start'->>'on')::boolean then
    v_n := coalesce((rules->'late_start'->'p'->>'grace_minutes')::int, 15);
    for r in select e.id employee_id, x.pol, f.first,
                    v_day + (x.pol->>'work_start')::time as start_local
               from monitor.employees e
               cross join lateral (select app_private.monitor_policy_for(e.id) pol) x
               cross join lateral (select min(a.minute) first from monitor.activity_minutes a
                                    where a.employee_id = e.id and a.minute >= v_from and a.minute <= p_now
                                      and a.mouse + a.keys > 0 and not a.locked) f
              where e.active and exists (select 1 from monitor.devices d where d.employee_id = e.id and d.status = 'active')
                and (x.pol->'work_days') @> to_jsonb(extract(dow from v_day)::int) loop
      if (r.first is null and (p_now at time zone 'Africa/Cairo') > r.start_local + make_interval(mins => v_n)
          and (p_now at time zone 'Africa/Cairo')::time < (r.pol->>'work_end')::time)
         or (r.first is not null and (r.first at time zone 'Africa/Cairo') > r.start_local + make_interval(mins => v_n)) then
        perform app_private.monitor_alert_raise('late_start', r.employee_id, null, r.employee_id || ':' || v_day, v_day,
          r.start_local at time zone 'Africa/Cairo', r.first,
          case when r.first is null then format('لسه مبدأش لحد %s (المواعيد %s)', app_private.monitor_hm(p_now), r.pol->>'work_start')
               else format('بدأ %s والمواعيد %s (متأخر %s دقيقة)', app_private.monitor_hm(r.first), r.pol->>'work_start',
                           (extract(epoch from (r.first at time zone 'Africa/Cairo') - r.start_local) / 60)::int) end,
          jsonb_build_object('first', r.first));
      end if;
    end loop;
  end if;

  -- 9) one long idle stretch in work hours
  if (rules->'idle_long'->>'on')::boolean then
    v_n := coalesce((rules->'idle_long'->'p'->>'min_minutes')::int, 45);
    for r in select distinct on (employee_id) employee_id, device_id, t0, t1, n
               from (select e.id employee_id, max(m.device_id::text)::uuid device_id, min(m.minute) t0, max(m.minute) t1, count(*) n
                       from monitor.employees e
                       cross join lateral (select app_private.monitor_policy_for(e.id) pol) x
                       cross join lateral (select mm.*, mm.minute - make_interval(mins => (row_number() over (order by mm.minute))::int) grp
                                             from app_private.monitor_minutes(e.id, v_from, p_now) mm where mm.state = 'idle') m
                      where e.active
                        and (m.minute at time zone 'Africa/Cairo')::time between (x.pol->>'work_start')::time and (x.pol->>'work_end')::time
                      group by e.id, m.grp) s
              where n >= v_n
              order by employee_id, n desc loop
      perform app_private.monitor_alert_raise('idle_long', r.employee_id, r.device_id, r.employee_id || ':' || v_day, v_day, r.t0, r.t1 + interval '1 minute',
        format('%s دقيقة خمول ورا بعض (من %s لـ %s)', r.n, app_private.monitor_hm(r.t0), app_private.monitor_hm(r.t1)),
        jsonb_build_object('minutes', r.n));
    end loop;
  end if;

  return (select count(*) from monitor.alerts where id > v_before);
end $$;
revoke all on function app_private.monitor_scan(boolean, timestamptz) from public, anon, authenticated;

-- every heartbeat may start a scan (at most once a minute); a failing scan never fails the heartbeat
create function app_private.monitor_scan_trigger()
returns trigger language plpgsql security definer set search_path = public, app_private as $$
begin
  begin
    perform app_private.monitor_scan(false);
  exception when others then
    raise warning 'monitor scan failed: %', sqlerrm;
  end;
  return null;
end $$;
revoke all on function app_private.monitor_scan_trigger() from public, anon, authenticated;
create trigger monitor_scan after update of last_seen_at on monitor.devices
  for each statement execute function app_private.monitor_scan_trigger();

-- =====================================================================
-- dashboard
-- =====================================================================
-- the alerts this person may see: monitor_alerts + the employees they follow
create function public.monitor_alerts(p_status text default 'open', p_employee bigint default null,
                                      p_from date default null, p_to date default null, p_limit int default 200)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_require('monitor_alerts'); v_scope bigint[] := app_private.monitor_scope(v_me);
begin
  if p_status is not null and p_status not in ('open', 'acknowledged', 'dismissed', 'all') then
    raise exception 'حالة مش معروفة: %', p_status using errcode = '22023';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', a.id, 'kind', a.kind, 'label', app_private.monitor_alert_label(a.kind), 'severity', a.severity,
             'employee_id', a.employee_id, 'employee', e.full_name, 'group', g.name, 'device_id', a.device_id, 'device', d.hostname,
             'day', a.day, 'started_at', a.started_at, 'ended_at', a.ended_at, 'title', a.title, 'detail', a.detail,
             'status', a.status, 'handled_by', coalesce(nullif(btrim(p.full_name), ''), p.email), 'handled_at', a.handled_at,
             'note', a.note, 'created_at', a.created_at, 'updated_at', a.updated_at)
           order by a.created_at desc)
      from (select * from monitor.alerts a
             where (coalesce(p_status, 'open') = 'all' or a.status = coalesce(p_status, 'open'))
               and (p_employee is null or a.employee_id = p_employee)
               and (p_from is null or a.day >= p_from) and (p_to is null or a.day <= p_to)
               and (v_scope is null or a.employee_id = any (v_scope))
             order by a.created_at desc limit least(greatest(coalesce(p_limit, 200), 1), 1000)) a
      left join monitor.employees e on e.id = a.employee_id
      left join monitor.groups g on g.id = e.group_id
      left join monitor.devices d on d.id = a.device_id
      left join public.profiles p on p.id = a.handled_by), '[]');
end $$;

-- acknowledge («شفته»), dismiss («مش مشكلة») or reopen one alert, with a note
create function public.monitor_alert_handle(p_id bigint, p_status text, p_note text default null)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_require('monitor_alerts'); a monitor.alerts;
begin
  if p_status not in ('open', 'acknowledged', 'dismissed') then raise exception 'حالة مش معروفة: %', p_status using errcode = '22023'; end if;
  select * into a from monitor.alerts where id = p_id for update;
  if not found then raise exception 'التنبيه ده مش موجود' using errcode = 'P0002'; end if;
  if not (v_me is null or case when a.employee_id is null then app_private.monitor_scope(v_me) is null
                               else app_private.monitor_sees(v_me, a.employee_id) end) then
    raise exception 'الموظف ده مش في الأقسام اللي بتتابعها' using errcode = '42501';
  end if;
  update monitor.alerts set status = p_status, note = nullif(btrim(coalesce(p_note, '')), ''),
         handled_by = case when p_status = 'open' then null else v_me end,
         handled_at = case when p_status = 'open' then null else now() end, updated_at = now()
   where id = p_id;
  if p_status <> 'open' then perform app_private.notify_resolve('monitor:alert:' || p_id); end if;
  perform app_private.monitor_audit(v_me, 'alert_handled', p_id::text, jsonb_build_object('status', p_status, 'kind', a.kind, 'note', p_note));
end $$;

-- the rules, with what each one means
create function public.monitor_alert_rules()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := auth.uid();
begin
  if not (coalesce(auth.role(), '') = 'service_role' and v_me is null)
     and not (app_private.team_can(v_me, 'monitor_alerts') or app_private.team_can(v_me, 'monitor_manage')) then
    raise exception 'ليس لديك صلاحية: %', app_private.permission_label('monitor_alerts') using errcode = '42501';
  end if;
  return (select jsonb_agg(jsonb_build_object('kind', r.kind, 'label', app_private.monitor_alert_label(r.kind), 'enabled', r.enabled,
                                              'severity', r.severity, 'params', r.params, 'updated_at', r.updated_at,
                                              'open', (select count(*) from monitor.alerts a where a.kind = r.kind and a.status = 'open'))
                          order by r.sort)
            from monitor.alert_rules r);
end $$;

create function public.monitor_alert_rule_set(p_kind text, p_enabled boolean, p_severity text, p_params jsonb default null)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_require('monitor_manage'); r monitor.alert_rules; k text; v jsonb;
begin
  select * into r from monitor.alert_rules where kind = p_kind for update;
  if not found then raise exception 'قاعدة مش معروفة: %', p_kind using errcode = '22023'; end if;
  if p_severity not in ('high', 'medium', 'low') then raise exception 'الأهمية لازم تكون high أو medium أو low' using errcode = '22023'; end if;
  v := coalesce(p_params, r.params);
  for k in select jsonb_object_keys(v) loop
    if not r.params ? k then raise exception 'إعداد مش معروف للقاعدة: %', k using errcode = '22023'; end if;
    if jsonb_typeof(v->k) <> 'number' or (v->>k)::numeric not between 1 and 600 or (v->>k)::numeric <> round((v->>k)::numeric) then
      raise exception 'القيمة لازم تكون رقم صحيح من 1 لـ 600' using errcode = '22023';
    end if;
  end loop;
  update monitor.alert_rules set enabled = coalesce(p_enabled, enabled), severity = p_severity, params = r.params || v,
         updated_at = now(), updated_by = v_me
   where kind = p_kind;
  perform app_private.monitor_audit(v_me, 'alert_rule_set', p_kind,
                                    jsonb_build_object('enabled', p_enabled, 'severity', p_severity, 'params', v));
end $$;

-- «افحص دلوقتي»
create function public.monitor_scan_now()
returns int language plpgsql volatile security definer set search_path = public, app_private as $$
begin
  perform app_private.monitor_require('monitor_manage');
  return app_private.monitor_scan(true);
end $$;

do $$ declare f text; begin
  foreach f in array array[
      'public.monitor_alerts(text, bigint, date, date, int)', 'public.monitor_alert_handle(bigint, text, text)',
      'public.monitor_alert_rules()', 'public.monitor_alert_rule_set(text, boolean, text, jsonb)', 'public.monitor_scan_now()'] loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated, service_role', f);
  end loop;
end $$;

-- the sidebar number: open alerts this person may see (0 without the permission)
create or replace function public.nav_counts()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare me uuid := auth.uid(); v_scope bigint[];
begin
  if not app_private.is_active_member() then raise exception 'غير مصرح' using errcode = '42501'; end if;
  v_scope := app_private.monitor_scope(me);
  return jsonb_build_object(
    'catalog', (select count(*) from public.products),
    'noon_at', (select max(finished_at) from public.noon_sync_runs where status = 'completed'),
    'losing', (select count(*) from public.product_prices pp join public.product_movement m on m.product_id = pp.product_id
                where pp.margin_now < 0 and coalesce(m.stock_qty, 0) > 0),
    'review', (select count(*) from public.products where public.is_review_status(match_status)),
    'offers_losing', (select count(*) from public.running_offers() o where o.status = 'running' and o.profit < 0),
    'team', (select count(*) from public.team_tasks t where t.to_user = me and t.status <> 'done')
          + (select count(*) from public.team_work_items w where w.assignee = me
               and w.status not in ('confirmed', 'closed')),
    'monitor_alerts', case when app_private.team_can(me, 'monitor_alerts') then
                        (select count(*) from monitor.alerts a where a.status = 'open'
                            and (v_scope is null or a.employee_id = any (v_scope))) else 0 end);
end $$;
revoke all on function public.nav_counts() from public, anon;
grant execute on function public.nav_counts() to authenticated;
