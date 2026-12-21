-- read-only: «رقيب» on the team (after 0082/0096) — followed employees, their PCs, sections, calendar, holidays, leaves
\pset pager off
select 'monitor.employees' t, e.id, e.active, e.profile_id is not null has_profile,
       (select count(*) from monitor.devices d where d.employee_id = e.id) devices,
       (select string_agg(ts.name, '، ') from public.team_section_members tm join public.team_sections ts on ts.id = tm.section_id
         where tm.user_id = e.profile_id) sections
  from monitor.employees e order by e.id;
select 'policies' t, scope, count(*), max(updated_at) from monitor.policies group by scope;
select 'device_users' t, count(*), count(employee_id) from monitor.device_users;
select 'profiles' t, role, active, count(*) from public.profiles group by role, active order by 2, 3;
select 'sections' t, s.id, s.name, s.active,
       count(m.*) filter (where m.role = 'employee') employees, count(m.*) filter (where m.role = 'supervisor') supervisors
  from public.team_sections s left join public.team_section_members m on m.section_id = s.id group by s.id order by s.sort, s.id;
select 'monitor perms' t, unnest(permissions) perm, count(*) from public.profiles where permissions && array['monitor_view_all','monitor_view_group','monitor_screenshots','monitor_alerts','monitor_manage'] group by 2;
select 'work_hours' t, value from public.app_settings where key = 'work_hours';
select 'holidays (HR)' t, count(*), min(day), max(day) from public.hr_holidays;
select 'leaves (HR, approved)' t, count(*), count(*) filter (where (now() at time zone 'Africa/Cairo')::date between start_date and end_date) today
  from public.hr_requests where status = 'approved' and type in ('annual', 'casual', 'sick', 'unpaid', 'mission');
select 'work day today' t, app_private.work_day((now() at time zone 'Africa/Cairo')::date), (public.work_hours() ? 'holidays') has_holidays;
select 'away' t, count(*) filter (where team_away) away, count(*) filter (where team_away_leave) by_leave from public.profiles;
