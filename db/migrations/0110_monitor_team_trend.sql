-- =====================================================================
-- Noon Smart Cost Catalog — 0110: «رقيب» the team's last weeks (2026-12-21)
--
--   public.monitor_team_trend(group = null, weeks = 8)   like 0109's monitor_trend, for everyone the viewer
--   follows (or one section): per week, the sum over people — work days, present, absent, late days, work
--   minutes, activity %, productive / unproductive / neutral minutes — and how many people.
-- =====================================================================

create function public.monitor_team_trend(p_group bigint default null, p_weeks int default 8)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_viewer(); v_scope bigint[] := app_private.monitor_scope(v_me);
        v_today date := (now() at time zone 'Africa/Cairo')::date;
        v_this date := v_today - ((extract(dow from v_today)::int + 1) % 7);
        v_from date;
begin
  if p_weeks is null or p_weeks not between 1 and 26 then raise exception 'عدد الأسابيع من 1 لـ 26' using errcode = '22023'; end if;
  v_from := v_this - 7 * (p_weeks - 1);
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'week', w.wk, 'people', coalesce(s.people, 0), 'work_days', coalesce(s.work_days, 0), 'present', coalesce(s.present, 0),
             'absent', coalesce(s.absent, 0), 'late_days', coalesce(s.late_days, 0), 'work', coalesce(s.work, 0),
             'activity', case when s.work > 0 then round(100.0 * s.act / (60 * s.work))::int end,
             'kinds', (select jsonb_build_object('productive', coalesce(sum((k->>'productive')::int), 0),
                                                 'unproductive', coalesce(sum((k->>'unproductive')::int), 0),
                                                 'neutral', coalesce(sum((k->>'neutral')::int), 0))
                         from monitor.employees e
                         cross join lateral (select app_private.monitor_kind_split(e.id, app_private.monitor_day_start(w.wk),
                                                      app_private.monitor_day_start(least(w.wk + 7, v_today + 1))) k) x
                        where e.active and (v_scope is null or e.id = any (v_scope))
                          and (p_group is null or app_private.monitor_in_section(e.profile_id, p_group))))
           order by w.wk)
      from generate_series(v_from, v_this, interval '7 days') g
      cross join lateral (select g::date wk) w
      left join lateral (
        select count(distinct r.employee_id)::int people,
               count(*) filter (where r.work_day)::int work_days, count(*) filter (where r.first is not null)::int present,
               count(*) filter (where r.absent)::int absent, count(*) filter (where r.late > 15)::int late_days,
               sum(r.work)::int work, sum(r.act_seconds)::bigint act
          from app_private.monitor_report_rows(w.wk, least(w.wk + 6, v_today), v_scope, p_group, null) r) s on true), '[]');
end $$;
revoke all on function public.monitor_team_trend(bigint, int) from public, anon;
grant execute on function public.monitor_team_trend(bigint, int) to authenticated, service_role;
