-- =====================================================================
-- Noon Smart Cost Catalog — 0080: «رقيب» breaks and «كنت فين؟» (2026-12-17)
--
-- The employee's own word for time away from the PC (agent/crates/raqeeb-core/src/presence.rs):
--   break_start {reason, sid} / break_end {reason, from, to, auto, sid}   the red dot's «ابدأ استراحة» … «رجعت»
--                                                                       (ends by itself after break_max_minutes)
--   away_explained {from, to, reason, sid}                              the answer to «كنت فين من … لـ …؟»
--   away_asked {from, to, sid}                                          asked (an unanswered one stays «خامل»)
-- A trigger on monitor.events turns them into monitor.away_periods. The minute rule (app_private.monitor_minutes)
-- then has two more states:
--   break  inside a break (استراحة، صلاة، غدا, or «كنت فين؟» → استراحة / ظرف شخصي) — not work, not idle
--   away   «كنت فين؟» → اجتماع / مكالمة شغل / شغل بعيد عن الجهاز, over minutes that were idle, locked or missing
-- Minutes with no data inside a period (the PC slept) are added with device_id null; «first» / «last» / lateness
-- still come from minutes the PC really reported. Whoever follows the employee may mark a period «مش مقبول»
-- (it goes back to idle), audited.
-- New policy keys: break_button, break_max_minutes, ask_away, ask_away_minutes.
-- A PC that goes quiet during an open break is not an «offline in work hours» alert.
-- =====================================================================

update monitor.policies set settings = settings || jsonb_build_object(
  'break_button', true, 'break_max_minutes', 60, 'ask_away', true, 'ask_away_minutes', 10) where scope = 'company';

create or replace function app_private.monitor_policy_valid(v_s jsonb)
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
     or (v_s ? 'break_max_minutes' and not (jsonb_typeof(v_s->'break_max_minutes') = 'number'
                                            and (v_s->>'break_max_minutes')::numeric between 0 and 240))
     or (v_s ? 'ask_away_minutes' and not (jsonb_typeof(v_s->'ask_away_minutes') = 'number'
                                           and (v_s->>'ask_away_minutes')::numeric between 5 and 240))
     or (v_s ? 'break_button' and jsonb_typeof(v_s->'break_button') <> 'boolean')
     or (v_s ? 'ask_away' and jsonb_typeof(v_s->'ask_away') <> 'boolean')
     or (v_s ? 'work_start' and not coalesce(v_s->>'work_start' ~ '^([01]\d|2[0-3]):[0-5]\d$', false))
     or (v_s ? 'work_end' and not coalesce(v_s->>'work_end' ~ '^([01]\d|2[0-3]):[0-5]\d$', false)))
$$;

create table monitor.away_periods (
  id          bigint generated always as identity primary key,
  device_id   uuid not null references monitor.devices(id) on delete cascade,
  employee_id bigint not null references monitor.employees(id) on delete cascade,
  kind        text not null check (kind in ('break', 'away')),
  reason      text not null check (reason in ('break', 'prayer', 'lunch', 'meeting', 'phone', 'offsite', 'personal', 'other')),
  source      text not null check (source in ('button', 'asked')),
  started_at  timestamptz not null,
  ended_at    timestamptz check (ended_at is null or ended_at > started_at),   -- null = a break still going
  auto_ended  boolean not null default false,                                 -- nobody pressed «رجعت»
  rejected    boolean not null default false,                                 -- «مش مقبول»: the minutes go back to idle
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  created_at  timestamptz not null default now(),
  unique (device_id, started_at, source)
);
create index on monitor.away_periods (employee_id, started_at);
alter table monitor.away_periods enable row level security;

create function app_private.monitor_reason(p text)
returns text language sql immutable set search_path = '' as $$
  select case when p in ('break', 'prayer', 'lunch', 'meeting', 'phone', 'offsite', 'personal') then p else 'other' end
$$;
revoke all on function app_private.monitor_reason(text) from public, anon, authenticated;

create function app_private.monitor_reason_label(p text)
returns text language sql immutable set search_path = '' as $$
  select case p when 'break' then 'استراحة' when 'prayer' then 'صلاة' when 'lunch' then 'غدا' when 'meeting' then 'اجتماع'
                when 'phone' then 'مكالمة شغل' when 'offsite' then 'شغل بعيد عن الجهاز' when 'personal' then 'ظرف شخصي'
                else 'سبب تاني' end
$$;
revoke all on function app_private.monitor_reason_label(text) from public, anon, authenticated;

-- an RFC 3339 time from the agent, or null (never an error: a bad event must not fail a whole batch)
create function app_private.monitor_ts(p text)
returns timestamptz language plpgsql immutable set search_path = '' as $$
begin
  if p !~ '^\d{4}-\d\d-\d\dT\d\d:\d\d(:\d\d(\.\d+)?)?(Z|[+-]\d\d:?\d\d)$' then return null; end if;
  return p::timestamptz;
exception when others then return null;
end $$;
revoke all on function app_private.monitor_ts(text) from public, anon, authenticated;

create function monitor.events_to_periods()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_emp bigint; v_from timestamptz; v_to timestamptz; v_reason text := app_private.monitor_reason(new.data->>'reason');
begin
  select coalesce((select du.employee_id from monitor.device_users du
                    where du.device_id = new.device_id and du.win_sid = new.data->>'sid'), d.employee_id)
    into v_emp from monitor.devices d where d.id = new.device_id;
  if v_emp is null then return null; end if;

  if new.kind = 'break_start' then
    -- a break left open (the end never arrived) stops where the new one starts
    update monitor.away_periods set ended_at = new.at, auto_ended = true
     where device_id = new.device_id and source = 'button' and ended_at is null and started_at < new.at;
    insert into monitor.away_periods (device_id, employee_id, kind, reason, source, started_at)
    values (new.device_id, v_emp, 'break', v_reason, 'button', new.at) on conflict do nothing;

  elsif new.kind = 'break_end' then
    v_from := app_private.monitor_ts(new.data->>'from');
    v_to := coalesce(app_private.monitor_ts(new.data->>'to'), new.at);
    update monitor.away_periods set ended_at = greatest(v_to, started_at + interval '1 second'),
                                    auto_ended = coalesce((new.data->>'auto')::boolean, false)
     where device_id = new.device_id and source = 'button' and ended_at is null
       and (v_from is null or started_at = v_from or started_at <= v_to);
    if not found and v_from is not null and v_from < v_to and v_to - v_from <= interval '12 hours' then
      -- the start never arrived (or arrived later): keep the whole break from the end event
      insert into monitor.away_periods (device_id, employee_id, kind, reason, source, started_at, ended_at, auto_ended)
      values (new.device_id, v_emp, 'break', v_reason, 'button', v_from, v_to, coalesce((new.data->>'auto')::boolean, false))
      on conflict (device_id, started_at, source) do update set ended_at = excluded.ended_at
        where monitor.away_periods.ended_at is null;
    end if;

  elsif new.kind = 'away_explained' then
    v_from := app_private.monitor_ts(new.data->>'from');
    v_to := app_private.monitor_ts(new.data->>'to');
    if v_from is not null and v_to is not null and v_from < v_to and v_to <= new.at + interval '2 minutes'
       and v_to - v_from <= interval '12 hours' then
      insert into monitor.away_periods (device_id, employee_id, kind, reason, source, started_at, ended_at)
      values (new.device_id, v_emp, case when v_reason in ('meeting', 'phone', 'offsite') then 'away' else 'break' end,
              v_reason, 'asked', v_from, v_to)
      on conflict do nothing;
    end if;
  end if;
  return null;
exception when others then
  raise warning 'away period from event % failed: %', new.id, sqlerrm;
  return null;
end $$;

create trigger events_to_periods after insert on monitor.events
  for each row when (new.kind in ('break_start', 'break_end', 'away_explained'))
  execute function monitor.events_to_periods();

-- ---------- the minute rule, with breaks and explained time ----------
create or replace function app_private.monitor_minutes(p_employee bigint, p_from timestamptz, p_to timestamptz)
returns table (minute timestamptz, device_id uuid, state text, active_seconds int, real_input int, injected int, app text, title text)
language sql stable security definer set search_path = '' as $$
  with s as (
    select greatest(coalesce((app_private.monitor_policy_for(p_employee)->>'idle_after_seconds')::int, 180), 30) as idle
  ), per as (   -- explained periods touching the range (an open break: up to now, 4 hours at most)
    select kind, date_trunc('minute', started_at) a,
           least(coalesce(ended_at, least(now(), started_at + interval '4 hours')), p_to) b
      from monitor.away_periods
     where employee_id = p_employee and not rejected
       and started_at < p_to and coalesce(ended_at, now()) > p_from
  ), pm as (    -- every explained minute; a break wins over «away»
    select distinct on (g) g as minute, per.kind
      from per
      cross join generate_series(greatest(per.a, date_trunc('minute', p_from)), per.b - interval '1 second', interval '1 minute') g
     where g >= p_from
     order by g, (per.kind = 'break') desc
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
  ), base as (
    select m.minute, m.device_id,
           case when m.locked then 'locked'
                when m.mouse_injected + m.keys_injected >= 10 and m.mouse + m.keys = 0 then 'suspicious'
                when m.last_real is not null and m.minute - m.last_real < make_interval(secs => s.idle) then 'active'
                else 'idle' end as st,
           m.active_seconds::int asec, (m.mouse + m.keys)::int ri, (m.mouse_injected + m.keys_injected)::int inj, m.app, m.title
      from m, s
     where m.minute >= p_from
  )
  select coalesce(b.minute, pm.minute), b.device_id,
         case when b.minute is null then pm.kind
              when pm.kind = 'break' and b.st <> 'suspicious' then 'break'
              when pm.kind = 'away' and b.st in ('idle', 'locked') then 'away'
              else b.st end,
         coalesce(b.asec, 0), coalesce(b.ri, 0), coalesce(b.inj, 0), b.app, b.title
    from base b
    full join pm on pm.minute = b.minute
   order by 1
$$;

create or replace function app_private.monitor_summary(p_employee bigint, p_from timestamptz, p_to timestamptz)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'first',      min(minute) filter (where device_id is not null),
    'last',       max(minute) filter (where device_id is not null),
    'work',       count(*) filter (where state = 'active'),
    'idle',       count(*) filter (where state = 'idle'),
    'locked',     count(*) filter (where state = 'locked'),
    'suspicious', count(*) filter (where state = 'suspicious'),
    'break',      count(*) filter (where state = 'break'),
    'away',       count(*) filter (where state = 'away'),
    'online',     count(*) filter (where device_id is not null),
    'activity',   case when count(*) filter (where state = 'active') > 0
                       then round(100.0 * sum(least(active_seconds, 60)) filter (where state = 'active')
                                  / (60 * count(*) filter (where state = 'active')))::int end)
    from app_private.monitor_minutes(p_employee, p_from, p_to)
$$;

-- the open break of an employee, if any
create function app_private.monitor_open_break(p_employee bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('since', started_at, 'reason', reason, 'label', app_private.monitor_reason_label(reason))
    from monitor.away_periods
   where employee_id = p_employee and source = 'button' and ended_at is null and not rejected
     and started_at > now() - interval '4 hours'
   order by started_at desc limit 1
$$;
revoke all on function app_private.monitor_open_break(bigint) from public, anon, authenticated;

-- ---------- «الآن»: + who is on a break ----------
create or replace function public.monitor_live()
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
                               when br.b is not null then 'break'
                               when not coalesce(d.last_seen_at > now() - interval '3 minutes', false) then 'offline'
                               when lm.minute is null or lm.minute < now() - interval '4 minutes' then 'idle'
                               else lm.state end,
                 'on_break', br.b,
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
                              where device_id is not null order by minute desc limit 1) lm on true
          cross join lateral (select app_private.monitor_open_break(e.id) b) br
         where e.active and (v_scope is null or e.id = any (v_scope))) t), '[]');
end $$;

-- ---------- one employee's day: + the periods ----------
create or replace function public.monitor_day(p_employee bigint, p_day date default null)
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
    'minutes', (select coalesce(jsonb_agg(jsonb_build_array(minute, state, app, title) order by minute), '[]')
                  from app_private.monitor_minutes(p_employee, v_from, v_to)),
    'apps', (select coalesce(jsonb_agg(jsonb_build_object('app', app, 'minutes', n) order by n desc), '[]')
               from (select coalesce(app, '—') app, count(*) n from app_private.monitor_minutes(p_employee, v_from, v_to)
                      where state = 'active' group by 1 order by 2 desc limit 15) a),
    -- breaks and «كنت فين؟» answers, rejected ones too (marked)
    'periods', (select coalesce(jsonb_agg(jsonb_build_object(
                         'id', p.id, 'kind', p.kind, 'reason', p.reason, 'label', app_private.monitor_reason_label(p.reason),
                         'source', p.source, 'from', p.started_at, 'to', p.ended_at, 'auto_ended', p.auto_ended,
                         'minutes', round(extract(epoch from coalesce(p.ended_at, least(now(), p.started_at + interval '4 hours')) - p.started_at) / 60)::int,
                         'rejected', p.rejected, 'reviewed_by', r.full_name) order by p.started_at), '[]')
                  from monitor.away_periods p left join public.profiles r on r.id = p.reviewed_by
                 where p.employee_id = p_employee and p.started_at < v_to and coalesce(p.ended_at, now()) > v_from),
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

-- «مش مقبول» / «مقبول» on a break or an answer, by whoever follows the employee
create function public.monitor_period_review(p_id bigint, p_rejected boolean)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_viewer(); p monitor.away_periods;
begin
  select * into p from monitor.away_periods where id = p_id;
  if not found then raise exception 'الفترة دي مش موجودة' using errcode = 'P0002'; end if;
  perform app_private.monitor_check_employee(v_me, p.employee_id);
  update monitor.away_periods set rejected = coalesce(p_rejected, false), reviewed_by = v_me, reviewed_at = now() where id = p_id;
  perform app_private.monitor_audit(v_me, 'period_reviewed', p_id::text,
                                    jsonb_build_object('employee_id', p.employee_id, 'reason', p.reason, 'rejected', coalesce(p_rejected, false),
                                                       'from', p.started_at, 'to', p.ended_at));
end $$;
revoke all on function public.monitor_period_review(bigint, boolean) from public, anon;
grant execute on function public.monitor_period_review(bigint, boolean) to authenticated, service_role;

-- ---------- alerts: a PC that sleeps during a break is not «offline in work hours» ----------
create or replace function app_private.monitor_alert_raise(p_kind text, p_employee bigint, p_device uuid, p_key text, p_day date,
                                                          p_started timestamptz, p_ended timestamptz, p_title text, p_detail jsonb)
returns bigint language plpgsql volatile security definer set search_path = public, app_private as $$
declare r monitor.alert_rules; v_id bigint; v_new boolean; v_name text; v_host text; u uuid;
begin
  if p_kind = 'offline_in_hours' and p_employee is not null
     and exists (select 1 from monitor.away_periods ap
                  where ap.employee_id = p_employee and not ap.rejected and ap.started_at <= p_started + interval '5 minutes'
                    and coalesce(ap.ended_at, now()) >= p_started) then
    return null;
  end if;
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
