-- =====================================================================
-- Noon Smart Cost Catalog — 0107: «رقيب» update status on the devices page (2026-12-21)
--
-- monitor_devices (0082's) is the same, with one key added per PC:
--   update: {offered (the newer release it is offered, or null), failures_today, last_failed_at, why}
-- =====================================================================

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
             -- 0107: the newer release this PC is offered, and how its tries went today
             'update', (select jsonb_build_object('offered', app_private.monitor_release_for(d.id)->>'version',
                                                  'failures_today', count(*),
                                                  'last_failed_at', max(ev.at),
                                                  'why', (array_agg(coalesce(ev.data->>'why', ev.data->>'error') order by ev.at desc))[1])
                          from monitor.events ev
                         where ev.device_id = d.id and ev.kind = 'update_failed'
                           and ev.at >= app_private.monitor_day_start((now() at time zone 'Africa/Cairo')::date)),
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
