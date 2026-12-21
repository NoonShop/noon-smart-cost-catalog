-- =====================================================================
-- Noon Smart Cost Catalog — 0097: «رقيب» and شؤون الموظفين — each person's own hours, and the fingerprint (2026-12-21)
--
--   * An employee with a shift or their own hours in HR is followed on those (start, end, work days): attendance,
--     lateness, «offline in work hours» alerts, and the PC agent's own idea of work time. Everyone else keeps the
--     company calendar. HR is the one place to set a person's hours.
--   * The day's fingerprint (first and last punch, as HR reads them) shows next to the PC's first and last activity.
-- =====================================================================

-- the person's HR schedule, only when HR gives them one (a shift or their own hours); null otherwise
create function app_private.monitor_hr_schedule(p_employee bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_strip_nulls(jsonb_build_object(
           'work_days', to_jsonb(coalesce(nullif(h.custom_work_days, '{}'), nullif(s.work_days, '{}'))),
           'work_start', to_char(coalesce(h.custom_start, s.start_time), 'HH24:MI'),
           'work_end', to_char(coalesce(h.custom_end, s.end_time), 'HH24:MI')))
    from monitor.employees e
    join public.hr_employees h on h.profile_id = e.profile_id
    left join public.hr_shifts s on s.id = h.shift_id
   where e.id = p_employee and h.active
     and (h.shift_id is not null or h.custom_start is not null or h.custom_end is not null or cardinality(h.custom_work_days) > 0)
     and coalesce(h.custom_start, s.start_time) < coalesce(h.custom_end, s.end_time, '23:59')
$$;
revoke all on function app_private.monitor_hr_schedule(bigint) from public, anon, authenticated;

-- company settings ← company hours ← the person's monitoring settings ← their HR hours (HR has the last word on hours)
create or replace function app_private.monitor_policy_for(p_employee bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce((select settings from monitor.policies where scope = 'company'), '{}')
      || app_private.monitor_work_settings()
      || coalesce((select settings from monitor.policies where scope = 'employee' and employee_id = p_employee), '{}')
      || coalesce(app_private.monitor_hr_schedule(p_employee), '{}')
$$;

-- the day's fingerprint, read like HR does: the person's PIN (their device number, else their code) on their device;
-- «out» only when the last punch is 30+ minutes after the first
create function app_private.monitor_punch(p_employee bigint, p_day date)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when x.first is not null then jsonb_build_object(
           'in', to_char(x.first, 'HH24:MI'),
           'out', case when x.last - x.first >= interval '30 minutes' then to_char(x.last, 'HH24:MI') end) end
    from monitor.employees e
    join public.hr_employees h on h.profile_id = e.profile_id
    cross join lateral (select min(p.punched_at) first, max(p.punched_at) last from public.hr_punches p
                         where p.device_user_id = coalesce(nullif(h.device_user_id, ''), h.code)
                           and (h.device_sn is null or p.device_sn = h.device_sn)
                           and p.punched_at >= p_day and p.punched_at < p_day + 1) x
   where e.id = p_employee
$$;
revoke all on function app_private.monitor_punch(bigint, date) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.monitor_attendance(p_from date, p_to date, p_group bigint DEFAULT NULL::bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'app_private'
AS $function$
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
             'absent', work_day and sm->>'first' is null and d <= v_today, 'off', app_private.monitor_off(id, d::date),
             'punch', app_private.monitor_punch(id, d::date))
           order by d desc, full_name)
      from (
        select e.id, e.full_name, g.name grp, dd::date d, pol,
               app_private.monitor_work_day(e.id, dd::date, pol) work_day,
               app_private.monitor_summary(e.id, app_private.monitor_day_start(dd::date), app_private.monitor_day_start(dd::date + 1)) sm
          from monitor.employees e
          left join lateral (select min(ts.id) id, string_agg(ts.name, '، ' order by ts.sort, ts.id) name
                               from public.team_section_members tm join public.team_sections ts on ts.id = tm.section_id
                              where tm.user_id = e.profile_id) g on true
          cross join generate_series(p_from, least(p_to, v_today), interval '1 day') dd
          cross join lateral (select app_private.monitor_policy_for(e.id) pol) p
         where e.active and (v_scope is null or e.id = any (v_scope)) and (p_group is null or app_private.monitor_in_section(e.profile_id, p_group))) t), '[]');
end $function$
;

CREATE OR REPLACE FUNCTION public.monitor_day(p_employee bigint, p_day date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'app_private'
AS $function$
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
                   from monitor.employees e left join lateral (select min(ts.id) id, string_agg(ts.name, '، ' order by ts.sort, ts.id) name
                               from public.team_section_members tm join public.team_sections ts on ts.id = tm.section_id
                              where tm.user_id = e.profile_id) g on true where e.id = p_employee),
    'day', v_day,
    'shift', jsonb_build_object('start', v_pol->>'work_start', 'end', v_pol->>'work_end',
                                'work_day', app_private.monitor_work_day(p_employee, v_day, v_pol), 'off', app_private.monitor_off(p_employee, v_day), 'hr', app_private.monitor_hr_schedule(p_employee) is not null,
                                'punch', app_private.monitor_punch(p_employee, v_day)),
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
end $function$
;
