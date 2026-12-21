-- =====================================================================
-- Noon Smart Cost Catalog — 0084: official holidays and leaves, for the team and «رقيب» (2026-12-19)
--
--   * public.company_holidays (day, name): an official holiday is not a work day anywhere — the team's deadlines,
--     reminders and reports skip it, monitoring does not count it as absence, late or «offline in work hours».
--   * public.team_leaves (person, from–to, kind): a person on leave is «في إجازة» for the team (auto-assign skips them;
--     the flag comes back off by itself when the leave ends, unless a manager set it by hand) and monitoring shows the
--     day as «إجازة سنوية / مرضي …» instead of «غياب».
--   * Managers (team_manage or monitor_manage) add and remove them; everyone on the team reads the holidays (they draw
--     the deadlines); a person sees their own leaves, managers see all.
-- =====================================================================

create table public.company_holidays (
  day        date primary key,
  name       text not null check (length(btrim(name)) between 2 and 60),
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now()
);
alter table public.company_holidays enable row level security;

create table public.team_leaves (
  id         bigint generated always as identity primary key,
  user_id    uuid not null references public.profiles (id) on delete cascade,
  from_day   date not null,
  to_day     date not null,
  kind       text not null check (kind in ('annual', 'sick', 'casual', 'unpaid', 'mission', 'other')),
  note       text check (length(note) <= 300),
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  check (to_day >= from_day and to_day - from_day <= 366)
);
create index on public.team_leaves (user_id, from_day);
alter table public.team_leaves enable row level security;

-- the team's «في إجازة» was set by a leave (cleared by itself when it ends) — not by a manager's hand
alter table public.profiles add column team_away_leave boolean not null default false;

create function app_private.leave_label(p_kind text)
returns text language sql immutable set search_path = '' as $$
  select case p_kind when 'annual' then 'إجازة سنوية' when 'sick' then 'إجازة مرضي' when 'casual' then 'إجازة عارضة'
                     when 'unpaid' then 'إجازة من غير مرتب' when 'mission' then 'مأمورية' else 'إجازة' end
$$;
revoke all on function app_private.leave_label(text) from public, anon, authenticated;

create function app_private.can_manage_days(p uuid)
returns boolean language sql stable security definer set search_path = public, app_private as $$
  select coalesce(auth.role(), '') = 'service_role' and p is null
      or app_private.team_can(p, 'team_manage') or app_private.team_can(p, 'monitor_manage')
$$;
revoke all on function app_private.can_manage_days(uuid) from public, anon, authenticated;

-- ---------- the calendar skips holidays ----------
create or replace function app_private.work_day(p_day date)
returns boolean language sql stable security definer set search_path = '' as $$
  select (app_private.work_hours()->'days') @> to_jsonb(extract(dow from p_day)::int)
     and not exists (select 1 from public.company_holidays h where h.day = p_day)
$$;

create or replace function app_private.add_work_hours(p_from timestamptz, p_hours numeric)
returns timestamptz language plpgsql stable security definer set search_path = '' as $$
declare v_left numeric := p_hours * 3600; v_at timestamp := p_from at time zone 'Africa/Cairo'; v_start timestamp; v_end timestamp; v_take numeric;
        w jsonb := app_private.work_hours(); v_s time := (w->>'start')::time; v_e time := (w->>'end')::time;
begin
  for i in 1..400 loop
    if not app_private.work_day(v_at::date) then v_at := v_at::date + 1 + v_s; continue; end if;
    v_start := greatest(v_at, v_at::date + v_s);
    v_end := v_at::date + v_e;
    if v_start >= v_end then v_at := v_at::date + 1 + v_s; continue; end if;
    v_take := extract(epoch from v_end - v_start);
    if v_take >= v_left then return (v_start + make_interval(secs => v_left)) at time zone 'Africa/Cairo'; end if;
    v_left := v_left - v_take;
    v_at := v_at::date + 1 + v_s;
  end loop;
  return (v_at) at time zone 'Africa/Cairo';
end $$;

create or replace function app_private.work_ms(p_from timestamptz, p_to timestamptz)
returns bigint language sql stable security definer set search_path = '' as $$
  select coalesce(sum(greatest(0, extract(epoch from
           least(p_to, (x.d + (w->>'end')::time) at time zone 'Africa/Cairo')
           - greatest(p_from, (x.d + (w->>'start')::time) at time zone 'Africa/Cairo')))) * 1000, 0)::bigint
    from (select app_private.work_hours() w) c
   cross join generate_series((p_from at time zone 'Africa/Cairo')::date, (p_to at time zone 'Africa/Cairo')::date, interval '1 day') g(d0)
   cross join lateral (select g.d0::date as d) x
   where p_from is not null and p_to > p_from and app_private.work_day(x.d)
$$;

-- for the site: the calendar with the holidays around now (the deadlines are drawn with them)
create or replace function public.work_hours()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' and not app_private.is_active_member() then
    raise exception 'غير مصرح' using errcode = '42501';
  end if;
  return app_private.work_hours() || jsonb_build_object('holidays', coalesce((
    select jsonb_agg(jsonb_build_object('day', h.day, 'name', h.name) order by h.day) from public.company_holidays h
     where h.day between (now() at time zone 'Africa/Cairo')::date - 400 and (now() at time zone 'Africa/Cairo')::date + 400), '[]'));
end $$;

create function public.holiday_set(p_day date, p_name text)
returns void language plpgsql security definer set search_path = public, app_private as $$
declare v_me uuid := auth.uid();
begin
  if not app_private.can_manage_days(v_me) then raise exception 'ليس لديك صلاحية لهذه العملية' using errcode = '42501'; end if;
  if p_day is null then raise exception 'اختار اليوم' using errcode = '22023'; end if;
  if nullif(btrim(coalesce(p_name, '')), '') is null then
    delete from public.company_holidays where day = p_day;
  else
    insert into public.company_holidays (day, name, created_by) values (p_day, btrim(p_name), v_me)
    on conflict (day) do update set name = excluded.name;
  end if;
end $$;
revoke all on function public.holiday_set(date, text) from public, anon;
grant execute on function public.holiday_set(date, text) to authenticated, service_role;

-- ---------- leaves ----------
create function app_private.leave_on(p_user uuid, p_day date)
returns text language sql stable security definer set search_path = '' as $$
  select l.kind from public.team_leaves l where l.user_id = p_user and p_day between l.from_day and l.to_day order by l.id limit 1
$$;
revoke all on function app_private.leave_on(uuid, date) from public, anon, authenticated;

-- «في إجازة» for the team follows today's leaves (a hand-set flag is left alone)
create function app_private.team_leave_sync()
returns void language plpgsql security definer set search_path = '' as $$
declare v_today date := (now() at time zone 'Africa/Cairo')::date;
begin
  update public.profiles p set team_away = true, team_away_leave = true
   where not p.team_away and exists (select 1 from public.team_leaves l where l.user_id = p.id and v_today between l.from_day and l.to_day);
  update public.profiles p set team_away = false, team_away_leave = false
   where p.team_away_leave and not exists (select 1 from public.team_leaves l where l.user_id = p.id and v_today between l.from_day and l.to_day);
end $$;
revoke all on function app_private.team_leave_sync() from public, anon, authenticated;

create or replace function app_private.team_daily(p_force boolean default false)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare v_today date := (now() at time zone 'Africa/Cairo')::date; v_created int; v_assigned int;
begin
  perform app_private.team_leave_sync();   -- every tick: a leave that starts or ends today shows at once
  if not p_force and coalesce((select value #>> '{}' from public.app_settings where key = 'team_daily_last'), '') = v_today::text then
    return null;
  end if;
  insert into public.app_settings (key, value) values ('team_daily_last', to_jsonb(v_today::text))
  on conflict (key) do update set value = excluded.value, updated_at = now();
  v_created := app_private.team_auto_create();
  select count(*) into v_assigned from app_private.team_apply_rules(null, 'daily');
  return jsonb_build_object('created', v_created, 'assigned', v_assigned);
end $$;

-- a hand-set «في إجازة» is the manager's: it stops following the leaves
create function app_private.team_away_by_hand()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.team_away is distinct from old.team_away and new.team_away_leave = old.team_away_leave then
    new.team_away_leave := false;
  end if;
  return new;
end $$;
create trigger profiles_team_away_by_hand before update of team_away on public.profiles
  for each row execute function app_private.team_away_by_hand();

-- p_from–p_to; managers see everyone, others themselves
create function public.team_leaves(p_from date default null, p_to date default null)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := auth.uid(); v_all boolean;
        v_a date := coalesce(p_from, (now() at time zone 'Africa/Cairo')::date - 31);
        v_b date := coalesce(p_to, (now() at time zone 'Africa/Cairo')::date + 366);
begin
  if coalesce(auth.role(), '') <> 'service_role' and not app_private.is_active_member() then
    raise exception 'غير مصرح' using errcode = '42501';
  end if;
  v_all := app_private.can_manage_days(v_me);
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', l.id, 'user_id', l.user_id, 'name', coalesce(nullif(btrim(p.full_name), ''), p.email),
                                        'from', l.from_day, 'to', l.to_day, 'kind', l.kind, 'label', app_private.leave_label(l.kind),
                                        'note', l.note, 'days', (select count(*) from generate_series(l.from_day, l.to_day, interval '1 day') d
                                                                   where app_private.work_day(d::date)))
           order by l.from_day, p.full_name)
      from public.team_leaves l join public.profiles p on p.id = l.user_id
     where l.to_day >= v_a and l.from_day <= v_b and (v_all or l.user_id = v_me)), '[]');
end $$;
revoke all on function public.team_leaves(date, date) from public, anon;
grant execute on function public.team_leaves(date, date) to authenticated, service_role;

create function public.team_leave_save(p_id bigint, p_user uuid, p_from date, p_to date, p_kind text, p_note text default null)
returns bigint language plpgsql security definer set search_path = public, app_private as $$
declare v_me uuid := auth.uid(); v_id bigint := p_id;
begin
  if not app_private.can_manage_days(v_me) then raise exception 'ليس لديك صلاحية لهذه العملية' using errcode = '42501'; end if;
  if p_user is null or not exists (select 1 from public.profiles where id = p_user) then
    raise exception 'الشخص ده مش موجود' using errcode = 'P0002';
  end if;
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 366 then
    raise exception 'الفترة غلط: من لازم تكون قبل لـ، ولحد سنة' using errcode = '22023';
  end if;
  if exists (select 1 from public.team_leaves l where l.user_id = p_user and l.id is distinct from p_id
               and l.from_day <= p_to and l.to_day >= p_from) then
    raise exception 'فيه إجازة تانية للشخص ده في نفس الأيام' using errcode = '23505';
  end if;
  if v_id is null then
    insert into public.team_leaves (user_id, from_day, to_day, kind, note, created_by)
    values (p_user, p_from, p_to, p_kind, nullif(btrim(coalesce(p_note, '')), ''), v_me) returning id into v_id;
  else
    update public.team_leaves set user_id = p_user, from_day = p_from, to_day = p_to, kind = p_kind,
                                  note = nullif(btrim(coalesce(p_note, '')), '')
     where id = v_id;
    if not found then raise exception 'الإجازة دي مش موجودة' using errcode = 'P0002'; end if;
  end if;
  perform app_private.team_leave_sync();
  return v_id;
end $$;
revoke all on function public.team_leave_save(bigint, uuid, date, date, text, text) from public, anon;
grant execute on function public.team_leave_save(bigint, uuid, date, date, text, text) to authenticated, service_role;

create function public.team_leave_delete(p_id bigint)
returns void language plpgsql security definer set search_path = public, app_private as $$
begin
  if not app_private.can_manage_days(auth.uid()) then raise exception 'ليس لديك صلاحية لهذه العملية' using errcode = '42501'; end if;
  delete from public.team_leaves where id = p_id;
  if not found then raise exception 'الإجازة دي مش موجودة' using errcode = 'P0002'; end if;
  perform app_private.team_leave_sync();
end $$;
revoke all on function public.team_leave_delete(bigint) from public, anon;
grant execute on function public.team_leave_delete(bigint) to authenticated, service_role;

-- ---------- monitoring: a holiday or a leave is not a work day ----------
-- the reason a day is off for this person (holiday or leave), or null
create function app_private.monitor_off(p_employee bigint, p_day date)
returns text language sql stable security definer set search_path = '' as $$
  select coalesce((select 'إجازة رسمية: ' || h.name from public.company_holidays h where h.day = p_day),
                  (select app_private.leave_label(app_private.leave_on(e.profile_id, p_day))
                     from monitor.employees e where e.id = p_employee and app_private.leave_on(e.profile_id, p_day) is not null))
$$;
revoke all on function app_private.monitor_off(bigint, date) from public, anon, authenticated;

create function app_private.monitor_work_day(p_employee bigint, p_day date, p_pol jsonb)
returns boolean language sql stable security definer set search_path = '' as $$
  select (p_pol->'work_days') @> to_jsonb(extract(dow from p_day)::int) and app_private.monitor_off(p_employee, p_day) is null
$$;
revoke all on function app_private.monitor_work_day(bigint, date, jsonb) from public, anon, authenticated;

drop function app_private.monitor_report_rows(date, date, bigint[], bigint, bigint);
CREATE FUNCTION app_private.monitor_report_rows(p_from date, p_to date, p_scope bigint[], p_group bigint DEFAULT NULL::bigint, p_employee bigint DEFAULT NULL::bigint)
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
    cross join lateral (select app_private.monitor_off(e.id, dd::date) off) o
    cross join lateral (select (pol->'work_days') @> to_jsonb(extract(dow from dd)::int) and o.off is null work_day) w
    left join lateral (select * from app_private.monitor_emp_days(e.id, p_from, p_to)) x on x.day = dd::date
   where e.active and (p_scope is null or e.id = any (p_scope))
     and (p_group is null or app_private.monitor_in_section(e.profile_id, p_group)) and (p_employee is null or e.id = p_employee)
$function$
;
revoke all on function app_private.monitor_report_rows(date, date, bigint[], bigint, bigint) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION public.monitor_report(p_from date, p_to date, p_group bigint DEFAULT NULL::bigint, p_employee bigint DEFAULT NULL::bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'app_private'
AS $function$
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
               'work_days', s.work_days, 'off_days', s.off_days, 'present', s.present, 'absent', s.absent, 'late_days', s.late_days, 'late_minutes', s.late_minutes,
               'work', s.work, 'idle', s.idle, 'locked', s.locked, 'suspicious', s.suspicious, 'break', s.brk, 'away', s.away,
               'activity', case when s.work > 0 then round(100.0 * s.act / (60 * s.work))::int end,
               'avg_day', case when s.present > 0 then round(s.work::numeric / s.present)::int end,
               'avg_start', s.avg_start, 'avg_end', s.avg_end,
               'output', app_private.monitor_output(s.employee_id, p_from, p_to),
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
                     count(*) filter (where x->>'off' is not null and (x->>'day')::date <= (now() at time zone 'Africa/Cairo')::date) off_days,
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
      select coalesce(jsonb_agg(jsonb_build_object('day', x->>'day', 'work_day', (x->>'work_day')::boolean, 'off', x->>'off', 'shift_start', x->>'shift_start',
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
end $function$
;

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
             'absent', work_day and sm->>'first' is null and d <= v_today, 'off', app_private.monitor_off(id, d::date))
           order by d desc, full_name)
      from (
        select e.id, e.full_name, g.name grp, dd::date d, pol,
               app_private.monitor_work_day(e.id, dd::date, pol) work_day,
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

CREATE OR REPLACE FUNCTION public.monitor_day(p_employee bigint, p_day date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'app_private'
AS $function$
declare
  v_me uuid := app_private.monitor_viewer();
  v_day date := coalesce(p_day, (now() at time zone 'Africa/Cairo')::date);
  v_from timestamptz := app_private.monitor_day_start(v_day);
  v_to timestamptz := app_private.monitor_day_start(v_day + 1);
  v_shots boolean := v_me is null or app_private.team_can(v_me, 'monitor_screenshots');
  v_pol jsonb := app_private.monitor_policy_for(p_employee);
begin
  perform app_private.monitor_check_employee(v_me, p_employee);
  return jsonb_build_object(
    'employee', (select jsonb_build_object('id', e.id, 'name', e.full_name, 'group', g.name, 'code', e.code)
                   from monitor.employees e left join lateral (select min(ts.id) id, string_agg(ts.name, '، ' order by ts.sort, ts.id) name
                               from public.team_section_members tm join public.team_sections ts on ts.id = tm.section_id
                              where tm.user_id = e.profile_id) g on true where e.id = p_employee),
    'day', v_day,
    'shift', jsonb_build_object('start', v_pol->>'work_start', 'end', v_pol->>'work_end',
                                'work_day', app_private.monitor_work_day(p_employee, v_day, v_pol), 'off', app_private.monitor_off(p_employee, v_day)),
    'summary', app_private.monitor_summary(p_employee, v_from, v_to),
    'minutes', (select coalesce(jsonb_agg(jsonb_build_array(minute, state, app, title) order by minute), '[]')
                  from app_private.monitor_minutes(p_employee, v_from, v_to)),
    'apps', (select coalesce(jsonb_agg(jsonb_build_object('app', app, 'minutes', n) order by n desc), '[]')
               from (select coalesce(app, '—') app, count(*) n from app_private.monitor_minutes(p_employee, v_from, v_to)
                      where state = 'active' group by 1 order by 2 desc limit 15) a),
    -- breaks and «كنت فين؟» answers, rejected ones too (marked)
    'periods', (select coalesce(jsonb_agg(jsonb_build_object(
                         'id', p.id, 'kind', p.kind, 'reason', p.reason, 'label', app_private.monitor_reason_label(p.reason),
                         'source', p.source, 'from', p.started_at, 'to', p.ended_at, 'auto_ended', p.auto_ended,
                         'minutes', round(extract(epoch from coalesce(p.ended_at, least(now(), p.started_at + interval '4 hours')) - p.started_at) / 60)::int,
                         'rejected', p.rejected, 'reviewed_by', r.full_name) order by p.started_at), '[]')
                  from monitor.away_periods p left join public.profiles r on r.id = p.reviewed_by
                 where p.employee_id = p_employee and p.started_at < v_to and coalesce(p.ended_at, now()) > v_from),
    'events', (select coalesce(jsonb_agg(jsonb_build_object('at', ev.at, 'kind', ev.kind, 'data', ev.data) order by ev.at), '[]')
                 from monitor.events ev
                where ev.at >= v_from and ev.at < v_to
                  and ev.device_id in (select id from monitor.devices where employee_id = p_employee
                                       union select device_id from monitor.device_users where employee_id = p_employee)
                  and ev.kind not in ('hook_reset')),
    'screenshots', case when v_shots then
                     (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'at', s.taken_at, 'black', s.is_black,
                                                                   'w', s.width, 'h', s.height) order by s.taken_at), '[]')
                        from monitor.screenshots s
                       where s.employee_id = p_employee and s.taken_at >= v_from and s.taken_at < v_to and s.stored) end);
end $function$
;

CREATE OR REPLACE FUNCTION app_private.monitor_scan(p_force boolean DEFAULT false, p_now timestamp with time zone DEFAULT now())
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'app_private'
AS $function$
declare
  v_day date := (p_now at time zone 'Africa/Cairo')::date;
  v_from timestamptz := app_private.monitor_day_start((p_now at time zone 'Africa/Cairo')::date);
  v_before bigint := (select coalesce(max(id), 0) from monitor.alerts);
  r record; p jsonb; v_n int;
  rules jsonb := (select jsonb_object_agg(kind, jsonb_build_object('on', enabled, 'p', params)) from monitor.alert_rules);
begin
  if not p_force then
    perform 1 from monitor.scan_state where last_at < p_now - interval '60 seconds' for update skip locked;
    if not found then return 0; end if;
  end if;
  update monitor.scan_state set last_at = p_now where id;

  -- 1) input made by a program
  if (rules->'injected_input'->>'on')::boolean then
    v_n := coalesce((rules->'injected_input'->'p'->>'min_minutes')::int, 5);
    for r in select a.employee_id, a.device_id, count(*) n, min(a.minute) t0, max(a.minute) t1,
                    (array_agg(distinct a.app) filter (where a.app is not null))[1:3] apps
               from monitor.activity_minutes a
              where a.minute >= v_from and a.minute <= p_now
                and a.mouse_injected + a.keys_injected >= 10 and a.mouse + a.keys = 0 and not a.locked
              group by 1, 2 having count(*) >= v_n loop
      perform app_private.monitor_alert_raise('injected_input', r.employee_id, r.device_id, r.device_id || ':' || v_day, v_day, r.t0, r.t1 + interval '1 minute',
        format('%s دقيقة فيها حركة من برنامج مش من إيد (من %s لـ %s)', r.n, app_private.monitor_hm(r.t0), app_private.monitor_hm(r.t1)),
        jsonb_build_object('minutes', r.n, 'apps', r.apps));
    end loop;
  end if;

  -- 2) the mouse moves, no key is pressed, the window does not change: the longest such stretch today
  if (rules->'mouse_only'->>'on')::boolean then
    v_n := coalesce((rules->'mouse_only'->'p'->>'min_minutes')::int, 45);
    for r in select distinct on (device_id) device_id, employee_id, app, title, t0, t1, n
               from (select device_id, max(employee_id) employee_id, app, title, min(minute) t0, max(minute) t1, count(*) n
                       from (select a.*, a.minute - make_interval(mins => (row_number() over (partition by a.device_id, a.app, a.title order by a.minute))::int) grp
                               from monitor.activity_minutes a
                              where a.minute >= v_from and a.minute <= p_now and a.mouse > 0 and a.keys = 0 and not a.locked
                                and a.mouse_injected + a.keys_injected < 10) x
                      group by device_id, app, title, grp) s
              where n >= v_n
              order by device_id, n desc loop
      perform app_private.monitor_alert_raise('mouse_only', r.employee_id, r.device_id, r.device_id || ':' || v_day, v_day, r.t0, r.t1 + interval '1 minute',
        format('%s دقيقة ورا بعض الماوس بيتحرك ومفيش ولا زرار اتداس، على نفس الشاشة (%s) من %s لـ %s',
               r.n, coalesce(r.app, '—'), app_private.monitor_hm(r.t0), app_private.monitor_hm(r.t1)),
        jsonb_build_object('minutes', r.n, 'app', r.app, 'title', r.title));
    end loop;
  end if;

  -- 3) the same picture again and again (not black ones)
  if (rules->'frozen_screen'->>'on')::boolean then
    v_n := coalesce((rules->'frozen_screen'->'p'->>'min_repeats')::int, 3);
    for r in select distinct on (device_id) device_id, employee_id, n, t0, t1
               from (select device_id, max(employee_id) employee_id, count(*) n, min(taken_at) t0, max(taken_at) t1
                       from (select s.*, sum(case when s.phash is distinct from s.prev then 1 else 0 end)
                                           over (partition by s.device_id order by s.taken_at) grp
                               from (select s.*, lag(s.phash) over (partition by s.device_id order by s.taken_at) prev
                                       from monitor.screenshots s
                                      where s.taken_at >= v_from and s.taken_at <= p_now and s.stored and not s.is_black) s) x
                      where phash is not null
                      group by device_id, grp) g
              where n >= v_n
              order by device_id, n desc loop
      perform app_private.monitor_alert_raise('frozen_screen', r.employee_id, r.device_id, r.device_id || ':' || v_day, v_day, r.t0, r.t1,
        format('%s لقطات ورا بعض نفس الصورة بالظبط (من %s لـ %s)', r.n, app_private.monitor_hm(r.t0), app_private.monitor_hm(r.t1)),
        jsonb_build_object('repeats', r.n));
    end loop;
  end if;

  -- 4) the service was stopped / disabled, or a forged update was refused
  if (rules->'service_tamper'->>'on')::boolean then
    for r in select e.device_id, d.employee_id, count(*) n, min(e.at) t0, max(e.at) t1, array_agg(distinct e.kind) kinds
               from monitor.events e join monitor.devices d on d.id = e.device_id
              where e.at >= v_from and e.at <= p_now and e.kind in ('guard_started_service', 'service_reenabled', 'update_rejected')
              group by 1, 2 loop
      perform app_private.monitor_alert_raise('service_tamper', r.employee_id, r.device_id, r.device_id || ':' || v_day, v_day, r.t0, r.t1,
        format('%s مرة النهارده (آخرها %s): %s', r.n, app_private.monitor_hm(r.t1),
               array_to_string(array(select case k when 'guard_started_service' then 'الخدمة كانت واقفة والحارس شغّلها'
                                                   when 'service_reenabled' then 'الخدمة اتعطّلت واترجعت'
                                                   else 'تحديث مزوّر اترفض' end from unnest(r.kinds) k), '، ')),
        jsonb_build_object('count', r.n, 'kinds', r.kinds));
    end loop;
  end if;

  -- 5) the PC went quiet in work hours after it had worked today; one alert per quiet stretch, closed when it is back
  if (rules->'offline_in_hours'->>'on')::boolean then
    v_n := coalesce((rules->'offline_in_hours'->'p'->>'min_minutes')::int, 20);
    for r in select d.id device_id, d.employee_id, d.hostname, d.last_seen_at
               from monitor.devices d
               cross join lateral (select app_private.monitor_policy_for(d.employee_id) pol) x
              where d.status = 'active' and d.employee_id is not null
                and d.last_seen_at >= v_from and d.last_seen_at < p_now - make_interval(mins => v_n)
                and app_private.monitor_work_day(d.employee_id, v_day, x.pol)
                and (p_now at time zone 'Africa/Cairo')::time between (x.pol->>'work_start')::time and (x.pol->>'work_end')::time
                and (d.last_seen_at at time zone 'Africa/Cairo')::time < (x.pol->>'work_end')::time loop
      perform app_private.monitor_alert_raise('offline_in_hours', r.employee_id, r.device_id,
        r.device_id || ':' || to_char(r.last_seen_at at time zone 'UTC', 'YYYYMMDDHH24MI'), v_day, r.last_seen_at, null,
        format('%s مبعتش أي حاجة من %s (وقت الشغل)', r.hostname, app_private.monitor_hm(r.last_seen_at)),
        jsonb_build_object('last_seen', r.last_seen_at));
    end loop;
    -- back: close the stretch
    update monitor.alerts a set ended_at = d.last_seen_at, updated_at = now(),
           title = format('%s وقف يبعت من %s لـ %s', d.hostname, app_private.monitor_hm(a.started_at), app_private.monitor_hm(d.last_seen_at))
      from monitor.devices d
     where a.kind = 'offline_in_hours' and a.ended_at is null and d.id = a.device_id and d.last_seen_at > a.started_at + interval '1 minute';
  end if;

  -- 6) the PC clock is far off
  if (rules->'clock_changed'->>'on')::boolean then
    v_n := coalesce((rules->'clock_changed'->'p'->>'min_minutes')::int, 5);
    for r in select d.id device_id, d.employee_id, d.hostname, d.clock_skew_ms, d.last_seen_at
               from monitor.devices d
              where d.status = 'active' and d.last_seen_at between v_from and p_now + interval '1 minute' and abs(d.clock_skew_ms) >= v_n * 60000::bigint loop
      perform app_private.monitor_alert_raise('clock_changed', r.employee_id, r.device_id, r.device_id || ':' || v_day, v_day, r.last_seen_at, r.last_seen_at,
        format('ساعة %s %s بـ %s دقيقة عن الوقت الحقيقي', r.hostname, case when r.clock_skew_ms > 0 then 'متقدمة' else 'متأخرة' end,
               round(abs(r.clock_skew_ms) / 60000.0)),
        jsonb_build_object('skew_ms', r.clock_skew_ms));
    end loop;
  end if;

  -- 7) the collector kept dying
  if (rules->'collector_unstable'->>'on')::boolean then
    v_n := coalesce((rules->'collector_unstable'->'p'->>'min_count')::int, 5);
    for r in select e.device_id, d.employee_id, count(*) n, min(e.at) t0, max(e.at) t1
               from monitor.events e join monitor.devices d on d.id = e.device_id
              where e.at >= v_from and e.at <= p_now and e.kind in ('collector_exit', 'collector_hung')
              group by 1, 2 having count(*) >= v_n loop
      perform app_private.monitor_alert_raise('collector_unstable', r.employee_id, r.device_id, r.device_id || ':' || v_day, v_day, r.t0, r.t1,
        format('جامع البيانات وقف أو علّق %s مرة النهارده (آخرها %s) — ممكن حد بيقفله من Task Manager', r.n, app_private.monitor_hm(r.t1)),
        jsonb_build_object('count', r.n));
    end loop;
  end if;

  -- 8) late, or not here yet
  if (rules->'late_start'->>'on')::boolean then
    v_n := coalesce((rules->'late_start'->'p'->>'grace_minutes')::int, 15);
    for r in select e.id employee_id, x.pol, f.first,
                    v_day + (x.pol->>'work_start')::time as start_local
               from monitor.employees e
               cross join lateral (select app_private.monitor_policy_for(e.id) pol) x
               cross join lateral (select min(a.minute) first from monitor.activity_minutes a
                                    where a.employee_id = e.id and a.minute >= v_from and a.minute <= p_now
                                      and a.mouse + a.keys > 0 and not a.locked) f
              where e.active and exists (select 1 from monitor.devices d where d.employee_id = e.id and d.status = 'active')
                and app_private.monitor_work_day(e.id, v_day, x.pol) loop
      if (r.first is null and (p_now at time zone 'Africa/Cairo') > r.start_local + make_interval(mins => v_n)
          and (p_now at time zone 'Africa/Cairo')::time < (r.pol->>'work_end')::time)
         or (r.first is not null and (r.first at time zone 'Africa/Cairo') > r.start_local + make_interval(mins => v_n)) then
        perform app_private.monitor_alert_raise('late_start', r.employee_id, null, r.employee_id || ':' || v_day, v_day,
          r.start_local at time zone 'Africa/Cairo', r.first,
          case when r.first is null then format('لسه مبدأش لحد %s (المواعيد %s)', app_private.monitor_hm(p_now), r.pol->>'work_start')
               else format('بدأ %s والمواعيد %s (متأخر %s دقيقة)', app_private.monitor_hm(r.first), r.pol->>'work_start',
                           (extract(epoch from (r.first at time zone 'Africa/Cairo') - r.start_local) / 60)::int) end,
          jsonb_build_object('first', r.first));
      end if;
    end loop;
  end if;

  -- 9) one long idle stretch in work hours
  if (rules->'idle_long'->>'on')::boolean then
    v_n := coalesce((rules->'idle_long'->'p'->>'min_minutes')::int, 45);
    for r in select distinct on (employee_id) employee_id, device_id, t0, t1, n
               from (select e.id employee_id, max(m.device_id::text)::uuid device_id, min(m.minute) t0, max(m.minute) t1, count(*) n
                       from monitor.employees e
                       cross join lateral (select app_private.monitor_policy_for(e.id) pol) x
                       cross join lateral (select mm.*, mm.minute - make_interval(mins => (row_number() over (order by mm.minute))::int) grp
                                             from app_private.monitor_minutes(e.id, v_from, p_now) mm where mm.state = 'idle') m
                      where e.active
                        and (m.minute at time zone 'Africa/Cairo')::time between (x.pol->>'work_start')::time and (x.pol->>'work_end')::time
                      group by e.id, m.grp) s
              where n >= v_n
              order by employee_id, n desc loop
      perform app_private.monitor_alert_raise('idle_long', r.employee_id, r.device_id, r.employee_id || ':' || v_day, v_day, r.t0, r.t1 + interval '1 minute',
        format('%s دقيقة خمول ورا بعض (من %s لـ %s)', r.n, app_private.monitor_hm(r.t0), app_private.monitor_hm(r.t1)),
        jsonb_build_object('minutes', r.n));
    end loop;
  end if;

  return (select count(*) from monitor.alerts where id > v_before);
end $function$
;
