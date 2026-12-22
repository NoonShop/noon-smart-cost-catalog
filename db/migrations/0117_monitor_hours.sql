-- =====================================================================
-- Noon Smart Cost Catalog — 0117: «رقيب» when the team works, hour by hour (2026-12-22)
--
--   public.monitor_hours(from, to, group = null, employee = null)
--     one row per weekday (0 = Sunday … 6 = Saturday, Cairo time) and hour that has anything:
--       days    how many such weekdays are in the range (to average on)
--       active  minutes with a hand on the mouse or keyboard (not locked, not made by a program)
--       online  minutes the PC reported at all
--     for the people the viewer follows (or one section / one employee); up to 93 days.
-- =====================================================================

create function public.monitor_hours(p_from date, p_to date, p_group bigint default null, p_employee bigint default null)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_viewer(); v_scope bigint[] := app_private.monitor_scope(v_me);
begin
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 92 then
    raise exception 'اختار فترة لحد 93 يوم' using errcode = '22023';
  end if;
  if p_employee is not null then perform app_private.monitor_check_employee(v_me, p_employee); end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('dow', x.dow, 'hour', x.h, 'active', x.active, 'online', x.online,
                                        'days', (select count(*) from generate_series(p_from, p_to, interval '1 day') d where extract(dow from d)::int = x.dow))
                     order by x.dow, x.h)
      from (select extract(dow from a.minute at time zone 'Africa/Cairo')::int dow, extract(hour from a.minute at time zone 'Africa/Cairo')::int h,
                   count(*) filter (where a.mouse + a.keys > 0 and not a.locked and a.mouse_injected + a.keys_injected < 10)::int active,
                   count(*)::int online
              from monitor.activity_minutes a join monitor.employees e on e.id = a.employee_id
             where a.minute >= app_private.monitor_day_start(p_from) and a.minute < app_private.monitor_day_start(p_to + 1)
               and e.active and (v_scope is null or e.id = any (v_scope))
               and (p_group is null or app_private.monitor_in_section(e.profile_id, p_group))
               and (p_employee is null or e.id = p_employee)
             group by 1, 2) x), '[]');
end $$;
revoke all on function public.monitor_hours(date, date, bigint, bigint) from public, anon;
grant execute on function public.monitor_hours(date, date, bigint, bigint) to authenticated, service_role;
