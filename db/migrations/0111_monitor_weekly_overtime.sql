-- =====================================================================
-- Noon Smart Cost Catalog — 0111: «رقيب» overtime in the Saturday e-mail (2026-12-21)
--
--   app_private.monitor_ot_minutes(emp, from, to)  {ot, off}: active minutes outside the shift on work days,
--                                                  and on days off — the same rule as 0108's monitor_overtime
--   monitor_week_lines (0104's) adds «إضافي N س M د» when it is 30 minutes or more.
-- =====================================================================

create function app_private.monitor_ot_minutes(p_employee bigint, p_from date, p_to date)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('ot', count(*) filter (where w.work_day and not s.inside), 'off', count(*) filter (where not w.work_day))
    from (select app_private.monitor_policy_for(p_employee) pol) p
    cross join generate_series(p_from, p_to, interval '1 day') dd
    cross join lateral (select app_private.monitor_work_day(p_employee, dd::date, p.pol) work_day) w
    cross join lateral app_private.monitor_minutes(p_employee, app_private.monitor_day_start(dd::date), app_private.monitor_day_start(dd::date + 1)) m
    cross join lateral (
      select case when (p.pol->>'work_end')::time > (p.pol->>'work_start')::time
                  then (m.minute at time zone 'Africa/Cairo')::time >= (p.pol->>'work_start')::time
                       and (m.minute at time zone 'Africa/Cairo')::time < (p.pol->>'work_end')::time
                  else (m.minute at time zone 'Africa/Cairo')::time >= (p.pol->>'work_start')::time
                       or (m.minute at time zone 'Africa/Cairo')::time < (p.pol->>'work_end')::time end inside) s
   where m.state = 'active'
$$;
revoke all on function app_private.monitor_ot_minutes(bigint, date, date) from public, anon, authenticated;

create or replace function app_private.monitor_week_lines(p_uid uuid)
returns jsonb language sql stable security definer set search_path = public, app_private as $$
  with r as (
    select * from app_private.monitor_report_rows((now() at time zone 'Africa/Cairo')::date - 7, (now() at time zone 'Africa/Cairo')::date - 1,
                                                  app_private.monitor_scope(p_uid))
  ), s as (
    select employee_id, name, count(*) filter (where work_day) wd, count(*) filter (where first is not null) present,
           count(*) filter (where absent) absent, count(*) filter (where late > 15) late, sum(work) work, sum(suspicious) susp, sum(act_seconds) act
      from r group by 1, 2
  ), k as (
    select s.*, app_private.monitor_kind_split(s.employee_id,
                  app_private.monitor_day_start((now() at time zone 'Africa/Cairo')::date - 7),
                  app_private.monitor_day_start((now() at time zone 'Africa/Cairo')::date)) kinds,
           app_private.monitor_ot_minutes(s.employee_id, (now() at time zone 'Africa/Cairo')::date - 7,
                                          (now() at time zone 'Africa/Cairo')::date - 1) ot
      from s
  )
  select coalesce(jsonb_agg(format('%s: شغل %s س %s د، نشاط %s%s، حضر %s من %s%s%s%s%s', k.name,
                                   k.work / 60, lpad((k.work % 60)::text, 2, '0'),
                                   case when k.work > 0 then round(100.0 * k.act / (60 * k.work)) || '%' else '—' end,
                                   case when (k.kinds->>'productive')::int + (k.kinds->>'unproductive')::int + (k.kinds->>'neutral')::int > 0
                                        then '، منتج ' || round(100.0 * (k.kinds->>'productive')::int
                                                                / ((k.kinds->>'productive')::int + (k.kinds->>'unproductive')::int + (k.kinds->>'neutral')::int)) || '%'
                                        else '' end,
                                   k.present, k.wd,
                                   case when k.absent > 0 then '، غاب ' || k.absent else '' end,
                                   case when k.late > 0 then '، اتأخر ' || k.late || ' يوم' else '' end,
                                   case when k.susp > 0 then '، حركة مشبوهة ' || k.susp || ' د' else '' end,
                                   case when (k.ot->>'ot')::int + (k.ot->>'off')::int >= 30
                                        then '، إضافي ' || ((k.ot->>'ot')::int + (k.ot->>'off')::int) / 60 || ' س '
                                             || lpad((((k.ot->>'ot')::int + (k.ot->>'off')::int) % 60)::text, 2, '0') || ' د'
                                        else '' end)
                            order by k.work desc), '[]')
    from k
$$;
revoke all on function app_private.monitor_week_lines(uuid) from public, anon, authenticated;
