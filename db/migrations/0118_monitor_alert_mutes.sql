-- =====================================================================
-- Noon Smart Cost Catalog — 0118: «رقيب» pause one alert kind for one employee (2026-12-22)
--
--   A known exception («بيشتغل من الموبايل الأسبوع ده»، «جهازه في الصيانة»): no new alert of that kind
--   for that employee up to a day (1 to 90 days ahead). Alerts already raised stay as they are.
--     monitor.alert_mutes (employee, kind) unique
--     public.monitor_alert_mute(employee, kind, days)   days null = resume now        (monitor_alerts, audited)
--     public.monitor_alert_mutes()                       the pauses still on, for the people the viewer follows
--   monitor_alert_raise (0080's) returns before raising when the pair is paused.
-- =====================================================================

create table monitor.alert_mutes (
  id          bigserial primary key,
  employee_id bigint not null references monitor.employees(id) on delete cascade,
  kind        text not null references monitor.alert_rules(kind) on delete cascade,
  until       date not null,
  note        text check (length(note) <= 300),
  created_by  uuid references public.profiles(id) on delete set null,
  created_at  timestamptz not null default now(),
  unique (employee_id, kind)
);
alter table monitor.alert_mutes enable row level security;

create or replace function app_private.monitor_alert_raise(p_kind text, p_employee bigint, p_device uuid, p_key text, p_day date,
                                                          p_started timestamptz, p_ended timestamptz, p_title text, p_detail jsonb)
returns bigint language plpgsql volatile security definer set search_path = public, app_private as $$
declare r monitor.alert_rules; v_id bigint; v_new boolean; v_name text; v_host text; u uuid;
begin
  if p_kind = 'offline_in_hours' and p_employee is not null
     and exists (select 1 from monitor.away_periods ap
                  where ap.employee_id = p_employee and not ap.rejected and ap.started_at <= p_started + interval '5 minutes'
                    and coalesce(ap.ended_at, now()) >= p_started) then
    return null;
  end if;
  -- 0118: paused for this employee
  if p_employee is not null and exists (select 1 from monitor.alert_mutes m where m.employee_id = p_employee and m.kind = p_kind and m.until >= p_day) then
    return null;
  end if;
  select * into r from monitor.alert_rules where kind = p_kind;
  insert into monitor.alerts as a (kind, severity, employee_id, device_id, dedupe, day, started_at, ended_at, title, detail)
  values (p_kind, r.severity, p_employee, p_device, p_kind || ':' || p_key, p_day, p_started, p_ended, left(p_title, 300), coalesce(p_detail, '{}'))
  on conflict (dedupe) do update
     set ended_at = excluded.ended_at, title = excluded.title, detail = excluded.detail,
         updated_at = case when (a.title, a.detail) is distinct from (excluded.title, excluded.detail) then now() else a.updated_at end
  returning id, (xmax = 0) into v_id, v_new;
  if not v_new then return v_id; end if;

  select full_name into v_name from monitor.employees where id = p_employee;
  select hostname into v_host from monitor.devices where id = p_device;
  for u in select p.id from public.profiles p
            where p.active and app_private.team_can(p.id, 'monitor_alerts')
              and (case when p_employee is null then app_private.monitor_scope(p.id) is null
                        else app_private.monitor_sees(p.id, p_employee) end) loop
    perform app_private.notify_push(u, case when r.severity = 'high' then 'monitor_alert' else 'monitor_alert_low' end,
      'monitor:alert:' || v_id,
      coalesce(v_name, v_host, 'جهاز') || ': ' || app_private.monitor_alert_label(p_kind),
      left(p_title, 300), 'monitor/alerts', jsonb_build_object('alert', v_id, 'employee', p_employee));
  end loop;
  return v_id;
end $$;

create function public.monitor_alert_mute(p_employee bigint, p_kind text, p_days int, p_note text default null)
returns date language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_require('monitor_alerts'); v_until date;
begin
  perform app_private.monitor_check_employee(v_me, p_employee);
  if not exists (select 1 from monitor.alert_rules where kind = p_kind) then raise exception 'نوع تنبيه مش معروف' using errcode = 'P0002'; end if;
  if p_days is null then
    delete from monitor.alert_mutes where employee_id = p_employee and kind = p_kind;
  else
    if p_days not between 1 and 90 then raise exception 'المدة من يوم لـ 90 يوم' using errcode = '22023'; end if;
    v_until := (now() at time zone 'Africa/Cairo')::date + p_days - 1;
    insert into monitor.alert_mutes (employee_id, kind, until, note, created_by)
    values (p_employee, p_kind, v_until, nullif(left(btrim(coalesce(p_note, '')), 300), ''), v_me)
    on conflict (employee_id, kind) do update set until = excluded.until, note = excluded.note, created_by = excluded.created_by, created_at = now();
  end if;
  perform app_private.monitor_audit(v_me, case when p_days is null then 'alert_unmute' else 'alert_mute' end, p_employee::text,
                                    jsonb_build_object('kind', p_kind, 'until', v_until));
  return v_until;
end $$;
revoke all on function public.monitor_alert_mute(bigint, text, int, text) from public, anon;
grant execute on function public.monitor_alert_mute(bigint, text, int, text) to authenticated, service_role;

create function public.monitor_alert_mutes()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_require('monitor_alerts'); v_scope bigint[] := app_private.monitor_scope(v_me);
begin
  return coalesce((select jsonb_agg(jsonb_build_object('employee_id', m.employee_id, 'employee', e.full_name, 'kind', m.kind,
                                                       'label', app_private.monitor_alert_label(m.kind), 'until', m.until, 'note', m.note,
                                                       'by', coalesce(nullif(btrim(p.full_name), ''), p.email)) order by m.until, e.full_name)
                     from monitor.alert_mutes m join monitor.employees e on e.id = m.employee_id
                     left join public.profiles p on p.id = m.created_by
                    where m.until >= (now() at time zone 'Africa/Cairo')::date and (v_scope is null or m.employee_id = any (v_scope))), '[]');
end $$;
revoke all on function public.monitor_alert_mutes() from public, anon;
grant execute on function public.monitor_alert_mutes() to authenticated, service_role;
