-- =====================================================================
-- Noon Smart Cost Catalog — 0109: «رقيب» one employee's last weeks (2026-12-21)
--
--   public.monitor_trend(employee, weeks = 8)   one row per week (Saturday to Friday, the Egyptian week),
--   oldest first, the current week last (so far):
--     week, work_days, present, absent, late_days, work, activity %, productive / unproductive / neutral minutes
--   Same rows as the reports (monitor_report_rows) and the same split as 0101/0102.
-- =====================================================================

create function public.monitor_trend(p_employee bigint, p_weeks int default 8)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_viewer();
        v_today date := (now() at time zone 'Africa/Cairo')::date;
        v_this date := v_today - ((extract(dow from v_today)::int + 1) % 7);   -- this week's Saturday
        v_from date;
begin
  perform app_private.monitor_check_employee(v_me, p_employee);
  if p_weeks is null or p_weeks not between 1 and 26 then raise exception 'عدد الأسابيع من 1 لـ 26' using errcode = '22023'; end if;
  v_from := v_this - 7 * (p_weeks - 1);
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'week', w.wk, 'work_days', coalesce(s.work_days, 0), 'present', coalesce(s.present, 0), 'absent', coalesce(s.absent, 0),
             'late_days', coalesce(s.late_days, 0), 'work', coalesce(s.work, 0),
             'activity', case when s.work > 0 then round(100.0 * s.act / (60 * s.work))::int end,
             'kinds', app_private.monitor_kind_split(p_employee, app_private.monitor_day_start(w.wk), app_private.monitor_day_start(least(w.wk + 7, v_today + 1))))
           order by w.wk)
      from generate_series(v_from, v_this, interval '7 days') g
      cross join lateral (select g::date wk) w
      left join lateral (
        select count(*) filter (where r.work_day)::int work_days, count(*) filter (where r.first is not null)::int present,
               count(*) filter (where r.absent)::int absent, count(*) filter (where r.late > 15)::int late_days,
               sum(r.work)::int work, sum(r.act_seconds)::bigint act
          from app_private.monitor_report_rows(w.wk, least(w.wk + 6, v_today), null, null, p_employee) r) s on true), '[]');
end $$;
revoke all on function public.monitor_trend(bigint, int) from public, anon;
grant execute on function public.monitor_trend(bigint, int) to authenticated, service_role;
