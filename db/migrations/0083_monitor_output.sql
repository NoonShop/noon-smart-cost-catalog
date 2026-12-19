-- =====================================================================
-- Noon Smart Cost Catalog — 0083: «رقيب» report — the work done next to the time on the PC (2026-12-19)
--
-- Now that the followed employees are the team (0082), the monitoring report puts next to each one's PC work time
-- what they finished in the team in the same days:
--   submitted   items they delivered («تم التسليم» on a section item)
--   confirmed   their items the site or a supervisor confirmed
--   returned    their items sent back to them
--   tasks_done  general team tasks finished
-- The site shows «إنجاز» and «لكل ساعة شغل». Same permissions as the report; nothing new for anyone else.
-- =====================================================================

create function app_private.monitor_output(p_employee bigint, p_from date, p_to date)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when e.profile_id is not null then jsonb_build_object(
    'submitted', (select count(*) from public.team_work_events w
                   where w.actor = e.profile_id and w.kind = 'submit' and w.created_at >= t.a and w.created_at < t.b),
    'confirmed', (select count(*) from public.team_work_items i
                   where i.assignee = e.profile_id and i.confirmed_at >= t.a and i.confirmed_at < t.b),
    'returned',  (select count(*) from public.team_work_events w join public.team_work_items i on i.id = w.item_id
                   where i.assignee = e.profile_id and w.kind in ('return', 'escalated') and w.created_at >= t.a and w.created_at < t.b),
    'tasks_done', (select count(*) from public.team_tasks k
                    where k.to_user = e.profile_id and k.status = 'done' and k.done_at >= t.a and k.done_at < t.b)) end
    from monitor.employees e
   cross join (select app_private.monitor_day_start(p_from) a, app_private.monitor_day_start(p_to + 1) b) t
   where e.id = p_employee
$$;
revoke all on function app_private.monitor_output(bigint, date, date) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.monitor_report(p_from date, p_to date, p_group bigint DEFAULT NULL::bigint, p_employee bigint DEFAULT NULL::bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'app_private'
AS $function$
declare
  v_me uuid := app_private.monitor_viewer(); v_scope bigint[] := app_private.monitor_scope(v_me);
  v_alerts boolean := v_me is null or app_private.team_can(v_me, 'monitor_alerts');
  v_rows jsonb;
begin
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 92 then
    raise exception 'اختار فترة لحد 93 يوم' using errcode = '22023';
  end if;
  if p_employee is not null then perform app_private.monitor_check_employee(v_me, p_employee); end if;

  -- the rows once, as json (a stable function cannot keep a temp table)
  select coalesce(jsonb_agg(to_jsonb(r)), '[]') into v_rows
    from app_private.monitor_report_rows(p_from, p_to, v_scope, p_group, p_employee) r;

  return jsonb_build_object(
    'from', p_from, 'to', p_to,
    'employees', (
      select coalesce(jsonb_agg(jsonb_build_object(
               'id', s.employee_id, 'name', s.name, 'group_id', s.group_id, 'group', s.group_name,
               'work_days', s.work_days, 'present', s.present, 'absent', s.absent, 'late_days', s.late_days, 'late_minutes', s.late_minutes,
               'work', s.work, 'idle', s.idle, 'locked', s.locked, 'suspicious', s.suspicious, 'break', s.brk, 'away', s.away,
               'activity', case when s.work > 0 then round(100.0 * s.act / (60 * s.work))::int end,
               'avg_day', case when s.present > 0 then round(s.work::numeric / s.present)::int end,
               'avg_start', s.avg_start, 'avg_end', s.avg_end,
               'output', app_private.monitor_output(s.employee_id, p_from, p_to),
               'apps', (select coalesce(jsonb_agg(jsonb_build_object('app', a.app, 'minutes', a.n) order by a.n desc), '[]')
                          from (select coalesce(m.app, '—') app, count(*) n
                                  from app_private.monitor_minutes(s.employee_id, app_private.monitor_day_start(p_from), app_private.monitor_day_start(p_to + 1)) m
                                 where m.state = 'active' group by 1 order by 2 desc limit 3) a),
               'alerts', case when v_alerts then
                           (select jsonb_build_object('high', count(*) filter (where al.severity = 'high'),
                                                      'medium', count(*) filter (where al.severity = 'medium'),
                                                      'low', count(*) filter (where al.severity = 'low'),
                                                      'dismissed', count(*) filter (where al.status = 'dismissed'))
                              from monitor.alerts al where al.employee_id = s.employee_id and al.day between p_from and p_to) end)
             order by s.name), '[]')
        from (select (x->>'employee_id')::bigint employee_id, x->>'name' name, (x->>'group_id')::bigint group_id, x->>'group_name' group_name,
                     count(*) filter (where (x->>'work_day')::boolean) work_days,
                     count(*) filter (where x->>'first' is not null) present,
                     count(*) filter (where (x->>'absent')::boolean) absent,
                     count(*) filter (where (x->>'late')::int > 15) late_days,
                     coalesce(sum((x->>'late')::int) filter (where (x->>'late')::int > 15), 0) late_minutes,
                     sum((x->>'work')::int) work, sum((x->>'idle')::int) idle, sum((x->>'locked')::int) locked,
                     sum((x->>'suspicious')::int) suspicious, sum((x->>'act_seconds')::int) act,
                     sum((x->>'break')::int) brk, sum((x->>'away')::int) away,
                     app_private.monitor_avg_hm(array_agg((x->>'first')::timestamptz)) avg_start,
                     app_private.monitor_avg_hm(array_agg((x->>'last')::timestamptz)) avg_end
                from jsonb_array_elements(v_rows) x group by 1, 2, 3, 4) s),
    'groups', (
      select coalesce(jsonb_agg(jsonb_build_object('group', g.group_name, 'group_id', g.group_id, 'employees', g.n,
                                                   'work', g.work, 'absent', g.absent, 'late_days', g.late_days, 'suspicious', g.suspicious,
                                                   'activity', case when g.work > 0 then round(100.0 * g.act / (60 * g.work))::int end)
                                order by g.group_name nulls last), '[]')
        from (select x->>'group_name' group_name, (x->>'group_id')::bigint group_id, count(distinct x->>'employee_id') n,
                     sum((x->>'work')::int) work, count(*) filter (where (x->>'absent')::boolean) absent,
                     count(*) filter (where (x->>'late')::int > 15) late_days, sum((x->>'suspicious')::int) suspicious,
                     sum((x->>'act_seconds')::int) act
                from jsonb_array_elements(v_rows) x group by 1, 2) g),
    'days', (
      select coalesce(jsonb_agg(jsonb_build_object('day', d.day, 'work_day', d.work_day, 'present', d.present, 'absent', d.absent,
                                                   'work', d.work, 'idle', d.idle, 'suspicious', d.suspicious,
                                                   'break', d.brk, 'away', d.away) order by d.day), '[]')
        from (select x->>'day' as day, bool_or((x->>'work_day')::boolean) work_day,
                     count(*) filter (where x->>'first' is not null) present, count(*) filter (where (x->>'absent')::boolean) absent,
                     sum((x->>'work')::int) work, sum((x->>'idle')::int) idle, sum((x->>'suspicious')::int) suspicious,
                     sum((x->>'break')::int) brk, sum((x->>'away')::int) away
                from jsonb_array_elements(v_rows) x group by 1) d),
    -- one employee: every day
    'detail', case when p_employee is not null then (
      select coalesce(jsonb_agg(jsonb_build_object('day', x->>'day', 'work_day', (x->>'work_day')::boolean, 'shift_start', x->>'shift_start',
                                                   'first', x->'first', 'last', x->'last', 'work', (x->>'work')::int, 'idle', (x->>'idle')::int,
                                                   'locked', (x->>'locked')::int, 'suspicious', (x->>'suspicious')::int,
                                                   'break', (x->>'break')::int, 'away', (x->>'away')::int,
                                                   'activity', case when (x->>'work')::int > 0
                                                                    then round(100.0 * (x->>'act_seconds')::int / (60 * (x->>'work')::int))::int end,
                                                   'late', (x->>'late')::int, 'absent', (x->>'absent')::boolean,
                                                   'alerts', case when v_alerts then (select count(*) from monitor.alerts al
                                                                                       where al.employee_id = p_employee and al.day = (x->>'day')::date) end)
                                order by x->>'day'), '[]')
        from jsonb_array_elements(v_rows) x) end);
end $function$
;


