-- =====================================================================
-- Noon Smart Cost Catalog — 0099: «جهازي» — a person sees what «رقيب» keeps about them (2026-12-21)
--
-- Anyone on the team who is followed sees their own days (first/last activity, work, idle, breaks, away, the
-- fingerprint, holidays and leaves), their breaks and «كنت فين؟» answers with the manager's decision, their PCs, and
-- what is collected (screenshots per hour, window titles, blur). Never screenshots, never anyone else's data, and
-- not the «suspicious» minutes (the rules that find them are not taught to the person they watch).
-- =====================================================================

create function public.monitor_me(p_from date default null, p_to date default null)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := auth.uid();
        v_today date := (now() at time zone 'Africa/Cairo')::date;
        v_to date := least(coalesce(p_to, v_today), v_today);
        v_from date := coalesce(p_from, v_to - 13);
        v_emp monitor.employees%rowtype; v_pol jsonb;
begin
  if v_me is null or not app_private.is_active_member() then raise exception 'غير مصرح' using errcode = '42501'; end if;
  if v_to < v_from or v_to - v_from > 62 then raise exception 'اختار فترة لحد 62 يوم' using errcode = '22023'; end if;
  select * into v_emp from monitor.employees where profile_id = v_me;
  if v_emp.id is null or not v_emp.active then return jsonb_build_object('followed', false); end if;
  v_pol := app_private.monitor_policy_for(v_emp.id);
  return jsonb_build_object(
    'followed', true,
    'consent_at', v_emp.consent_at,
    'from', v_from, 'to', v_to,
    'shift', jsonb_build_object('start', v_pol->>'work_start', 'end', v_pol->>'work_end', 'days', v_pol->'work_days',
                                'hr', app_private.monitor_hr_schedule(v_emp.id) is not null),
    'collects', jsonb_build_object('screenshots_per_hour', (v_pol->>'screenshots_per_hour')::int,
                                   'screenshots_outside_hours', (v_pol->>'screenshots_outside_hours')::boolean,
                                   'screenshot_blur', (v_pol->>'screenshot_blur')::boolean,
                                   'track_titles', (v_pol->>'track_titles')::boolean,
                                   'screenshot_keep_days', (v_pol->>'screenshot_keep_days')::int,
                                   'break_button', (v_pol->>'break_button')::boolean,
                                   'ask_away', (v_pol->>'ask_away')::boolean),
    'devices', (select coalesce(jsonb_agg(jsonb_build_object('hostname', d.hostname, 'version', d.agent_version, 'last_seen', d.last_seen_at)
                                          order by d.last_seen_at desc nulls last), '[]')
                  from monitor.devices d where d.employee_id = v_emp.id and d.status = 'active'),
    'days', (select coalesce(jsonb_agg(jsonb_build_object(
                       'day', x.d, 'work_day', app_private.monitor_work_day(v_emp.id, x.d, v_pol), 'off', app_private.monitor_off(v_emp.id, x.d),
                       'punch', app_private.monitor_punch(v_emp.id, x.d),
                       'first', sm->'first', 'last', sm->'last', 'work', (sm->>'work')::int, 'idle', (sm->>'idle')::int,
                       'break', (sm->>'break')::int, 'away', (sm->>'away')::int, 'locked', (sm->>'locked')::int)
                     order by x.d desc), '[]')
               from generate_series(v_from, v_to, interval '1 day') g(d0)
               cross join lateral (select g.d0::date d) x
               cross join lateral (select app_private.monitor_summary(v_emp.id, app_private.monitor_day_start(x.d), app_private.monitor_day_start(x.d + 1)) sm) s),
    'periods', (select coalesce(jsonb_agg(jsonb_build_object(
                         'kind', p.kind, 'label', app_private.monitor_reason_label(p.reason), 'source', p.source,
                         'from', p.started_at, 'to', p.ended_at, 'auto_ended', p.auto_ended,
                         'minutes', round(extract(epoch from coalesce(p.ended_at, least(now(), p.started_at + interval '4 hours')) - p.started_at) / 60)::int,
                         'rejected', p.rejected, 'reviewed', p.reviewed_at is not null) order by p.started_at desc), '[]')
                  from monitor.away_periods p
                 where p.employee_id = v_emp.id and p.started_at < app_private.monitor_day_start(v_to + 1)
                   and coalesce(p.ended_at, now()) > app_private.monitor_day_start(v_from)));
end $$;
revoke all on function public.monitor_me(date, date) from public, anon;
grant execute on function public.monitor_me(date, date) to authenticated, service_role;
