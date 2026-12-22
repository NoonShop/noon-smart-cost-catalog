-- 0113: تقارير المراقبة وصفحة الحضور بتعد الغياب من أول نشاط، زي المؤشر (0101) وشؤون الموظفين (0105).
-- أيام الشغل قبل أول دقيقة نشاط للموظف من أي جهاز (أو كلها لحد النهارده لو جهازه لسه مابعتش حاجة)
-- بتبقى «قبل المراقبة» مش «غياب»، ومش داخلة في أيام الشغل.
-- monitor_report_rows (التقارير، إيميل السبت، اتجاه الأسابيع) وmonitor_attendance (صفحة الحضور) بس:
-- نفس تعريفهم من 0096 و0097 بالحرف، والفرق سطر الـ off وسطر الـ work_day.
-- التنبيهات اللحظية (بصم ومفيش شغل على الجهاز، وقت مش منتج، …) وقايمة إجازات البرنامج مش متغيرة:
-- أول يوم لموظف جديد هو بالظبط اليوم اللي تنبيه «بصم ومفيش شغل» مهم فيه.

-- أول يوم (بتوقيت القاهرة) فيه نشاط للموظف، أو null لو لسه مفيش
create or replace function app_private.monitor_since(p_employee bigint)
returns date language sql stable security definer set search_path = '' as $$
  select (min(a.minute) at time zone 'Africa/Cairo')::date from monitor.activity_minutes a where a.employee_id = p_employee
$$;
revoke all on function app_private.monitor_since(bigint) from public, anon, authenticated;

-- «قبل المراقبة» لو اليوم قبل أول نشاط (أو مفيش نشاط خالص واليوم مش بعد النهارده)، وإلا null
create or replace function app_private.monitor_before(p_employee bigint, p_day date)
returns text language sql stable security definer set search_path = '' as $$
  select 'قبل المراقبة' from (select app_private.monitor_since(p_employee) s) x
   where case when x.s is null then p_day <= (now() at time zone 'Africa/Cairo')::date else p_day < x.s end
$$;
revoke all on function app_private.monitor_before(bigint, date) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION app_private.monitor_report_rows(p_from date, p_to date, p_scope bigint[], p_group bigint DEFAULT NULL::bigint, p_employee bigint DEFAULT NULL::bigint)
 RETURNS TABLE(employee_id bigint, name text, group_id bigint, group_name text, day date, work_day boolean, shift_start text, first timestamp with time zone, last timestamp with time zone, work integer, idle integer, locked integer, suspicious integer, act_seconds integer, break integer, away integer, late integer, absent boolean, off text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select e.id, e.full_name, g.id, g.name, dd::date, w.work_day, pol->>'work_start',
         x.first, x.last, coalesce(x.work, 0), coalesce(x.idle, 0), coalesce(x.locked, 0), coalesce(x.suspicious, 0),
         coalesce(x.act_seconds, 0), coalesce(x.break, 0), coalesce(x.away, 0),
         case when w.work_day and x.first is not null
              then greatest(0, (extract(epoch from (x.first at time zone 'Africa/Cairo')::time - (pol->>'work_start')::time) / 60)::int) end,
         w.work_day and x.first is null and dd::date <= (now() at time zone 'Africa/Cairo')::date,
         o.off
    from monitor.employees e
    left join lateral (select min(ts.id) id, string_agg(ts.name, '، ' order by ts.sort, ts.id) name
                               from public.team_section_members tm join public.team_sections ts on ts.id = tm.section_id
                              where tm.user_id = e.profile_id) g on true
    cross join lateral (select app_private.monitor_policy_for(e.id) pol) p
    cross join generate_series(p_from, least(p_to, (now() at time zone 'Africa/Cairo')::date), interval '1 day') dd
    cross join lateral (select coalesce(app_private.monitor_off(e.id, dd::date), app_private.monitor_before(e.id, dd::date)) off) o
    cross join lateral (select (pol->'work_days') @> to_jsonb(extract(dow from dd)::int) and o.off is null work_day) w
    left join lateral (select * from app_private.monitor_emp_days(e.id, p_from, p_to)) x on x.day = dd::date
   where e.active and (p_scope is null or e.id = any (p_scope))
     and (p_group is null or app_private.monitor_in_section(e.profile_id, p_group)) and (p_employee is null or e.id = p_employee)
$function$
;
revoke all on function app_private.monitor_report_rows(date, date, bigint[], bigint, bigint) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.monitor_attendance(p_from date, p_to date, p_group bigint DEFAULT NULL::bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'app_private'
AS $function$
declare v_me uuid := app_private.monitor_viewer(); v_scope bigint[] := app_private.monitor_scope(v_me);
        v_today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if p_to < p_from or p_to - p_from > 62 then raise exception 'اختار فترة لحد 62 يوم' using errcode = '22023'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'employee_id', id, 'name', full_name, 'group', grp, 'day', d,
             'work_day', work_day, 'shift_start', pol->>'work_start', 'shift_end', pol->>'work_end',
             'first', sm->'first', 'last', sm->'last',
             'work', (sm->>'work')::int, 'idle', (sm->>'idle')::int, 'locked', (sm->>'locked')::int,
             'suspicious', (sm->>'suspicious')::int, 'activity', sm->'activity',
             -- minutes after the shift start of the first activity (work days only)
             'late', case when work_day and sm->>'first' is not null
                          then greatest(0, (extract(epoch from ((sm->>'first')::timestamptz at time zone 'Africa/Cairo')::time
                                                     - (pol->>'work_start')::time) / 60)::int) end,
             'absent', work_day and sm->>'first' is null and d <= v_today, 'off', coalesce(app_private.monitor_off(id, d::date), app_private.monitor_before(id, d::date)),
             'punch', app_private.monitor_punch(id, d::date))
           order by d desc, full_name)
      from (
        select e.id, e.full_name, g.name grp, dd::date d, pol,
               app_private.monitor_work_day(e.id, dd::date, pol) and app_private.monitor_before(e.id, dd::date) is null work_day,
               app_private.monitor_summary(e.id, app_private.monitor_day_start(dd::date), app_private.monitor_day_start(dd::date + 1)) sm
          from monitor.employees e
          left join lateral (select min(ts.id) id, string_agg(ts.name, '، ' order by ts.sort, ts.id) name
                               from public.team_section_members tm join public.team_sections ts on ts.id = tm.section_id
                              where tm.user_id = e.profile_id) g on true
          cross join generate_series(p_from, least(p_to, v_today), interval '1 day') dd
          cross join lateral (select app_private.monitor_policy_for(e.id) pol) p
         where e.active and (v_scope is null or e.id = any (v_scope)) and (p_group is null or app_private.monitor_in_section(e.profile_id, p_group))) t), '[]');
end $function$
;
