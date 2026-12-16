-- =====================================================================
-- Noon Smart Cost Catalog — 0078: «رقيب» reports (2026-12-17)
--
-- public.monitor_report(from, to, group, employee): any period up to 93 days, for the employees this person follows —
--   per employee: attendance (work days, present, absent, late), work / idle / locked / suspicious time, activity %,
--   average start and end, top programs, alerts; per group; per day (the team chart); one employee's days in detail.
-- The Saturday e-mail (notify_weekly) gets a «متابعة الأجهزة» section for everyone who follows employees
--   (their own scope only), as the notification kind «monitor_weekly» (Settings → «الإشعارات»).
-- Same minute rule and Cairo days as 0076; «late» = first activity more than 15 minutes after the shift start.
-- =====================================================================

-- one employee's days: one pass over the minutes of the whole period.
-- first / last: minutes the PC really reported (a «كنت فين؟» answer before the first one does not move the start).
-- break / away: the states 0080 adds (استراحة، شغل بعيد عن الجهاز); 0 before it.
create function app_private.monitor_emp_days(p_employee bigint, p_from date, p_to date)
returns table (day date, first timestamptz, last timestamptz, work int, idle int, locked int, suspicious int, act_seconds int,
               break int, away int)
language sql stable security definer set search_path = '' as $$
  select (m.minute at time zone 'Africa/Cairo')::date,
         min(m.minute) filter (where m.device_id is not null), max(m.minute) filter (where m.device_id is not null),
         (count(*) filter (where m.state = 'active'))::int, (count(*) filter (where m.state = 'idle'))::int,
         (count(*) filter (where m.state = 'locked'))::int, (count(*) filter (where m.state = 'suspicious'))::int,
         coalesce(sum(least(m.active_seconds, 60)) filter (where m.state = 'active'), 0)::int,
         (count(*) filter (where m.state = 'break'))::int, (count(*) filter (where m.state = 'away'))::int
    from app_private.monitor_minutes(p_employee, app_private.monitor_day_start(p_from), app_private.monitor_day_start(p_to + 1)) m
   group by 1
$$;
revoke all on function app_private.monitor_emp_days(bigint, date, date) from public, anon, authenticated;

-- every employee × every day of the period (days with nothing included), with the shift of that employee
create function app_private.monitor_report_rows(p_from date, p_to date, p_scope bigint[], p_group bigint default null, p_employee bigint default null)
returns table (employee_id bigint, name text, group_id bigint, group_name text, day date, work_day boolean, shift_start text,
               first timestamptz, last timestamptz, work int, idle int, locked int, suspicious int, act_seconds int,
               break int, away int, late int, absent boolean)
language sql stable security definer set search_path = '' as $$
  select e.id, e.full_name, e.group_id, g.name, dd::date, w.work_day, pol->>'work_start',
         x.first, x.last, coalesce(x.work, 0), coalesce(x.idle, 0), coalesce(x.locked, 0), coalesce(x.suspicious, 0),
         coalesce(x.act_seconds, 0), coalesce(x.break, 0), coalesce(x.away, 0),
         case when w.work_day and x.first is not null
              then greatest(0, (extract(epoch from (x.first at time zone 'Africa/Cairo')::time - (pol->>'work_start')::time) / 60)::int) end,
         w.work_day and x.first is null and dd::date <= (now() at time zone 'Africa/Cairo')::date
    from monitor.employees e
    left join monitor.groups g on g.id = e.group_id
    cross join lateral (select app_private.monitor_policy_for(e.id) pol) p
    cross join generate_series(p_from, least(p_to, (now() at time zone 'Africa/Cairo')::date), interval '1 day') dd
    cross join lateral (select (pol->'work_days') @> to_jsonb(extract(dow from dd)::int) work_day) w
    left join lateral (select * from app_private.monitor_emp_days(e.id, p_from, p_to)) x on x.day = dd::date
   where e.active and (p_scope is null or e.id = any (p_scope))
     and (p_group is null or e.group_id = p_group) and (p_employee is null or e.id = p_employee)
$$;
revoke all on function app_private.monitor_report_rows(date, date, bigint[], bigint, bigint) from public, anon, authenticated;

-- average clock time of a set of timestamps, as HH:MM Cairo
create function app_private.monitor_avg_hm(p_ts timestamptz[])
returns text language sql immutable set search_path = '' as $$
  select to_char(make_interval(secs => avg(extract(epoch from (t at time zone 'Africa/Cairo')::time))), 'HH24:MI')
    from unnest(p_ts) t where t is not null
$$;
revoke all on function app_private.monitor_avg_hm(timestamptz[]) from public, anon, authenticated;

create function public.monitor_report(p_from date, p_to date, p_group bigint default null, p_employee bigint default null)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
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
               'work_days', s.work_days, 'present', s.present, 'absent', s.absent, 'late_days', s.late_days, 'late_minutes', s.late_minutes,
               'work', s.work, 'idle', s.idle, 'locked', s.locked, 'suspicious', s.suspicious, 'break', s.brk, 'away', s.away,
               'activity', case when s.work > 0 then round(100.0 * s.act / (60 * s.work))::int end,
               'avg_day', case when s.present > 0 then round(s.work::numeric / s.present)::int end,
               'avg_start', s.avg_start, 'avg_end', s.avg_end,
               'apps', (select coalesce(jsonb_agg(jsonb_build_object('app', a.app, 'minutes', a.n) order by a.n desc), '[]')
                          from (select coalesce(m.app, '—') app, count(*) n
                                  from app_private.monitor_minutes(s.employee_id, app_private.monitor_day_start(p_from), app_private.monitor_day_start(p_to + 1)) m
                                 where m.state = 'active' group by 1 order by 2 desc limit 3) a),
               'alerts', case when v_alerts then
                           (select jsonb_build_object('high', count(*) filter (where al.severity = 'high'),
                                                      'medium', count(*) filter (where al.severity = 'medium'),
                                                      'low', count(*) filter (where al.severity = 'low'),
                                                      'dismissed', count(*) filter (where al.status = 'dismissed'))
                              from monitor.alerts al where al.employee_id = s.employee_id and al.day between p_from and p_to) end)
             order by s.name), '[]')
        from (select (x->>'employee_id')::bigint employee_id, x->>'name' name, (x->>'group_id')::bigint group_id, x->>'group_name' group_name,
                     count(*) filter (where (x->>'work_day')::boolean) work_days,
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
      select coalesce(jsonb_agg(jsonb_build_object('day', x->>'day', 'work_day', (x->>'work_day')::boolean, 'shift_start', x->>'shift_start',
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
end $$;
revoke all on function public.monitor_report(date, date, bigint, bigint) from public, anon;
grant execute on function public.monitor_report(date, date, bigint, bigint) to authenticated, service_role;

-- =====================================================================
-- the Saturday e-mail: a «متابعة الأجهزة» section for everyone who follows employees
-- =====================================================================
insert into public.notify_types (code, label, audience, timing, email, locked, params, sort) values
  ('monitor_weekly', 'تقرير متابعة الأجهزة الأسبوعي', 'manager', 'weekly', true, false, '{}', 52);

-- the lines for one person: their employees, last 7 days (to yesterday)
create function app_private.monitor_week_lines(p_uid uuid)
returns jsonb language sql stable security definer set search_path = public, app_private as $$
  with r as (
    select * from app_private.monitor_report_rows((now() at time zone 'Africa/Cairo')::date - 7, (now() at time zone 'Africa/Cairo')::date - 1,
                                                  app_private.monitor_scope(p_uid))
  ), s as (
    select employee_id, name, count(*) filter (where work_day) wd, count(*) filter (where first is not null) present,
           count(*) filter (where absent) absent, count(*) filter (where late > 15) late, sum(work) work, sum(suspicious) susp, sum(act_seconds) act
      from r group by 1, 2
  )
  select coalesce(jsonb_agg(format('%s: شغل %s س %s د، نشاط %s، حضر %s من %s%s%s%s', s.name,
                                   s.work / 60, lpad((s.work % 60)::text, 2, '0'),
                                   case when s.work > 0 then round(100.0 * s.act / (60 * s.work)) || '%' else '—' end,
                                   s.present, s.wd,
                                   case when s.absent > 0 then '، غاب ' || s.absent else '' end,
                                   case when s.late > 0 then '، اتأخر ' || s.late || ' يوم' else '' end,
                                   case when s.susp > 0 then '، حركة مشبوهة ' || s.susp || ' د' else '' end)
                            order by s.work desc), '[]')
    from s
$$;
revoke all on function app_private.monitor_week_lines(uuid) from public, anon, authenticated;

-- 0051's weekly report, now one e-mail per person: the team section for managers, the monitoring section for followers
create or replace function public.notify_weekly()
returns jsonb language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_lines jsonb; v_team jsonb; v_out jsonb := '[]'; v_p record; v_secs jsonb; v_mon boolean;
begin
  perform app_private.require_system();
  if exists (select 1 from public.notify_types where code = 'weekly_team' and active and email) then
    select coalesce(jsonb_agg(format('%s: سلّم %s، اتأكد %s، صح من أول مرة %s، رجع %s', x.name, x.s, x.c,
                                     case when x.c > 0 then round(x.f * 100.0 / x.c) || '%' else '—' end, x.r) order by x.s desc), '[]')
      into v_lines
      from (select coalesce(nullif(btrim(p.full_name), ''), p.email) name,
                   (select count(*) from public.team_work_events e where e.actor = p.id and e.kind = 'submit' and e.created_at > now() - interval '7 days') s,
                   (select count(*) from public.team_work_items i where i.assignee = p.id and i.confirmed_at > now() - interval '7 days') c,
                   (select count(*) from public.team_work_items i where i.assignee = p.id and i.confirmed_at > now() - interval '7 days' and i.returns = 0) f,
                   (select count(*) from public.team_work_events e join public.team_work_items i on i.id = e.item_id
                     where i.assignee = p.id and e.kind in ('return', 'escalated') and e.created_at > now() - interval '7 days') r
              from public.profiles p where p.active and p.role <> 'viewer' and app_private.team_can(p.id, 'team_work')) x
     where x.s + x.c + x.r > 0;
    v_team := jsonb_build_array(jsonb_build_object('title', 'كل موظف آخر 7 أيام', 'link', 'team/reports', 'lines', v_lines));
    select coalesce(jsonb_agg(format('%s: اتكشف %s، اتأكد %s، مفتوح %s', s.name, x.c, x.f, x.o) order by s.sort), '[]') into v_lines
      from (select section_id,
                   count(*) filter (where created_at > now() - interval '7 days') c,
                   count(*) filter (where confirmed_at > now() - interval '7 days') f,
                   count(*) filter (where status not in ('confirmed', 'closed')) o
              from public.team_work_items group by 1) x join public.team_sections s on s.id = x.section_id where x.c + x.f + x.o > 0;
    v_team := v_team || jsonb_build_object('title', 'كل قسم', 'link', 'team/reports', 'lines', v_lines);
  end if;
  v_mon := exists (select 1 from public.notify_types where code = 'monitor_weekly' and active and email);

  for v_p in select pr.* from public.profiles pr where pr.active and coalesce(pr.email, '') like '%@%' order by pr.id loop
    v_secs := '[]';
    if v_team is not null and v_p.id in (select * from app_private.notify_managers())
       and not exists (select 1 from public.notify_mutes m where m.user_id = v_p.id and m.code = 'weekly_team') then
      v_secs := v_secs || v_team;
    end if;
    if v_mon and (app_private.team_can(v_p.id, 'monitor_view_all') or app_private.team_can(v_p.id, 'monitor_view_group')
                  or app_private.team_can(v_p.id, 'monitor_manage'))
       and not exists (select 1 from public.notify_mutes m where m.user_id = v_p.id and m.code = 'monitor_weekly') then
      v_lines := app_private.monitor_week_lines(v_p.id);
      if jsonb_array_length(v_lines) > 0 then
        v_secs := v_secs || jsonb_build_object('title', 'متابعة الأجهزة — آخر 7 أيام', 'link', 'monitor/reports', 'lines', v_lines);
      end if;
    end if;
    if jsonb_array_length(v_secs) > 0 then
      v_out := v_out || jsonb_build_object('user', v_p.id, 'email', v_p.email, 'name', coalesce(nullif(btrim(v_p.full_name), ''), v_p.email),
                                           'ids', '[]'::jsonb, 'sections', v_secs);
    end if;
  end loop;
  return v_out;
end $$;
revoke all on function public.notify_weekly() from public, anon, authenticated;

-- the weekly kinds can only be weekly
create or replace function public.notify_type_save(p_code text, p_timing text, p_email boolean, p_active boolean, p_params jsonb default null)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.team_actor(true); t public.notify_types; k text;
begin
  if v_me not in (select * from app_private.notify_managers()) then raise exception 'مش معاك صلاحية' using errcode = '42501'; end if;
  select * into t from public.notify_types where code = p_code;
  if not found then raise exception 'نوع إشعار مش معروف' using errcode = 'P0002'; end if;
  if p_timing is not null and p_timing <> all (case when t.code in ('weekly_team', 'monitor_weekly') then array['weekly']
                                                     when t.code in ('queue_stale', 'review_stale') then array['twice', 'page']
                                                     else array['instant', 'digest', 'page'] end) then
    raise exception 'التوقيت ده مش متاح للإشعار ده' using errcode = '22023';
  end if;
  if t.locked and p_active is false then raise exception 'الإشعار ده مايتقفلش' using errcode = '22023'; end if;
  if p_params is not null then
    for k in select jsonb_object_keys(p_params) loop
      if not (t.params ? k) or coalesce(p_params->>k, '') !~ '^[0-9]+$' or (p_params->>k)::numeric not between 1 and 1000000 then
        raise exception 'القيمة «%» لازم تكون رقم صحيح', k using errcode = '22023';
      end if;
    end loop;
  end if;
  update public.notify_types
     set timing = coalesce(p_timing, timing),
         email = coalesce(p_email, email), active = coalesce(p_active, active),
         params = case when p_params is null then params else params || (select jsonb_object_agg(k2, (p_params->>k2)::numeric) from jsonb_object_keys(p_params) k2) end
   where code = p_code;
end $$;
revoke all on function public.notify_type_save(text, text, boolean, boolean, jsonb) from public, anon;
grant execute on function public.notify_type_save(text, text, boolean, boolean, jsonb) to authenticated;
