-- =====================================================================
-- Noon Smart Cost Catalog — 0102: «رقيب» the productive share in the reports (2026-12-21)
--
-- After 0101 (which programs and sites count as work):
--   app_private.monitor_kind_split(emp, from, to)   active minutes split into productive / unproductive / neutral
--   public.monitor_report                           each employee carries 'kinds' (the same split, for the period)
-- monitor_report is 0096's, with that one key added.
-- =====================================================================

create function app_private.monitor_kind_split(p_employee bigint, p_from timestamptz, p_to timestamptz)
returns jsonb language sql stable security definer set search_path = '' as $$
  with g as (select m.app, m.title, count(*) n from app_private.monitor_minutes(p_employee, p_from, p_to) m
              where m.state = 'active' group by 1, 2),
  k as (select n, app_private.monitor_app_kind(app, title) kind from g)
  select jsonb_build_object('productive', coalesce(sum(n) filter (where kind = 'productive'), 0)::int,
                            'unproductive', coalesce(sum(n) filter (where kind = 'unproductive'), 0)::int,
                            'neutral', coalesce(sum(n) filter (where kind = 'neutral'), 0)::int)
    from k
$$;
revoke all on function app_private.monitor_kind_split(bigint, timestamptz, timestamptz) from public, anon, authenticated;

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
               'work_days', s.work_days, 'off_days', s.off_days, 'present', s.present, 'absent', s.absent, 'late_days', s.late_days, 'late_minutes', s.late_minutes,
               'work', s.work, 'idle', s.idle, 'locked', s.locked, 'suspicious', s.suspicious, 'break', s.brk, 'away', s.away,
               'activity', case when s.work > 0 then round(100.0 * s.act / (60 * s.work))::int end,
               'avg_day', case when s.present > 0 then round(s.work::numeric / s.present)::int end,
               'avg_start', s.avg_start, 'avg_end', s.avg_end,
               'output', app_private.monitor_output(s.employee_id, p_from, p_to),
               'apps', (select coalesce(jsonb_agg(jsonb_build_object('app', a.app, 'minutes', a.n) order by a.n desc), '[]')
                          from (select coalesce(m.app, '—') app, count(*) n
                                  from app_private.monitor_minutes(s.employee_id, app_private.monitor_day_start(p_from), app_private.monitor_day_start(p_to + 1)) m
                                 where m.state = 'active' group by 1 order by 2 desc limit 3) a),
               'kinds', app_private.monitor_kind_split(s.employee_id, app_private.monitor_day_start(p_from), app_private.monitor_day_start(p_to + 1)),
               'alerts', case when v_alerts then
                           (select jsonb_build_object('high', count(*) filter (where al.severity = 'high'),
                                                      'medium', count(*) filter (where al.severity = 'medium'),
                                                      'low', count(*) filter (where al.severity = 'low'),
                                                      'dismissed', count(*) filter (where al.status = 'dismissed'))
                              from monitor.alerts al where al.employee_id = s.employee_id and al.day between p_from and p_to) end)
             order by s.name), '[]')
        from (select (x->>'employee_id')::bigint employee_id, x->>'name' name, (x->>'group_id')::bigint group_id, x->>'group_name' group_name,
                     count(*) filter (where (x->>'work_day')::boolean) work_days,
                     count(*) filter (where x->>'off' is not null and (x->>'day')::date <= (now() at time zone 'Africa/Cairo')::date) off_days,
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
      select coalesce(jsonb_agg(jsonb_build_object('day', x->>'day', 'work_day', (x->>'work_day')::boolean, 'off', x->>'off', 'shift_start', x->>'shift_start',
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
