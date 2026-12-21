-- =====================================================================
-- Noon Smart Cost Catalog — 0100: alerts when the fingerprint and the PC disagree (2026-12-21)
--
--   * punch_no_pc (medium, on): punched in on a work day, and the PC shows no hand on the mouse or keyboard for an
--     hour after the punch (or no activity at all yet).
--   * pc_no_punch (low, on): worked an hour on the PC on a work day with no punch, for a person whose fingerprint is
--     in use (a punch in the last 30 days) — not for people HR does not follow on the device.
--   Both only for followed people with an active PC, on their work days (their HR hours, not on holidays or leaves).
-- =====================================================================

insert into monitor.alert_rules (kind, enabled, severity, params, sort) values
  ('punch_no_pc', true, 'medium', '{"min_minutes": 60}', 10),
  ('pc_no_punch', true, 'low', '{"min_minutes": 60}', 11)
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
    else p_kind end
$$;

-- did this person punch in the last 30 days (is the fingerprint in use for them)?
create function app_private.monitor_punches_recently(p_employee bigint, p_day date)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from monitor.employees e join public.hr_employees h on h.profile_id = e.profile_id
                   join public.hr_punches p on p.device_user_id = coalesce(nullif(h.device_user_id, ''), h.code)
                                           and (h.device_sn is null or p.device_sn = h.device_sn)
                  where e.id = p_employee and p.punched_at >= p_day - 30 and p.punched_at < p_day)
$$;
revoke all on function app_private.monitor_punches_recently(bigint, date) from public, anon, authenticated;

create function app_private.monitor_scan_punch(rules jsonb, v_day date, v_from timestamptz, p_now timestamptz)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare r record; v_n int; v_in timestamptz; v_first timestamptz;
begin
  if (rules->'punch_no_pc'->>'on')::boolean then
    v_n := coalesce((rules->'punch_no_pc'->'p'->>'min_minutes')::int, 60);
    for r in select e.id employee_id, pu.punch
               from monitor.employees e
               cross join lateral (select app_private.monitor_policy_for(e.id) pol) x
               cross join lateral (select app_private.monitor_punch(e.id, v_day) punch) pu
              where e.active and pu.punch is not null
                and exists (select 1 from monitor.devices d where d.employee_id = e.id and d.status = 'active')
                and app_private.monitor_work_day(e.id, v_day, x.pol) loop
      v_in := (v_day + (r.punch->>'in')::time) at time zone 'Africa/Cairo';
      continue when p_now < v_in + make_interval(mins => v_n);
      select min(a.minute) into v_first from monitor.activity_minutes a
       where a.employee_id = r.employee_id and a.minute >= v_in - interval '30 minutes' and a.minute <= p_now
         and a.mouse + a.keys > 0 and not a.locked;
      if v_first is null or v_first > v_in + make_interval(mins => v_n) then
        perform app_private.monitor_alert_raise('punch_no_pc', r.employee_id, null, r.employee_id || ':' || v_day, v_day,
          v_in, v_first,
          case when v_first is null then format('بصم %s ومفيش أي شغل على الجهاز لحد %s', r.punch->>'in', app_private.monitor_hm(p_now))
               else format('بصم %s وأول شغل على الجهاز %s (بعد %s دقيقة)', r.punch->>'in', app_private.monitor_hm(v_first),
                           (extract(epoch from v_first - v_in) / 60)::int) end,
          jsonb_build_object('punch', r.punch, 'first', v_first));
      end if;
    end loop;
  end if;

  if (rules->'pc_no_punch'->>'on')::boolean then
    v_n := coalesce((rules->'pc_no_punch'->'p'->>'min_minutes')::int, 60);
    for r in select e.id employee_id, w.n, w.t0
               from monitor.employees e
               cross join lateral (select app_private.monitor_policy_for(e.id) pol) x
               cross join lateral (select count(*) n, min(a.minute) t0 from monitor.activity_minutes a
                                    where a.employee_id = e.id and a.minute >= v_from and a.minute <= p_now
                                      and a.mouse + a.keys > 0 and not a.locked) w
              where e.active and w.n >= v_n
                and app_private.monitor_work_day(e.id, v_day, x.pol)
                and app_private.monitor_punch(e.id, v_day) is null
                and app_private.monitor_punches_recently(e.id, v_day) loop
      perform app_private.monitor_alert_raise('pc_no_punch', r.employee_id, null, r.employee_id || ':' || v_day, v_day,
        r.t0, p_now, format('شغّال على الجهاز من %s (%s دقيقة) ومفيش بصمة النهارده', app_private.monitor_hm(r.t0), r.n),
        jsonb_build_object('minutes', r.n));
    end loop;
  end if;
end $$;
revoke all on function app_private.monitor_scan_punch(jsonb, date, timestamptz, timestamptz) from public, anon, authenticated;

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

  -- 10, 11) the fingerprint and the PC (0100)
  perform app_private.monitor_scan_punch(rules, v_day, v_from, p_now);

  return (select count(*) from monitor.alerts where id > v_before);
end $function$
;
