-- =====================================================================
-- Noon Smart Cost Catalog — 0104: «رقيب» the productive share in the Saturday e-mail (2026-12-21)
--
-- monitor_week_lines (0078) is the same, with «منتج N%» after the activity share (from 0101's categories,
-- via 0102's monitor_kind_split). Nothing else changes in notify_weekly.
-- =====================================================================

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
                  app_private.monitor_day_start((now() at time zone 'Africa/Cairo')::date)) kinds
      from s
  )
  select coalesce(jsonb_agg(format('%s: شغل %s س %s د، نشاط %s%s، حضر %s من %s%s%s%s', k.name,
                                   k.work / 60, lpad((k.work % 60)::text, 2, '0'),
                                   case when k.work > 0 then round(100.0 * k.act / (60 * k.work)) || '%' else '—' end,
                                   case when (k.kinds->>'productive')::int + (k.kinds->>'unproductive')::int + (k.kinds->>'neutral')::int > 0
                                        then '، منتج ' || round(100.0 * (k.kinds->>'productive')::int
                                                                / ((k.kinds->>'productive')::int + (k.kinds->>'unproductive')::int + (k.kinds->>'neutral')::int)) || '%'
                                        else '' end,
                                   k.present, k.wd,
                                   case when k.absent > 0 then '، غاب ' || k.absent else '' end,
                                   case when k.late > 0 then '، اتأخر ' || k.late || ' يوم' else '' end,
                                   case when k.susp > 0 then '، حركة مشبوهة ' || k.susp || ' د' else '' end)
                            order by k.work desc), '[]')
    from k
$$;
revoke all on function app_private.monitor_week_lines(uuid) from public, anon, authenticated;
