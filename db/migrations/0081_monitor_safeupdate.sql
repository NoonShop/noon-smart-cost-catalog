-- 0081: the heartbeat failed on the server with «UPDATE requires a WHERE clause».
-- The server's API refuses an UPDATE/DELETE without WHERE (pg-safeupdate), and two monitor functions touched their
-- one-row state tables without one:
--   * monitor_purge_due (retention, inside every heartbeat) → every heartbeat failed, so devices never showed online;
--   * monitor_scan (alerts) → the error was caught, so the alert scan never ran through the API.
-- Same functions, with «where id» added. Nothing else changes.

CREATE OR REPLACE FUNCTION app_private.monitor_purge_due(p_now timestamp with time zone DEFAULT now())
 RETURNS text[]
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_paths text[];
begin
  perform 1 from monitor.purge_state where last_at < p_now - interval '10 minutes' for update skip locked;
  if not found then return null; end if;
  update monitor.purge_state set last_at = p_now where id;

  delete from monitor.activity_minutes where minute < p_now - interval '400 days';
  delete from monitor.events where at < p_now - interval '180 days';
  delete from monitor.batches where received_at < p_now - interval '60 days';
  delete from monitor.device_health_daily where day < (p_now - interval '180 days')::date;
  delete from monitor.device_logs where at < p_now - interval '30 days';

  with keep as (   -- each employee's own setting; screenshots of nobody's PC use the company's
    select e.id employee_id, coalesce((app_private.monitor_policy_for(e.id)->>'screenshot_keep_days')::int, 90) days
      from monitor.employees e
    union all
    select null, coalesce((app_private.monitor_policy_for(null)->>'screenshot_keep_days')::int, 90)
  )
  select array_agg(path) into v_paths
    from (select s.path
            from monitor.screenshots s
            join keep k on k.employee_id is not distinct from s.employee_id
           where s.taken_at < p_now - make_interval(days => greatest(k.days, 7))
              or (not s.stored and s.created_at < p_now - interval '2 days')   -- never reached storage
           order by s.taken_at
           limit 300) x;
  return v_paths;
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
                and (x.pol->'work_days') @> to_jsonb(extract(dow from v_day)::int)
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
                and (x.pol->'work_days') @> to_jsonb(extract(dow from v_day)::int) loop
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

