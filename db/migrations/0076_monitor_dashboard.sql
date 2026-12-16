-- =====================================================================
-- Noon Smart Cost Catalog — 0076: «رقيب» dashboard reads (2026-12-16)
--
-- What the «متابعة الأجهزة» page shows. Every function checks the permission and the scope
-- (monitor_view_all / monitor_manage: everybody; monitor_view_group: the employees of the groups this person
-- supervises). Screenshots need monitor_screenshots on top; opening one full size is written to the audit log.
--
-- One rule for the state of a minute, used everywhere (app_private.monitor_minutes):
--   locked      the session was locked most of the minute
--   suspicious  input came only from software (≥ 10 injected events, no real ones) — mouse-jiggler programs
--   active      real input in this minute or within the policy's idle_after_seconds before it (reading counts)
--   idle        otherwise
--   (no row = the PC was off, asleep, signed out or offline-and-not-yet-sent)
-- Days are Cairo days (Africa/Cairo); times are stored in UTC.
-- =====================================================================

create function app_private.monitor_day_start(p_day date)
returns timestamptz language sql immutable set search_path = '' as $$
  select (p_day::timestamp at time zone 'Africa/Cairo')
$$;
revoke all on function app_private.monitor_day_start(date) from public, anon, authenticated;

-- one row per minute for an employee (two PCs at the same minute: the busier one)
create function app_private.monitor_minutes(p_employee bigint, p_from timestamptz, p_to timestamptz)
returns table (minute timestamptz, device_id uuid, state text, active_seconds int, real_input int, injected int, app text, title text)
language sql stable security definer set search_path = '' as $$
  with s as (
    select greatest(coalesce((app_private.monitor_policy_for(p_employee)->>'idle_after_seconds')::int, 180), 30) as idle
  ), one as (
    select distinct on (a.minute) a.*
      from monitor.activity_minutes a
     where a.employee_id = p_employee and a.minute >= p_from - interval '1 hour' and a.minute < p_to
     order by a.minute, a.active_seconds desc, a.device_id
  ), m as (
    select one.*,
           max(case when one.mouse + one.keys > 0 and not one.locked then one.minute end)
             over (order by one.minute rows between unbounded preceding and current row) as last_real
      from one
  )
  select m.minute, m.device_id,
         case when m.locked then 'locked'
              when m.mouse_injected + m.keys_injected >= 10 and m.mouse + m.keys = 0 then 'suspicious'
              when m.last_real is not null and m.minute - m.last_real < make_interval(secs => s.idle) then 'active'
              else 'idle' end,
         m.active_seconds::int, (m.mouse + m.keys)::int, (m.mouse_injected + m.keys_injected)::int, m.app, m.title
    from m, s
   where m.minute >= p_from
   order by m.minute
$$;
revoke all on function app_private.monitor_minutes(bigint, timestamptz, timestamptz) from public, anon, authenticated;

-- totals of a set of minutes
create function app_private.monitor_summary(p_employee bigint, p_from timestamptz, p_to timestamptz)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'first',      min(minute),
    'last',       max(minute),
    'work',       count(*) filter (where state = 'active'),
    'idle',       count(*) filter (where state = 'idle'),
    'locked',     count(*) filter (where state = 'locked'),
    'suspicious', count(*) filter (where state = 'suspicious'),
    'online',     count(*),
    -- like the paid tools: seconds with real input ÷ seconds counted as work
    'activity',   case when count(*) filter (where state = 'active') > 0
                       then round(100.0 * sum(least(active_seconds, 60)) filter (where state = 'active')
                                  / (60 * count(*) filter (where state = 'active')))::int end)
    from app_private.monitor_minutes(p_employee, p_from, p_to)
$$;
revoke all on function app_private.monitor_summary(bigint, timestamptz, timestamptz) from public, anon, authenticated;

create function app_private.monitor_check_employee(p_uid uuid, p_employee bigint)
returns void language plpgsql stable security definer set search_path = public, app_private as $$
begin
  if not exists (select 1 from monitor.employees where id = p_employee) then
    raise exception 'الموظف ده مش موجود' using errcode = 'P0002';
  end if;
  if not app_private.monitor_sees(p_uid, p_employee) then
    raise exception 'الموظف ده مش في الأقسام اللي بتتابعها' using errcode = '42501';
  end if;
end $$;
revoke all on function app_private.monitor_check_employee(uuid, bigint) from public, anon, authenticated;

-- ---------- «الآن»: every employee this person follows, live ----------
create function public.monitor_live()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_viewer(); v_scope bigint[] := app_private.monitor_scope(v_me);
        v_from timestamptz := app_private.monitor_day_start((now() at time zone 'Africa/Cairo')::date);
        v_shots boolean := v_me is null or app_private.team_can(v_me, 'monitor_screenshots');
begin
  return coalesce((
    select jsonb_agg(x order by x->>'sort', x->>'name')
      from (
        select jsonb_build_object(
                 'id', e.id, 'name', e.full_name, 'group', g.name, 'group_id', e.group_id,
                 'device', d.hostname, 'device_id', d.id, 'agent_version', d.agent_version,
                 'online', d.last_seen_at > now() - interval '3 minutes',
                 'last_seen', d.last_seen_at,
                 'state', case when d.id is null then 'no_device'
                               when not coalesce(d.last_seen_at > now() - interval '3 minutes', false) then 'offline'
                               when lm.minute is null or lm.minute < now() - interval '4 minutes' then 'idle'
                               else lm.state end,
                 'app', case when lm.minute > now() - interval '4 minutes' then lm.app end,
                 'title', case when lm.minute > now() - interval '4 minutes' then lm.title end,
                 'today', app_private.monitor_summary(e.id, v_from, now() + interval '1 minute'),
                 'last_shot', case when v_shots then (select max(s.taken_at) from monitor.screenshots s
                                                       where s.employee_id = e.id and s.taken_at >= v_from) end,
                 'sort', case when coalesce(d.last_seen_at > now() - interval '3 minutes', false) then '0' else '1' end
               ) as x
          from monitor.employees e
          left join monitor.groups g on g.id = e.group_id
          left join lateral (select * from monitor.devices dd where dd.employee_id = e.id and dd.status = 'active'
                              order by dd.last_seen_at desc nulls last limit 1) d on true
          left join lateral (select * from app_private.monitor_minutes(e.id, now() - interval '10 minutes', now() + interval '1 minute')
                              order by minute desc limit 1) lm on true
         where e.active and (v_scope is null or e.id = any (v_scope))) t), '[]');
end $$;

-- ---------- one employee's day ----------
create function public.monitor_day(p_employee bigint, p_day date default null)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare
  v_me uuid := app_private.monitor_viewer();
  v_day date := coalesce(p_day, (now() at time zone 'Africa/Cairo')::date);
  v_from timestamptz := app_private.monitor_day_start(v_day);
  v_to timestamptz := app_private.monitor_day_start(v_day + 1);
  v_shots boolean := v_me is null or app_private.team_can(v_me, 'monitor_screenshots');
  v_pol jsonb := app_private.monitor_policy_for(p_employee);
begin
  perform app_private.monitor_check_employee(v_me, p_employee);
  return jsonb_build_object(
    'employee', (select jsonb_build_object('id', e.id, 'name', e.full_name, 'group', g.name, 'code', e.code)
                   from monitor.employees e left join monitor.groups g on g.id = e.group_id where e.id = p_employee),
    'day', v_day,
    'shift', jsonb_build_object('start', v_pol->>'work_start', 'end', v_pol->>'work_end',
                                'work_day', (v_pol->'work_days') @> to_jsonb(extract(dow from v_day)::int)),
    'summary', app_private.monitor_summary(p_employee, v_from, v_to),
    -- [minute, state, app, title] — compact: up to 1440 of them
    'minutes', (select coalesce(jsonb_agg(jsonb_build_array(minute, state, app, title) order by minute), '[]')
                  from app_private.monitor_minutes(p_employee, v_from, v_to)),
    'apps', (select coalesce(jsonb_agg(jsonb_build_object('app', app, 'minutes', n) order by n desc), '[]')
               from (select coalesce(app, '—') app, count(*) n from app_private.monitor_minutes(p_employee, v_from, v_to)
                      where state = 'active' group by 1 order by 2 desc limit 15) a),
    'events', (select coalesce(jsonb_agg(jsonb_build_object('at', ev.at, 'kind', ev.kind, 'data', ev.data) order by ev.at), '[]')
                 from monitor.events ev
                where ev.at >= v_from and ev.at < v_to
                  and ev.device_id in (select id from monitor.devices where employee_id = p_employee
                                       union select device_id from monitor.device_users where employee_id = p_employee)
                  and ev.kind not in ('hook_reset')),
    'screenshots', case when v_shots then
                     (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'at', s.taken_at, 'black', s.is_black,
                                                                   'w', s.width, 'h', s.height) order by s.taken_at), '[]')
                        from monitor.screenshots s
                       where s.employee_id = p_employee and s.taken_at >= v_from and s.taken_at < v_to and s.stored) end);
end $$;

-- ---------- screenshots ----------
create function public.monitor_screenshots(p_employee bigint default null, p_day date default null, p_limit int default 120)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare
  v_me uuid := app_private.monitor_require('monitor_screenshots');
  v_scope bigint[] := app_private.monitor_scope(v_me);
  v_day date := coalesce(p_day, (now() at time zone 'Africa/Cairo')::date);
begin
  if p_employee is not null then perform app_private.monitor_check_employee(v_me, p_employee); end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', s.id, 'at', s.taken_at, 'employee_id', s.employee_id, 'employee', e.full_name,
             'w', s.width, 'h', s.height, 'black', s.is_black,
             -- the same picture as this PC's previous screenshot (a frozen or faked screen)
             'same_as_before', coalesce(s.phash = s.prev_phash, false),
             'app', a.app, 'title', a.title, 'state', a.state)
           order by s.taken_at desc)
      from (select s.*, (select p.phash from monitor.screenshots p
                          where p.device_id = s.device_id and p.stored and p.taken_at < s.taken_at
                          order by p.taken_at desc limit 1) prev_phash
              from monitor.screenshots s
             where s.stored and s.taken_at >= app_private.monitor_day_start(v_day) and s.taken_at < app_private.monitor_day_start(v_day + 1)
               and (p_employee is null or s.employee_id = p_employee)
               and (v_scope is null or s.employee_id = any (v_scope))
             order by s.taken_at desc limit least(greatest(coalesce(p_limit, 120), 1), 500)) s
      left join monitor.employees e on e.id = s.employee_id
      left join lateral (select m.app, m.title, m.state from app_private.monitor_minutes(s.employee_id,
                           date_trunc('minute', s.taken_at), date_trunc('minute', s.taken_at) + interval '1 minute') m limit 1) a on true), '[]');
end $$;

-- the storage path of one screenshot, for the monitor-shot Edge Function (called with the viewer's own token).
-- p_full: opened big → written to the audit log (thumbnails are not)
create function public.monitor_shot_open(p_id uuid, p_full boolean default false)
returns text language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_require('monitor_screenshots'); s monitor.screenshots;
begin
  select * into s from monitor.screenshots where id = p_id and stored;
  if not found then raise exception 'اللقطة دي مش موجودة' using errcode = 'P0002'; end if;
  if not app_private.monitor_sees(v_me, s.employee_id) then
    raise exception 'الموظف ده مش في الأقسام اللي بتتابعها' using errcode = '42501';
  end if;
  if coalesce(p_full, false) then
    perform app_private.monitor_audit(v_me, 'screenshot_viewed', p_id::text, jsonb_build_object('employee_id', s.employee_id, 'taken_at', s.taken_at));
  end if;
  return s.path;
end $$;

-- ---------- الحضور: one row per employee per day ----------
create function public.monitor_attendance(p_from date, p_to date, p_group bigint default null)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_viewer(); v_scope bigint[] := app_private.monitor_scope(v_me);
        v_today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if p_to < p_from or p_to - p_from > 62 then raise exception 'اختار فترة لحد 62 يوم' using errcode = '22023'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'employee_id', id, 'name', full_name, 'group', grp, 'day', d,
             'work_day', work_day, 'shift_start', pol->>'work_start', 'shift_end', pol->>'work_end',
             'first', sm->'first', 'last', sm->'last',
             'work', (sm->>'work')::int, 'idle', (sm->>'idle')::int, 'locked', (sm->>'locked')::int,
             'suspicious', (sm->>'suspicious')::int, 'activity', sm->'activity',
             -- minutes after the shift start of the first activity (work days only)
             'late', case when work_day and sm->>'first' is not null
                          then greatest(0, (extract(epoch from ((sm->>'first')::timestamptz at time zone 'Africa/Cairo')::time
                                                     - (pol->>'work_start')::time) / 60)::int) end,
             'absent', work_day and sm->>'first' is null and d <= v_today)
           order by d desc, full_name)
      from (
        select e.id, e.full_name, g.name grp, dd::date d, pol,
               (pol->'work_days') @> to_jsonb(extract(dow from dd)::int) work_day,
               app_private.monitor_summary(e.id, app_private.monitor_day_start(dd::date), app_private.monitor_day_start(dd::date + 1)) sm
          from monitor.employees e
          left join monitor.groups g on g.id = e.group_id
          cross join generate_series(p_from, least(p_to, v_today), interval '1 day') dd
          cross join lateral (select app_private.monitor_policy_for(e.id) pol) p
         where e.active and (v_scope is null or e.id = any (v_scope)) and (p_group is null or e.group_id = p_group)) t), '[]');
end $$;

-- ---------- البرامج والمواقع: where the work time went ----------
create function public.monitor_apps(p_from date, p_to date, p_employee bigint default null)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_viewer(); v_scope bigint[] := app_private.monitor_scope(v_me);
begin
  if p_to < p_from or p_to - p_from > 62 then raise exception 'اختار فترة لحد 62 يوم' using errcode = '22023'; end if;
  if p_employee is not null then perform app_private.monitor_check_employee(v_me, p_employee); end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('app', app, 'minutes', minutes, 'employees', employees, 'titles', titles) order by minutes desc)
      from (
        select coalesce(m.app, '—') app, count(*) minutes, count(distinct e.id) employees,
               (array_agg(distinct left(m.title, 80)) filter (where m.title is not null))[1:5] titles
          from monitor.employees e
          cross join lateral app_private.monitor_minutes(e.id, app_private.monitor_day_start(p_from), app_private.monitor_day_start(p_to + 1)) m
         where (v_scope is null or e.id = any (v_scope)) and (p_employee is null or e.id = p_employee) and m.state = 'active'
         group by 1 order by 2 desc limit 60) a), '[]');
end $$;

-- ---------- one device: what it reported, what it was told ----------
create function public.monitor_device_detail(p_device uuid)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_viewer(); d monitor.devices;
begin
  select * into d from monitor.devices where id = p_device;
  if not found then raise exception 'الجهاز ده مش موجود' using errcode = 'P0002'; end if;
  if not (v_me is null or app_private.team_can(v_me, 'monitor_manage') or app_private.monitor_sees(v_me, d.employee_id)) then
    raise exception 'الجهاز ده مش في الأقسام اللي بتتابعها' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'device', to_jsonb(d) - 'public_key' - case when v_me is null or app_private.team_can(v_me, 'monitor_manage') then '' else 'last_ip' end,
    'events', (select coalesce(jsonb_agg(jsonb_build_object('at', at, 'kind', kind, 'data', data) order by at desc), '[]')
                 from (select * from monitor.events where device_id = p_device order by at desc limit 80) x),
    'commands', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'kind', c.kind, 'created_at', c.created_at,
                                                              'by', p.full_name, 'delivered_at', c.delivered_at, 'done_at', c.done_at,
                                                              'ok', c.ok, 'result', c.result) order by c.id desc), '[]')
                   from (select * from monitor.commands where device_id = p_device order by id desc limit 20) c
                   left join public.profiles p on p.id = c.created_by),
    'queue', (select jsonb_build_object('batches_7d', count(*), 'rejected_7d', coalesce(sum(rejected), 0))
                from monitor.batches where device_id = p_device and received_at > now() - interval '7 days'));
end $$;

-- ---------- سجل التدقيق ----------
create function public.monitor_audit(p_before bigint default null, p_limit int default 100)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
begin
  perform app_private.monitor_require('monitor_manage');
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', a.id, 'at', a.at, 'actor', coalesce(nullif(btrim(p.full_name), ''), p.email),
                                        'action', a.action, 'target', a.target, 'detail', a.detail) order by a.id desc)
      from (select * from monitor.audit_log where p_before is null or id < p_before
             order by id desc limit least(greatest(coalesce(p_limit, 100), 1), 500)) a
      left join public.profiles p on p.id = a.actor), '[]');
end $$;

-- the site's active users, to pick group supervisors
create function public.monitor_people()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
begin
  perform app_private.monitor_require('monitor_manage');
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', p.id, 'name', coalesce(nullif(btrim(p.full_name), ''), p.email), 'role', p.role,
                                        'can_view_group', app_private.team_can(p.id, 'monitor_view_group'))
           order by coalesce(nullif(btrim(p.full_name), ''), p.email))
      from public.profiles p where p.active), '[]');
end $$;

-- outstanding enrollment codes (the code itself is never stored, only who it is for and until when)
create function public.monitor_enroll_codes()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
begin
  perform app_private.monitor_require('monitor_manage');
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', c.id, 'employee', e.full_name, 'created_at', c.created_at, 'expires_at', c.expires_at,
                                        'used_at', c.used_at, 'device', d.hostname, 'ring', c.ring) order by c.id desc)
      from (select * from monitor.enroll_codes order by id desc limit 50) c
      left join monitor.employees e on e.id = c.employee_id
      left join monitor.devices d on d.id = c.device_id), '[]');
end $$;

do $$ declare f text; begin
  foreach f in array array[
      'public.monitor_live()', 'public.monitor_day(bigint, date)', 'public.monitor_screenshots(bigint, date, int)',
      'public.monitor_shot_open(uuid, boolean)', 'public.monitor_attendance(date, date, bigint)',
      'public.monitor_apps(date, date, bigint)', 'public.monitor_device_detail(uuid)', 'public.monitor_audit(bigint, int)',
      'public.monitor_people()', 'public.monitor_enroll_codes()'] loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated, service_role', f);
  end loop;
end $$;
