-- =====================================================================
-- Noon Smart Cost Catalog — 0114: «رقيب» shows شؤون الموظفين's holidays and leaves (2026-12-22)
--
--   0096 already counts them (no absence, no lateness, no «offline» alert on them); this shows them:
--   public.monitor_days_off(from, to, group)  for the viewer's people:
--     holidays  official holidays from «from» to 60 days after today
--     leaves    approved and pending whole-day leaves (annual, casual, sick, unpaid, mission) that touch the range
--   monitor_day_lines (0112's morning e-mail): «في إجازة النهارده» and an official holiday in the coming week.
-- =====================================================================

create function public.monitor_days_off(p_from date, p_to date, p_group bigint default null)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_viewer(); v_scope bigint[] := app_private.monitor_scope(v_me);
        v_today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 92 then
    raise exception 'اختار فترة لحد 93 يوم' using errcode = '22023';
  end if;
  return jsonb_build_object(
    'holidays', (select coalesce(jsonb_agg(jsonb_build_object('day', h.day, 'name', h.name) order by h.day), '[]')
                   from public.hr_holidays h where h.day between p_from and greatest(p_to, v_today + 60)),
    'leaves', (select coalesce(jsonb_agg(jsonb_build_object(
                        'employee_id', e.id, 'name', e.full_name, 'kind', r.type, 'label', app_private.leave_label(r.type),
                        'from', r.start_date, 'to', r.end_date, 'days', r.end_date - r.start_date + 1, 'status', r.status)
                      order by r.start_date, e.full_name), '[]')
                 from monitor.employees e
                 join public.hr_employees he on he.profile_id = e.profile_id
                 join public.hr_requests r on r.employee_id = he.id
                where e.active and (v_scope is null or e.id = any (v_scope))
                  and (p_group is null or app_private.monitor_in_section(e.profile_id, p_group))
                  and r.status in ('approved', 'pending') and r.type in ('annual', 'casual', 'sick', 'unpaid', 'mission')
                  and r.start_date <= p_to and r.end_date >= p_from));
end $$;
revoke all on function public.monitor_days_off(date, date, bigint) from public, anon;
grant execute on function public.monitor_days_off(date, date, bigint) to authenticated, service_role;

create or replace function app_private.monitor_day_lines(p_uid uuid, p_day date)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_scope bigint[] := app_private.monitor_scope(p_uid); v_lines jsonb := '[]'; s record; v_k jsonb; v_al record;
begin
  select count(*) filter (where r.work_day) wd, count(*) filter (where r.work_day and r.first is not null) present,
         string_agg(r.name, '، ' order by r.name) filter (where r.absent) absent,
         string_agg(format('%s (%s د)', r.name, r.late), '، ' order by r.late desc) filter (where r.late > 15) late,
         count(*) filter (where r.first is not null) worked, sum(r.work) filter (where r.first is not null) work,
         sum(r.act_seconds) filter (where r.first is not null) act,
         array_agg(r.employee_id) filter (where r.first is not null) ids
    into s from app_private.monitor_report_rows(p_day, p_day, v_scope) r;
  if coalesce(s.wd, 0) = 0 and coalesce(s.worked, 0) = 0 then return '[]'; end if;   -- a day off for everyone
  if s.wd > 0 then
    v_lines := v_lines || to_jsonb(format('حضر %s من %s%s', s.present, s.wd, coalesce('، غاب: ' || s.absent, '')));
  end if;
  if s.late is not null then v_lines := v_lines || to_jsonb('اتأخر: ' || s.late); end if;
  if s.worked > 0 then
    select jsonb_build_object('p', coalesce(sum((k->>'productive')::int), 0),
                              'all', coalesce(sum((k->>'productive')::int + (k->>'unproductive')::int + (k->>'neutral')::int), 0))
      into v_k from unnest(s.ids) e(id)
      cross join lateral (select app_private.monitor_kind_split(e.id, app_private.monitor_day_start(p_day), app_private.monitor_day_start(p_day + 1)) k) x;
    v_lines := v_lines || to_jsonb(format('متوسط الشغل على الجهاز %s س %s د، نشاط %s%%%s',
                 (s.work / s.worked) / 60, lpad(((s.work / s.worked) % 60)::text, 2, '0'),
                 case when s.work > 0 then round(100.0 * s.act / (60 * s.work)) else 0 end,
                 case when (v_k->>'all')::int > 0 then format('، منتج %s%%', round(100.0 * (v_k->>'p')::int / (v_k->>'all')::int)) else '' end));
  end if;
  if app_private.team_can(p_uid, 'monitor_alerts') then
    select count(*) filter (where a.day = p_day) n, count(*) filter (where a.day = p_day and a.severity = 'high') high,
           count(*) filter (where a.status = 'open') open
      into v_al from monitor.alerts a
     where (a.day = p_day or a.status = 'open') and (v_scope is null or a.employee_id = any (v_scope) or a.employee_id is null);
    if v_al.n + v_al.open > 0 then
      v_lines := v_lines || to_jsonb(format('تنبيهات امبارح: %s%s، لسه مفتوح: %s', v_al.n,
                   case when v_al.high > 0 then format(' (مهم %s)', v_al.high) else '' end, v_al.open));
    end if;
  end if;
  v_lines := v_lines || coalesce((select jsonb_agg(x) from (
               select 'أجهزة مابعتتش حاجة من امبارح: ' || string_agg(format('%s (%s)', d.hostname, e.full_name), '، ' order by e.full_name) x
                 from monitor.devices d join monitor.employees e on e.id = d.employee_id
                where d.status = 'active' and e.active and (v_scope is null or e.id = any (v_scope))
                  and d.last_seen_at < app_private.monitor_day_start(p_day)
                having count(*) > 0) y), '[]');
  -- 0114: who is off today, and an official holiday in the coming week
  v_lines := v_lines || coalesce((select jsonb_agg(x) from (
               select 'في إجازة النهارده: ' || string_agg(format('%s (%s)', e.full_name, o.off), '، ' order by e.full_name) x
                 from monitor.employees e cross join lateral (select app_private.monitor_off(e.id, p_day + 1) off) o
                where e.active and (v_scope is null or e.id = any (v_scope)) and o.off is not null and o.off not like 'إجازة رسمية%'
               having count(*) > 0) y), '[]');
  v_lines := v_lines || coalesce((select jsonb_agg(format('إجازة رسمية جاية: %s (%s)', h.name, to_char(h.day, 'DD/MM')) order by h.day)
                                    from public.hr_holidays h where h.day between p_day + 1 and p_day + 8), '[]');
  return v_lines;
end $$;
revoke all on function app_private.monitor_day_lines(uuid, date) from public, anon, authenticated;

