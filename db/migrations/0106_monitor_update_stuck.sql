-- =====================================================================
-- Noon Smart Cost Catalog — 0106: «رقيب» alert: a PC that does not take its update (2026-12-21)
--
--   update_stuck (medium, on): a PC that is on (seen in the last 2 hours) is offered a newer release
--   (monitor_release_for) and either
--     * reported update_failed N times today (5 by default), or
--     * worked M minutes (30 by default) since that release was published and is still on the old version.
--   One alert per PC per day; the title names both versions and the last reason the PC gave.
-- monitor_scan_kinds (0103's) is the same with one call added at its start.
-- =====================================================================

insert into monitor.alert_rules (kind, enabled, severity, params, sort) values
  ('update_stuck', true, 'medium', '{"min_failures": 5, "min_minutes": 30}', 13)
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
    when 'update_stuck'       then 'الجهاز مش بيتحدّث'
    else p_kind end
$$;



create function app_private.monitor_scan_updates(rules jsonb, v_day date, v_from timestamptz, p_now timestamptz)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare r record; v_fail int; v_min int;
begin
  if not coalesce((rules->'update_stuck'->>'on')::boolean, false) then return; end if;
  v_fail := coalesce((rules->'update_stuck'->'p'->>'min_failures')::int, 5);
  v_min := coalesce((rules->'update_stuck'->'p'->>'min_minutes')::int, 30);
  for r in select d.id device_id, d.employee_id, d.hostname, coalesce(d.agent_version, '?') running, rel->>'version' offered, rl.created_at published,
                  f.n fails, f.why,
                  (select count(*) from monitor.activity_minutes a
                    where a.device_id = d.id and a.minute >= greatest(rl.created_at, v_from) and a.minute <= p_now) worked
             from monitor.devices d
             cross join lateral (select app_private.monitor_release_for(d.id) rel) o
             join monitor.releases rl on rl.version = o.rel->>'version'
             cross join lateral (select count(*) n, (array_agg(coalesce(ev.data->>'why', ev.data->>'error') order by ev.at desc)
                                                       filter (where coalesce(ev.data->>'why', ev.data->>'error') is not null))[1] why
                                   from monitor.events ev
                                  where ev.device_id = d.id and ev.kind = 'update_failed' and ev.at >= v_from and ev.at <= p_now) f
            where d.status = 'active' and d.last_seen_at > p_now - interval '2 hours' and o.rel is not null loop
    continue when r.fails < v_fail and r.worked < v_min;
    perform app_private.monitor_alert_raise('update_stuck', r.employee_id, r.device_id, r.device_id || ':' || v_day, v_day,
      greatest(r.published, v_from), p_now,
      format('%s لسه على %s والمتاح %s%s%s', r.hostname, r.running, r.offered,
             case when r.fails > 0 then format(' — فشل %s مرة النهارده', r.fails) else ' — ماحاولش يتحدّث' end,
             case when r.why is not null then format(' (آخر سبب: %s)', left(r.why, 120)) else '' end),
      jsonb_build_object('running', r.running, 'offered', r.offered, 'failures', r.fails, 'why', r.why));
  end loop;
end $$;
revoke all on function app_private.monitor_scan_updates(jsonb, date, timestamptz, timestamptz) from public, anon, authenticated;

create or replace function app_private.monitor_scan_kinds(rules jsonb, v_day date, v_from timestamptz, p_now timestamptz)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare r record; v_n int;
begin
  -- 13) a PC that does not take its update (0106)
  perform app_private.monitor_scan_updates(rules, v_day, v_from, p_now);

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
