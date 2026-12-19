-- read-only: what monitoring's own employees/groups/policies hold, and the team they will move to (counts and ids)
\pset pager off
select 'monitor.employees' t, e.id, e.active, e.group_id, e.profile_id is not null has_profile,
       (select count(*) from public.profiles p where btrim(p.full_name) = btrim(e.full_name)) same_name_profiles,
       (select count(*) from monitor.devices d where d.employee_id = e.id) devices
  from monitor.employees e order by e.id;
select 'groups' t, count(*) from monitor.groups;
select 'group_supervisors' t, count(*) from monitor.group_supervisors;
select 'policies' t, scope, count(*), max(updated_at) from monitor.policies group by scope;
select 'device_users' t, count(*), count(employee_id) from monitor.device_users;
select 'profiles' t, role, active, count(*) from public.profiles group by role, active order by 2, 3;
select 'sections' t, s.id, s.name, s.active,
       count(m.*) filter (where m.role = 'employee') employees, count(m.*) filter (where m.role = 'supervisor') supervisors
  from public.team_sections s left join public.team_section_members m on m.section_id = s.id group by s.id order by s.sort, s.id;
select 'members in >1 section (employee role)' t, count(*) from (select user_id from public.team_section_members where role = 'employee' group by user_id having count(*) > 1) x;
select 'monitor perms' t, unnest(permissions) perm, count(*) from public.profiles where permissions && array['monitor_view_all','monitor_view_group','monitor_screenshots','monitor_alerts','monitor_manage'] group by 2;
