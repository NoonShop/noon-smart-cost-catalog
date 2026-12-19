-- =====================================================================
-- Noon Smart Cost Catalog — 0082: «رقيب» joins the team (2026-12-19)
--
-- Monitoring had its own employees, departments and work hours. Now:
--   * Employees = the team (public.profiles). Every team member has a monitor.employees row, made and named by a
--     trigger on profiles (the name always follows the team's); «active» now means «متابَع» (monitored). It turns on
--     by itself when a PC is given to the person, and the manager can turn it off. A row whose user was deleted keeps
--     its history (profile_id null, last name kept).
--   * Departments = the team's sections (public.team_sections / team_section_members). A section's supervisors with
--     «monitor_view_group» see its members (never themselves). monitor.groups / group_supervisors and the
--     «department» level of the settings are gone (they were empty).
--   * Work hours = one company setting (app_settings «work_hours»: days, start, end) for the team's deadlines and
--     reminders and for monitoring. Monitoring's company level shows and saves it; a person may still have their own.
-- Monitoring stays behind its own permissions: team members without them see nothing of it.
-- =====================================================================

-- ---------- one company work calendar ----------
insert into public.app_settings (key, value)
select 'work_hours', jsonb_build_object('days', settings->'work_days', 'start', settings->>'work_start', 'end', settings->>'work_end')
  from monitor.policies where scope = 'company' and settings ? 'work_days' and settings ? 'work_start' and settings ? 'work_end'
on conflict (key) do nothing;
insert into public.app_settings (key, value) values ('work_hours', '{"days": [0, 1, 2, 3, 4, 6], "start": "09:00", "end": "17:00"}')
on conflict (key) do nothing;
update monitor.policies set settings = settings - 'work_days' - 'work_start' - 'work_end' where scope = 'company';

-- {days: [0 = Sunday … 6 = Saturday], start: 'HH:MM', end: 'HH:MM'}
create function app_private.work_hours()
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce((select value from public.app_settings where key = 'work_hours'),
                  '{"days": [0, 1, 2, 3, 4, 6], "start": "09:00", "end": "17:00"}')
$$;
revoke all on function app_private.work_hours() from public, anon, authenticated;

create function app_private.work_day(p_day date)
returns boolean language sql stable security definer set search_path = '' as $$
  select (app_private.work_hours()->'days') @> to_jsonb(extract(dow from p_day)::int)
$$;
revoke all on function app_private.work_day(date) from public, anon, authenticated;

create or replace function app_private.in_work_hours(p timestamptz default now())
returns boolean language sql stable security definer set search_path = '' as $$
  select app_private.work_day((p at time zone 'Africa/Cairo')::date)
     and (p at time zone 'Africa/Cairo')::time between (w->>'start')::time and (w->>'end')::time
    from (select app_private.work_hours() w) x
$$;

create or replace function app_private.add_work_hours(p_from timestamptz, p_hours numeric)
returns timestamptz language plpgsql stable security definer set search_path = '' as $$
declare v_left numeric := p_hours * 3600; v_at timestamp := p_from at time zone 'Africa/Cairo'; v_start timestamp; v_end timestamp; v_take numeric;
        w jsonb := app_private.work_hours(); v_s time := (w->>'start')::time; v_e time := (w->>'end')::time;
begin
  for i in 1..400 loop
    if not ((w->'days') @> to_jsonb(extract(dow from v_at)::int)) then v_at := v_at::date + 1 + v_s; continue; end if;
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
   where p_from is not null and p_to > p_from and (w->'days') @> to_jsonb(extract(dow from x.d)::int)
$$;

-- saves the calendar (checked); returns it
create function app_private.work_hours_save(p_days jsonb, p_start text, p_end text, p_by uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v jsonb;
begin
  if jsonb_typeof(p_days) <> 'array' or jsonb_array_length(p_days) = 0
     or exists (select 1 from jsonb_array_elements(p_days) d where jsonb_typeof(d) <> 'number' or d::text !~ '^[0-6]$') then
    raise exception 'أيام الشغل لازم تكون من 0 (الأحد) لـ 6 (السبت)' using errcode = '22023';
  end if;
  if coalesce(p_start, '') !~ '^([01]\d|2[0-3]):[0-5]\d$' or coalesce(p_end, '') !~ '^([01]\d|2[0-3]):[0-5]\d$'
     or p_start::time >= p_end::time then
    raise exception 'مواعيد الشغل غلط: البداية لازم تكون قبل النهاية' using errcode = '22023';
  end if;
  v := jsonb_build_object('days', (select jsonb_agg(distinct d::int order by d::int) from jsonb_array_elements_text(p_days) d),
                          'start', p_start, 'end', p_end);
  insert into public.app_settings (key, value, updated_by) values ('work_hours', v, p_by)
  on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by;
  return v;
end $$;
revoke all on function app_private.work_hours_save(jsonb, text, text, uuid) from public, anon, authenticated;

-- for the site: anyone on the team (deadlines are drawn with it)
create function public.work_hours()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
begin
  if coalesce(auth.role(), '') <> 'service_role' and not app_private.is_active_member() then
    raise exception 'غير مصرح' using errcode = '42501';
  end if;
  return app_private.work_hours();
end $$;
revoke all on function public.work_hours() from public, anon;
grant execute on function public.work_hours() to authenticated, service_role;

-- the admin, a team manager or a monitoring manager
create function public.work_hours_set(p_days jsonb, p_start text, p_end text)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare v_me uuid := auth.uid(); v jsonb;
begin
  if coalesce(auth.role(), '') <> 'service_role'
     and not (app_private.team_can(v_me, 'team_manage') or app_private.team_can(v_me, 'monitor_manage')) then
    raise exception 'ليس لديك صلاحية لهذه العملية' using errcode = '42501';
  end if;
  v := app_private.work_hours_save(p_days, p_start, p_end, v_me);
  if v_me is not null and app_private.team_can(v_me, 'monitor_manage') then
    perform app_private.monitor_audit(v_me, 'work_hours_set', 'company', v);
  end if;
  return v;
end $$;
revoke all on function public.work_hours_set(jsonb, text, text) from public, anon;
grant execute on function public.work_hours_set(jsonb, text, text) to authenticated, service_role;

-- the team report counts work days by the same calendar
CREATE OR REPLACE FUNCTION public.team_items_report(p_from timestamp with time zone, p_to timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'app_private'
AS $function$
declare v_me uuid := app_private.team_actor(false); v_all boolean; v_days numeric;
begin
  if p_from is null or p_to is null or p_to <= p_from then raise exception 'الفترة غلط' using errcode = '22023'; end if;
  if p_to - p_from > interval '400 days' then raise exception 'أقصى فترة 400 يوم' using errcode = '22023'; end if;
  v_all := app_private.team_is_manager(v_me) or (select role = 'viewer' from public.profiles where id = v_me)
           or exists (select 1 from public.team_section_members where user_id = v_me and role = 'supervisor');
  select greatest(count(*), 1) into v_days
    from generate_series((p_from at time zone 'Africa/Cairo')::date, (p_to at time zone 'Africa/Cairo')::date - 1, interval '1 day') d
   where app_private.work_day(d::date);
  return (
    with ev as (
      select e.*, i.section_id, i.assignee, i.product_id
        from public.team_work_events e join public.team_work_items i on i.id = e.item_id
       where e.created_at >= p_from and e.created_at < p_to),
    subm as (select e.actor u, e.section_id s, e.item_id, (e.data->>'ms')::bigint ms from ev e where e.kind = 'submit'),
    back as (select i.assignee u, e.section_id s, e.item_id from ev e join public.team_work_items i on i.id = e.item_id
              where e.kind in ('return', 'escalated')),
    conf as (select i.* from public.team_work_items i where i.confirmed_at >= p_from and i.confirmed_at < p_to),
    recur as (select c.id from conf c where exists (
                select 1 from public.team_work_items x where x.section_id = c.section_id and x.product_id = c.product_id
                   and x.created_at > c.confirmed_at and x.created_at <= c.confirmed_at + interval '30 days')),
    impact as (select c.id, c.section_id, c.assignee,
                      (select coalesce(sum(s.shipped_units), 0) from public.noon_daily_sales s
                        where s.sku = c.sku and s.day > (c.confirmed_at at time zone 'Africa/Cairo')::date
                          and s.day <= (c.confirmed_at at time zone 'Africa/Cairo')::date + 14) > 0 as sold
                 from conf c join public.team_sections ts on ts.id = c.section_id and ts.check_kind = 'human'
                where c.confirmed_at <= now() - interval '14 days'),
    lift as (select c.section_id,
                    (select coalesce(sum(s.shipped_units), 0) from public.noon_daily_sales s
                      where s.sku = c.sku and s.day > (c.created_at at time zone 'Africa/Cairo')::date - 15
                        and s.day <= (c.created_at at time zone 'Africa/Cairo')::date) u_before,
                    (select coalesce(sum(s.shipped_units), 0) from public.noon_daily_sales s
                      where s.sku = c.sku and s.day > (c.confirmed_at at time zone 'Africa/Cairo')::date
                        and s.day <= (c.confirmed_at at time zone 'Africa/Cairo')::date + 14) u_after
               from conf c join public.team_sections ts on ts.id = c.section_id
              where ts.code in ('price', 'content', 'images', 'buybox', 'ads', 'conversion')
                and c.confirmed_at <= now() - interval '14 days'),
    openi as (select * from public.team_work_items where status not in ('confirmed', 'closed')),
    people as (
      select p.id u, coalesce(nullif(btrim(p.full_name), ''), p.email) name from public.profiles p
       where p.active and p.role <> 'viewer' and (v_all or p.id = v_me)),
    per_user as (
      select pe.u, pe.name,
             (select count(*) from subm x where x.u = pe.u) submitted,
             (select count(*) from conf c where c.assignee = pe.u) confirmed,
             (select count(*) from conf c where c.assignee = pe.u and c.returns = 0) first_ok,
             (select count(*) from back b where b.u = pe.u) returned,
             (select round(avg(x.ms)) from subm x where x.u = pe.u and x.ms is not null) avg_ms,
             (select count(*) from recur r join conf c on c.id = r.id where c.assignee = pe.u) recurred,
             (select round(avg(c.quality), 2) from conf c where c.assignee = pe.u and c.quality is not null) quality,
             (select count(*) from openi o where o.assignee = pe.u) open_now,
             (select count(*) from openi o join public.team_sections s on s.id = o.section_id
               where o.assignee = pe.u and o.status in ('todo', 'doing')
                 and coalesce(o.due_at, o.cycle_start + make_interval(hours => s.sla_hours * 3)) < now()) late
        from people pe),
    per_section as (
      select s.id, s.name, s.check_kind,
             (select count(*) from public.team_work_items i where i.section_id = s.id and i.created_at >= p_from and i.created_at < p_to) created,
             (select count(*) from subm x where x.s = s.id) submitted,
             (select count(*) from conf c where c.section_id = s.id) confirmed,
             (select count(*) from conf c where c.section_id = s.id and c.returns = 0) first_ok,
             (select count(*) from back b where b.s = s.id) returned,
             (select round(avg(x.ms)) from subm x where x.s = s.id and x.ms is not null) avg_ms,
             (select count(*) from recur r join conf c on c.id = r.id where c.section_id = s.id) recurred,
             (select count(*) from openi o where o.section_id = s.id) open_now,
             (select count(*) from openi o where o.section_id = s.id and o.status = 'queue') queue_now,
             (select min(o.created_at) from openi o where o.section_id = s.id) oldest_open,
             (select count(*) from impact m where m.section_id = s.id) impact_n,
             (select count(*) from impact m where m.section_id = s.id and m.sold) impact_sold,
             (select round(avg(c.quality), 2) from conf c where c.section_id = s.id and c.quality is not null) quality,
             (select count(*) from lift l where l.section_id = s.id) lift_n,
             (select sum(l.u_before) from lift l where l.section_id = s.id) units_before,
             (select sum(l.u_after) from lift l where l.section_id = s.id) units_after
        from public.team_sections s)
    select jsonb_build_object(
      'work_days', v_days,
      'people', coalesce((select jsonb_agg(to_jsonb(x) order by x.submitted desc, x.name) from per_user x), '[]'),
      'sections', coalesce((select jsonb_agg(to_jsonb(x) order by x.id) from per_section x where v_all), '[]'),
      'weekly', coalesce((select jsonb_agg(jsonb_build_object('week', w.wk, 'created', w.c, 'confirmed', w.f) order by w.wk)
                            from (select date_trunc('week', d)::date wk,
                                         (select count(*) from public.team_work_items i where date_trunc('week', i.created_at) = date_trunc('week', d)) c,
                                         (select count(*) from public.team_work_items i where date_trunc('week', i.confirmed_at) = date_trunc('week', d)) f
                                    from generate_series(date_trunc('week', p_from), p_to, interval '1 week') d) w
                           where v_all), '[]'),
      'rules', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'name', r.name,
                            'assigned', (select count(*) from ev e where e.kind = 'auto_assign' and (e.data->>'rule')::bigint = r.id),
                            'confirmed', (select count(*) from conf c where c.rule_id = r.id),
                            'returned', (select count(*) from back b join public.team_work_items i on i.id = b.item_id where i.rule_id = r.id))
                          order by r.sort, r.id) from public.team_assign_rules r where v_all), '[]'),
      'reasons', coalesce((select jsonb_agg(jsonb_build_object('reason', x.b, 'n', x.n) order by x.n desc)
                             from (select left(e.body, 80) b, count(*) n from ev e where e.kind in ('return', 'escalated') and e.body is not null
                                    and (v_all or e.assignee = v_me) group by 1 order by 2 desc limit 10) x), '[]'))
  );
end $function$

;

-- ---------- monitoring's settings: the company level carries the shared calendar ----------
create or replace function app_private.monitor_work_settings()
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('work_days', w->'days', 'work_start', w->>'start', 'work_end', w->>'end')
    from (select app_private.work_hours() w) x
$$;
revoke all on function app_private.monitor_work_settings() from public, anon, authenticated;

create or replace function app_private.monitor_policy_keys()
returns text[] language sql stable security definer set search_path = '' as $$
  select array_agg(k order by k) from (
    select k from monitor.policies p, jsonb_object_keys(p.settings) k where p.scope = 'company'
    union select unnest(array['work_days', 'work_start', 'work_end'])) x
$$;

-- ---------- departments = the team's sections ----------
delete from monitor.policies where scope = 'group';
alter table monitor.policies drop constraint policies_check, drop constraint policies_scope_check;
drop index monitor.policies_scope_coalesce_coalesce1_idx;
alter table monitor.policies drop column group_id;
alter table monitor.policies add constraint policies_scope_check check (scope in ('company', 'employee')),
  add constraint policies_check check ((scope = 'company' and employee_id is null) or (scope = 'employee' and employee_id is not null));
create unique index policies_scope_employee on monitor.policies (scope, coalesce(employee_id, 0));

create or replace function app_private.monitor_policy_for(p_employee bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce((select settings from monitor.policies where scope = 'company'), '{}')
      || app_private.monitor_work_settings()
      || coalesce((select settings from monitor.policies where scope = 'employee' and employee_id = p_employee), '{}')
$$;

drop function public.monitor_group_save(bigint, text, uuid[], boolean);
drop function public.monitor_employee_save(bigint, text, bigint, text, uuid, boolean, date, text);
alter table monitor.employees drop column group_id;
drop table monitor.group_supervisors;
drop table monitor.groups;

create function app_private.monitor_in_section(p_profile uuid, p_section bigint)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.team_section_members where user_id = p_profile and section_id = p_section)
$$;
revoke all on function app_private.monitor_in_section(uuid, bigint) from public, anon, authenticated;

-- whom a person follows: everyone (view all / manage), the members of the sections they supervise, or no one.
-- Never themselves through a section.
create or replace function app_private.monitor_scope(p_uid uuid)
returns bigint[] language sql stable security definer set search_path = public as $$
  select case
    when p_uid is null and coalesce(auth.role(), '') = 'service_role' then null
    when app_private.team_can(p_uid, 'monitor_view_all') or app_private.team_can(p_uid, 'monitor_manage') then null
    when app_private.team_can(p_uid, 'monitor_view_group') then
      coalesce((select array_agg(distinct e.id) from monitor.employees e
                  join public.team_section_members m on m.user_id = e.profile_id
                  join public.team_section_members s on s.section_id = m.section_id and s.user_id = p_uid and s.role = 'supervisor'
                 where e.profile_id <> p_uid), '{}')
    else '{}'::bigint[]
  end
$$;

-- ---------- employees = the team ----------
create function app_private.monitor_name_of(p_full_name text, p_email text)
returns text language sql immutable set search_path = '' as $$
  select case when length(n) >= 2 then n else 'موظف' end
    from (select left(btrim(coalesce(nullif(btrim(p_full_name), ''), split_part(coalesce(p_email, ''), '@', 1))), 100) n) x
$$;
revoke all on function app_private.monitor_name_of(text, text) from public, anon, authenticated;

create function app_private.monitor_profile_sync()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_name text := app_private.monitor_name_of(new.full_name, new.email);
begin
  if tg_op = 'INSERT' then
    insert into monitor.employees (full_name, profile_id, active) values (v_name, new.id, false) on conflict (profile_id) do nothing;
  else
    update monitor.employees set full_name = v_name where profile_id = new.id and full_name is distinct from v_name;
  end if;
  return null;
end $$;
revoke all on function app_private.monitor_profile_sync() from public, anon, authenticated;
create trigger monitor_employee_sync after insert or update of full_name, email on public.profiles
  for each row execute function app_private.monitor_profile_sync();

update monitor.employees e set full_name = app_private.monitor_name_of(p.full_name, p.email)
  from public.profiles p where p.id = e.profile_id;
insert into monitor.employees (full_name, profile_id, active)
select app_private.monitor_name_of(p.full_name, p.email), p.id, false from public.profiles p
 where not exists (select 1 from monitor.employees e where e.profile_id = p.id);

-- a PC (or a Windows account on it) given to someone makes them «متابَع»
create function monitor.employee_followed()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  update monitor.employees set active = true where id = new.employee_id and not active;
  return null;
end $$;
create trigger devices_employee_followed after insert or update of employee_id on monitor.devices
  for each row when (new.employee_id is not null) execute function monitor.employee_followed();
create trigger device_users_employee_followed after insert or update of employee_id on monitor.device_users
  for each row when (new.employee_id is not null) execute function monitor.employee_followed();

-- the team with their monitoring: name and sections come from the team, the rest is monitoring's own
create or replace function public.monitor_employees()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_viewer(); v_scope bigint[] := app_private.monitor_scope(v_me);
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', e.id, 'full_name', e.full_name, 'profile_id', e.profile_id,
                                        'group_id', g.id, 'group', g.name, 'role', p.role, 'user_active', coalesce(p.active, false),
                                        'active', e.active, 'consent_at', e.consent_at, 'notes', e.notes,
                                        'devices', (select count(*) from monitor.devices d where d.employee_id = e.id and d.status = 'active'))
           order by e.active desc, e.full_name)
      from monitor.employees e
      left join public.profiles p on p.id = e.profile_id
      left join lateral (select min(ts.id) id, string_agg(ts.name, '، ' order by ts.sort, ts.id) name
                           from public.team_section_members tm join public.team_sections ts on ts.id = tm.section_id
                          where tm.user_id = e.profile_id) g on true
     where (v_scope is null or e.id = any (v_scope)) and (e.active or coalesce(p.active, false))), '[]');
end $$;

-- the sections (for the filters), with their supervisors
create or replace function public.monitor_groups()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
begin
  perform app_private.monitor_viewer();
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'active', s.active,
                                        'supervisors', (select coalesce(jsonb_agg(m.user_id), '[]') from public.team_section_members m
                                                         where m.section_id = s.id and m.role = 'supervisor'),
                                        'members', (select count(*) from public.team_section_members m where m.section_id = s.id))
           order by s.sort, s.id)
      from public.team_sections s), '[]');
end $$;

-- monitoring's own part of a person: followed or not, the consent form, notes
create function public.monitor_employee_set(p_id bigint, p_active boolean, p_consent_at date default null, p_notes text default null)
returns void language plpgsql security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_require('monitor_manage');
begin
  update monitor.employees set active = coalesce(p_active, active), consent_at = p_consent_at,
                               notes = nullif(btrim(coalesce(p_notes, '')), '')
   where id = p_id;
  if not found then raise exception 'الموظف ده مش موجود' using errcode = 'P0002'; end if;
  perform app_private.monitor_audit(v_me, 'employee_set', p_id::text,
                                    jsonb_build_object('active', p_active, 'consent_at', p_consent_at));
end $$;
revoke all on function public.monitor_employee_set(bigint, boolean, date, text) from public, anon;
grant execute on function public.monitor_employee_set(bigint, boolean, date, text) to authenticated, service_role;

create or replace function public.monitor_policies(p_employee_id bigint default null)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
begin
  perform app_private.monitor_require('monitor_manage');
  return jsonb_build_object(
    'levels', (select coalesce(jsonb_agg(jsonb_build_object('scope', scope, 'employee_id', employee_id,
                                                            'settings', case when scope = 'company'
                                                                             then settings || app_private.monitor_work_settings()
                                                                             else settings end,
                                                            'updated_at', updated_at) order by id), '[]')
                 from monitor.policies),
    'effective', case when p_employee_id is not null then app_private.monitor_policy_for(p_employee_id) end);
end $$;

-- company (complete; the work calendar part is the shared one) or one person
create or replace function public.monitor_policy_set(p_scope text, p_target bigint, p_settings jsonb)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_require('monitor_manage'); v_bad text; v_s jsonb := coalesce(p_settings, '{}');
begin
  if jsonb_typeof(v_s) <> 'object' then raise exception 'الإعدادات لازم تكون object' using errcode = '22023'; end if;
  if p_scope not in ('company', 'employee') then raise exception 'مستوى مش معروف: %', p_scope using errcode = '22023'; end if;
  select string_agg(k, '، ') into v_bad from jsonb_object_keys(v_s) k where not k = any (app_private.monitor_policy_keys());
  if v_bad is not null then raise exception 'إعدادات مش معروفة: %', v_bad using errcode = '22023'; end if;
  if not app_private.monitor_policy_valid(v_s) then
    raise exception 'قيمة مش مسموحة في الإعدادات' using errcode = '22023';
  end if;
  if p_scope = 'company' then
    if (select count(*) from jsonb_object_keys(v_s)) <> cardinality(app_private.monitor_policy_keys()) then
      raise exception 'إعدادات الشركة لازم تكون كاملة' using errcode = '22023';
    end if;
    perform app_private.work_hours_save(v_s->'work_days', v_s->>'work_start', v_s->>'work_end', v_me);
    update monitor.policies set settings = v_s - 'work_days' - 'work_start' - 'work_end', updated_at = now(), updated_by = v_me
     where scope = 'company';
  elsif p_target is null or not exists (select 1 from monitor.employees where id = p_target) then
    raise exception 'الموظف ده مش موجود' using errcode = 'P0002';
  elsif v_s = '{}' then
    delete from monitor.policies where scope = 'employee' and employee_id = p_target;
  else
    if v_s ? 'work_start' and v_s ? 'work_end' and (v_s->>'work_start')::time >= (v_s->>'work_end')::time then
      raise exception 'مواعيد الشغل غلط: البداية لازم تكون قبل النهاية' using errcode = '22023';
    end if;
    insert into monitor.policies (scope, employee_id, settings, updated_by)
    values ('employee', p_target, v_s, v_me)
    on conflict (scope, coalesce(employee_id, 0))
    do update set settings = excluded.settings, updated_at = now(), updated_by = v_me;
  end if;
  perform app_private.monitor_audit(v_me, 'policy_set', p_scope || ':' || coalesce(p_target::text, ''), v_s);
  return v_s;
end $$;

-- ---------- the dashboard: «القسم» is the person's team sections ----------
CREATE OR REPLACE FUNCTION public.monitor_live()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'app_private'
AS $function$
declare v_me uuid := app_private.monitor_viewer(); v_scope bigint[] := app_private.monitor_scope(v_me);
        v_from timestamptz := app_private.monitor_day_start((now() at time zone 'Africa/Cairo')::date);
        v_shots boolean := v_me is null or app_private.team_can(v_me, 'monitor_screenshots');
begin
  return coalesce((
    select jsonb_agg(x order by x->>'sort', x->>'name')
      from (
        select jsonb_build_object(
                 'id', e.id, 'name', e.full_name, 'group', g.name, 'group_id', g.id,
                 'device', d.hostname, 'device_id', d.id, 'agent_version', d.agent_version,
                 'online', d.last_seen_at > now() - interval '3 minutes',
                 'last_seen', d.last_seen_at,
                 'state', case when d.id is null then 'no_device'
                               when br.b is not null then 'break'
                               when not coalesce(d.last_seen_at > now() - interval '3 minutes', false) then 'offline'
                               when lm.minute is null or lm.minute < now() - interval '4 minutes' then 'idle'
                               else lm.state end,
                 'on_break', br.b,
                 'app', case when lm.minute > now() - interval '4 minutes' then lm.app end,
                 'title', case when lm.minute > now() - interval '4 minutes' then lm.title end,
                 'today', app_private.monitor_summary(e.id, v_from, now() + interval '1 minute'),
                 'last_shot', case when v_shots then (select max(s.taken_at) from monitor.screenshots s
                                                       where s.employee_id = e.id and s.taken_at >= v_from) end,
                 'sort', case when coalesce(d.last_seen_at > now() - interval '3 minutes', false) then '0' else '1' end
               ) as x
          from monitor.employees e
          left join lateral (select min(ts.id) id, string_agg(ts.name, '، ' order by ts.sort, ts.id) name
                               from public.team_section_members tm join public.team_sections ts on ts.id = tm.section_id
                              where tm.user_id = e.profile_id) g on true
          left join lateral (select * from monitor.devices dd where dd.employee_id = e.id and dd.status = 'active'
                              order by dd.last_seen_at desc nulls last limit 1) d on true
          left join lateral (select * from app_private.monitor_minutes(e.id, now() - interval '10 minutes', now() + interval '1 minute')
                              where device_id is not null order by minute desc limit 1) lm on true
          cross join lateral (select app_private.monitor_open_break(e.id) b) br
         where e.active and (v_scope is null or e.id = any (v_scope))) t), '[]');
end $function$
;


CREATE OR REPLACE FUNCTION app_private.monitor_report_rows(p_from date, p_to date, p_scope bigint[], p_group bigint DEFAULT NULL::bigint, p_employee bigint DEFAULT NULL::bigint)
 RETURNS TABLE(employee_id bigint, name text, group_id bigint, group_name text, day date, work_day boolean, shift_start text, first timestamp with time zone, last timestamp with time zone, work integer, idle integer, locked integer, suspicious integer, act_seconds integer, break integer, away integer, late integer, absent boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select e.id, e.full_name, g.id, g.name, dd::date, w.work_day, pol->>'work_start',
         x.first, x.last, coalesce(x.work, 0), coalesce(x.idle, 0), coalesce(x.locked, 0), coalesce(x.suspicious, 0),
         coalesce(x.act_seconds, 0), coalesce(x.break, 0), coalesce(x.away, 0),
         case when w.work_day and x.first is not null
              then greatest(0, (extract(epoch from (x.first at time zone 'Africa/Cairo')::time - (pol->>'work_start')::time) / 60)::int) end,
         w.work_day and x.first is null and dd::date <= (now() at time zone 'Africa/Cairo')::date
    from monitor.employees e
    left join lateral (select min(ts.id) id, string_agg(ts.name, '، ' order by ts.sort, ts.id) name
                               from public.team_section_members tm join public.team_sections ts on ts.id = tm.section_id
                              where tm.user_id = e.profile_id) g on true
    cross join lateral (select app_private.monitor_policy_for(e.id) pol) p
    cross join generate_series(p_from, least(p_to, (now() at time zone 'Africa/Cairo')::date), interval '1 day') dd
    cross join lateral (select (pol->'work_days') @> to_jsonb(extract(dow from dd)::int) work_day) w
    left join lateral (select * from app_private.monitor_emp_days(e.id, p_from, p_to)) x on x.day = dd::date
   where e.active and (p_scope is null or e.id = any (p_scope))
     and (p_group is null or app_private.monitor_in_section(e.profile_id, p_group)) and (p_employee is null or e.id = p_employee)
$function$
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
             'absent', work_day and sm->>'first' is null and d <= v_today)
           order by d desc, full_name)
      from (
        select e.id, e.full_name, g.name grp, dd::date d, pol,
               (pol->'work_days') @> to_jsonb(extract(dow from dd)::int) work_day,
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


CREATE OR REPLACE FUNCTION public.monitor_devices()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'app_private'
AS $function$
declare v_me uuid := app_private.monitor_viewer(); v_scope bigint[] := app_private.monitor_scope(v_me);
        v_manage boolean := v_me is null or app_private.team_can(v_me, 'monitor_manage');
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', d.id, 'hostname', d.hostname, 'employee_id', d.employee_id, 'employee', e.full_name, 'group', g.name,
             'os', d.os, 'agent_version', d.agent_version, 'status', d.status, 'ring', d.ring,
             'enrolled_at', d.enrolled_at, 'last_seen_at', d.last_seen_at,
             'online', d.status = 'active' and d.last_seen_at > now() - interval '3 minutes',
             'clock_skew_ms', d.clock_skew_ms,
             'config_ok', d.config_sent = app_private.monitor_config(d.id)->>'version',
             'last_ip', case when v_manage then d.last_ip end,
             'health', d.health, 'health_at', d.health_at,
             -- the last 7 days, for the pilot: average and worst of the agent on this PC
             'health_7d', (select jsonb_build_object('mem_avg', round(sum(mem_mb_sum) / nullif(sum(samples), 0), 1),
                                                      'mem_max', max(mem_mb_max),
                                                      'cpu_avg', round(sum(cpu_sum) / nullif(sum(cpu_samples), 0), 2),
                                                      'cpu_max', max(cpu_max))
                             from monitor.device_health_daily where device_id = d.id and day > current_date - 7 and samples > 0),
             'users', (select coalesce(jsonb_agg(jsonb_build_object('win_sid', u.win_sid, 'win_name', u.win_name,
                                                                    'employee_id', u.employee_id, 'last_seen', u.last_seen)
                                                 order by u.last_seen desc), '[]')
                         from monitor.device_users u where u.device_id = d.id))
           order by d.status, e.full_name nulls first, d.hostname)
      from monitor.devices d
      left join monitor.employees e on e.id = d.employee_id
      left join lateral (select min(ts.id) id, string_agg(ts.name, '، ' order by ts.sort, ts.id) name
                               from public.team_section_members tm join public.team_sections ts on ts.id = tm.section_id
                              where tm.user_id = e.profile_id) g on true
     where v_scope is null or d.employee_id = any (v_scope)), '[]');
end $function$
;


CREATE OR REPLACE FUNCTION public.monitor_alerts(p_status text DEFAULT 'open'::text, p_employee bigint DEFAULT NULL::bigint, p_from date DEFAULT NULL::date, p_to date DEFAULT NULL::date, p_limit integer DEFAULT 200)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'app_private'
AS $function$
declare v_me uuid := app_private.monitor_require('monitor_alerts'); v_scope bigint[] := app_private.monitor_scope(v_me);
begin
  if p_status is not null and p_status not in ('open', 'acknowledged', 'dismissed', 'all') then
    raise exception 'حالة مش معروفة: %', p_status using errcode = '22023';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', a.id, 'kind', a.kind, 'label', app_private.monitor_alert_label(a.kind), 'severity', a.severity,
             'employee_id', a.employee_id, 'employee', e.full_name, 'group', g.name, 'device_id', a.device_id, 'device', d.hostname,
             'day', a.day, 'started_at', a.started_at, 'ended_at', a.ended_at, 'title', a.title, 'detail', a.detail,
             'status', a.status, 'handled_by', coalesce(nullif(btrim(p.full_name), ''), p.email), 'handled_at', a.handled_at,
             'note', a.note, 'created_at', a.created_at, 'updated_at', a.updated_at)
           order by a.created_at desc)
      from (select * from monitor.alerts a
             where (coalesce(p_status, 'open') = 'all' or a.status = coalesce(p_status, 'open'))
               and (p_employee is null or a.employee_id = p_employee)
               and (p_from is null or a.day >= p_from) and (p_to is null or a.day <= p_to)
               and (v_scope is null or a.employee_id = any (v_scope))
             order by a.created_at desc limit least(greatest(coalesce(p_limit, 200), 1), 1000)) a
      left join monitor.employees e on e.id = a.employee_id
      left join lateral (select min(ts.id) id, string_agg(ts.name, '، ' order by ts.sort, ts.id) name
                               from public.team_section_members tm join public.team_sections ts on ts.id = tm.section_id
                              where tm.user_id = e.profile_id) g on true
      left join monitor.devices d on d.id = a.device_id
      left join public.profiles p on p.id = a.handled_by), '[]');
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
                                'work_day', (v_pol->'work_days') @> to_jsonb(extract(dow from v_day)::int)),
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


