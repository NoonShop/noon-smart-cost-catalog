-- =====================================================================
-- Noon Smart Cost Catalog — 0108: «رقيب» overtime — work on the PC outside the shift (2026-12-21)
--
--   public.monitor_overtime(from, to, group)   one row per person and day that has any:
--     before    active minutes before the shift start (work days)
--     after     active minutes after the shift end (work days)
--     off_day   active minutes on a day off (weekend, official holiday, leave)
--   Only active minutes (idle, suspicious, breaks are not overtime). Shift hours as everywhere else
--   (monitor_policy_for: company → employee settings → HR schedule); a night shift (end before start) wraps.
-- Read-only, the same scope as the attendance tab.
-- =====================================================================

create function public.monitor_overtime(p_from date, p_to date, p_group bigint default null)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_viewer(); v_scope bigint[] := app_private.monitor_scope(v_me);
begin
  if p_to < p_from or p_to - p_from > 62 then raise exception 'اختار فترة لحد 62 يوم' using errcode = '22023'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('employee_id', x.id, 'day', x.d, 'before', x.before, 'after', x.after, 'off_day', x.off_day)
                     order by x.d desc, x.id)
      from (
        select e.id, dd::date d,
               count(*) filter (where w.work_day and not s.inside and s.t < s.st)::int before,
               count(*) filter (where w.work_day and not s.inside and s.t >= s.st)::int after,
               count(*) filter (where not w.work_day)::int off_day
          from monitor.employees e
          cross join lateral (select app_private.monitor_policy_for(e.id) pol) p
          cross join generate_series(p_from, least(p_to, (now() at time zone 'Africa/Cairo')::date), interval '1 day') dd
          cross join lateral (select app_private.monitor_work_day(e.id, dd::date, p.pol) work_day) w
          cross join lateral app_private.monitor_minutes(e.id, app_private.monitor_day_start(dd::date), app_private.monitor_day_start(dd::date + 1)) m
          cross join lateral (
            select (m.minute at time zone 'Africa/Cairo')::time t, (p.pol->>'work_start')::time st, (p.pol->>'work_end')::time en) tt
          cross join lateral (
            select tt.t, tt.st,
                   case when tt.en > tt.st then tt.t >= tt.st and tt.t < tt.en
                        else tt.t >= tt.st or tt.t < tt.en end inside) s
         where e.active and m.state = 'active'
           and (v_scope is null or e.id = any (v_scope))
           and (p_group is null or app_private.monitor_in_section(e.profile_id, p_group))
         group by e.id, dd) x
     where x.before + x.after + x.off_day > 0), '[]');
end $$;
revoke all on function public.monitor_overtime(date, date, bigint) from public, anon;
grant execute on function public.monitor_overtime(date, date, bigint) to authenticated, service_role;
