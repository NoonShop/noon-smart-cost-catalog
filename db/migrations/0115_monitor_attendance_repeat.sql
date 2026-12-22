-- =====================================================================
-- Noon Smart Cost Catalog — 0115: «رقيب» alert: absent or late again and again this week (2026-12-22)
--
--   attendance_repeat (medium, on): in the current week (Saturday to today) an employee was
--     * absent on N work days before today (2 by default), or
--     * late (more than 15 minutes after the shift start) on M days (3 by default).
--   Same rows as the reports (monitor_report_rows): HR's holidays and leaves and the days before monitoring
--   do not count. One alert per employee per week; its title is brought up to date (no new notification).
--   Checked about once an hour (the first minutes of each hour), from monitor_scan_kinds (0106's, one call added).
-- =====================================================================

insert into monitor.alert_rules (kind, enabled, severity, params, sort) values
  ('attendance_repeat', true, 'medium', '{"absent_days": 2, "late_days": 3}', 14)
on conflict (kind) do nothing;

create or replace function app_private.monitor_alert_label(p_kind text)
returns text language sql immutable set search_path = '' as $$
  select case p_kind
    when 'injected_input'     then 'حركة ماوس أو كيبورد من برنامج'
    when 'mouse_only'         then 'ماوس بيتحرك من غير كيبورد لفترة طويلة'
    when 'frozen_screen'      then 'الشاشة نفس الصورة كذا مرة ورا بعض'
    when 'service_tamper'     then 'حد حاول يوقف برنامج المتابعة'
    when 'offline_in_hours'   then 'الجهاز وقف يبعت وقت الشغل'
    when 'clock_changed'      then 'ساعة الجهاز متغيّرة'
    when 'collector_unstable' then 'جامع البيانات بيقف كتير'
    when 'late_start'         then 'تأخير في بداية اليوم'
    when 'idle_long'          then 'خمول طويل وقت الشغل'
    when 'punch_no_pc'        then 'بصم ومفيش شغل على الجهاز'
    when 'pc_no_punch'        then 'شغّال على الجهاز ومابصمش'
    when 'unproductive_long'  then 'وقت كتير على حاجات غير منتجة'
    when 'update_stuck'       then 'الجهاز مش بيتحدّث'
    when 'attendance_repeat'  then 'غياب أو تأخير متكرر الأسبوع ده'
    else p_kind end
$$;

create function app_private.monitor_scan_attendance(rules jsonb, v_day date, p_now timestamptz)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare r record; v_abs int; v_late int; v_ws date := v_day - ((extract(dow from v_day)::int + 1) % 7);
begin
  if not coalesce((rules->'attendance_repeat'->>'on')::boolean, false) then return; end if;
  v_abs := coalesce((rules->'attendance_repeat'->'p'->>'absent_days')::int, 2);
  v_late := coalesce((rules->'attendance_repeat'->'p'->>'late_days')::int, 3);
  for r in select x.employee_id,
                  count(*) filter (where x.absent and x.day < v_day) abs_n,
                  string_agg(to_char(x.day, 'DD/MM'), '، ' order by x.day) filter (where x.absent and x.day < v_day) abs_days,
                  count(*) filter (where x.late > 15) late_n,
                  string_agg(format('%s (%s د)', to_char(x.day, 'DD/MM'), x.late), '، ' order by x.day) filter (where x.late > 15) late_days
             from app_private.monitor_report_rows(v_ws, v_day, null) x
            group by 1 loop
    continue when r.abs_n < v_abs and r.late_n < v_late;
    perform app_private.monitor_alert_raise('attendance_repeat', r.employee_id, null, r.employee_id || ':' || v_ws, v_day,
      app_private.monitor_day_start(v_ws), p_now,
      'الأسبوع ده: ' || concat_ws('، ',
        case when r.abs_n > 0 then format('غاب %s %s (%s)', r.abs_n, case when r.abs_n = 1 then 'يوم' else 'أيام' end, r.abs_days) end,
        case when r.late_n > 0 then format('اتأخر %s %s: %s', r.late_n, case when r.late_n = 1 then 'مرة' else 'مرات' end, r.late_days) end),
      jsonb_build_object('week', v_ws, 'absent', r.abs_n, 'late', r.late_n));
  end loop;
end $$;
revoke all on function app_private.monitor_scan_attendance(jsonb, date, timestamptz) from public, anon, authenticated;

create or replace function app_private.monitor_scan_kinds(rules jsonb, v_day date, v_from timestamptz, p_now timestamptz)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare r record; v_n int;
begin
  -- 13) a PC that does not take its update (0106)
  perform app_private.monitor_scan_updates(rules, v_day, v_from, p_now);
  -- 14) absent or late again and again this week (0115), about once an hour
  if extract(minute from p_now) < 3 then perform app_private.monitor_scan_attendance(rules, v_day, p_now); end if;

  if not coalesce((rules->'unproductive_long'->>'on')::boolean, false) then return; end if;
  v_n := coalesce((rules->'unproductive_long'->'p'->>'min_minutes')::int, 60);
  for r in select e.id employee_id, u.n, u.t0, u.top
             from monitor.employees e
             cross join lateral (select app_private.monitor_policy_for(e.id) pol) x
             cross join lateral (
               select sum(g.n)::int n, min(g.t0) t0,
                      (array_agg(g.what order by g.n desc))[1:3] top
                 from (select coalesce(m.app, '—') || coalesce(' — ' || left(m.title, 60), '') what, count(*) n, min(m.minute) t0
                         from app_private.monitor_minutes(e.id, v_from, p_now) m
                        where m.state = 'active' and app_private.monitor_app_kind(m.app, m.title) = 'unproductive'
                        group by 1) g) u
            where e.active and u.n >= v_n
              and app_private.monitor_work_day(e.id, v_day, x.pol) loop
    perform app_private.monitor_alert_raise('unproductive_long', r.employee_id, null, r.employee_id || ':' || v_day, v_day,
      r.t0, p_now, format('%s دقيقة النهارده على برامج ومواقع غير منتجة (أكترها: %s)', r.n, array_to_string(r.top, '، ')),
      jsonb_build_object('minutes', r.n, 'top', to_jsonb(r.top)));
  end loop;
end $$;
revoke all on function app_private.monitor_scan_kinds(jsonb, date, timestamptz, timestamptz) from public, anon, authenticated;
