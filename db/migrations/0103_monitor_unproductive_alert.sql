-- =====================================================================
-- Noon Smart Cost Catalog — 0103: «رقيب» alert: too long on unproductive programs and sites (2026-12-21)
--
--   unproductive_long (low, OFF by default): on a work day, the active minutes today on programs / title words
--   marked unproductive (0101) reach N (60 by default). One alert per person per day, it updates as the day goes.
--   The detail names the top three (program — window title).
-- monitor_scan_punch (0100's) is the same with one line added at its end, so monitor_scan itself is untouched.
-- =====================================================================

insert into monitor.alert_rules (kind, enabled, severity, params, sort) values
  ('unproductive_long', false, 'low', '{"min_minutes": 60}', 12)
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
    else p_kind end
$$;


create function app_private.monitor_scan_kinds(rules jsonb, v_day date, v_from timestamptz, p_now timestamptz)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare r record; v_n int;
begin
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

create or replace function app_private.monitor_scan_punch(rules jsonb, v_day date, v_from timestamptz, p_now timestamptz)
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

  -- 12) too long on programs / sites marked unproductive (0103)
  perform app_private.monitor_scan_kinds(rules, v_day, v_from, p_now);
end $$;
