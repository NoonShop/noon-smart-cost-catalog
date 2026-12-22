-- =====================================================================
-- Noon Smart Cost Catalog — 0112: «رقيب» yesterday in the morning e-mail (2026-12-22)
--
--   The 9:00 summary (notify_digest, 0051) gets a «متابعة الأجهزة — امبارح» section for everyone who follows
--   employees (their own scope only), as the notification kind «monitor_daily» (Settings → «الإشعارات»):
--     present of expected, who was absent, who was late, the average PC work / activity / productive share,
--     yesterday's alerts and the ones still open, the PCs that sent nothing since yesterday.
--   0051's notify_digest is kept as app_private.notify_digest_base; public.notify_digest adds the section.
-- =====================================================================

insert into public.notify_types (code, label, audience, timing, email, locked, params, sort) values
  ('monitor_daily', 'ملخص متابعة الأجهزة الصبح (امبارح)', 'manager', 'digest', true, false, '{}', 51)
on conflict (code) do nothing;

create function app_private.monitor_day_lines(p_uid uuid, p_day date)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_scope bigint[] := app_private.monitor_scope(p_uid); v_lines jsonb := '[]'; s record; v_k jsonb; v_al record;
begin
  select count(*) filter (where r.work_day) wd, count(*) filter (where r.work_day and r.first is not null) present,
         string_agg(r.name, '، ' order by r.name) filter (where r.absent) absent,
         string_agg(format('%s (%s د)', r.name, r.late), '، ' order by r.late desc) filter (where r.late > 15) late,
         count(*) filter (where r.first is not null) worked, sum(r.work) filter (where r.first is not null) work,
         sum(r.act_seconds) filter (where r.first is not null) act,
         array_agg(r.employee_id) filter (where r.first is not null) ids
    into s from app_private.monitor_report_rows(p_day, p_day, v_scope) r;
  if coalesce(s.wd, 0) = 0 and coalesce(s.worked, 0) = 0 then return '[]'; end if;   -- a day off for everyone
  if s.wd > 0 then
    v_lines := v_lines || to_jsonb(format('حضر %s من %s%s', s.present, s.wd, coalesce('، غاب: ' || s.absent, '')));
  end if;
  if s.late is not null then v_lines := v_lines || to_jsonb('اتأخر: ' || s.late); end if;
  if s.worked > 0 then
    select jsonb_build_object('p', coalesce(sum((k->>'productive')::int), 0),
                              'all', coalesce(sum((k->>'productive')::int + (k->>'unproductive')::int + (k->>'neutral')::int), 0))
      into v_k from unnest(s.ids) e(id)
      cross join lateral (select app_private.monitor_kind_split(e.id, app_private.monitor_day_start(p_day), app_private.monitor_day_start(p_day + 1)) k) x;
    v_lines := v_lines || to_jsonb(format('متوسط الشغل على الجهاز %s س %s د، نشاط %s%%%s',
                 (s.work / s.worked) / 60, lpad(((s.work / s.worked) % 60)::text, 2, '0'),
                 case when s.work > 0 then round(100.0 * s.act / (60 * s.work)) else 0 end,
                 case when (v_k->>'all')::int > 0 then format('، منتج %s%%', round(100.0 * (v_k->>'p')::int / (v_k->>'all')::int)) else '' end));
  end if;
  if app_private.team_can(p_uid, 'monitor_alerts') then
    select count(*) filter (where a.day = p_day) n, count(*) filter (where a.day = p_day and a.severity = 'high') high,
           count(*) filter (where a.status = 'open') open
      into v_al from monitor.alerts a
     where (a.day = p_day or a.status = 'open') and (v_scope is null or a.employee_id = any (v_scope) or a.employee_id is null);
    if v_al.n + v_al.open > 0 then
      v_lines := v_lines || to_jsonb(format('تنبيهات امبارح: %s%s، لسه مفتوح: %s', v_al.n,
                   case when v_al.high > 0 then format(' (مهم %s)', v_al.high) else '' end, v_al.open));
    end if;
  end if;
  v_lines := v_lines || coalesce((select jsonb_agg(x) from (
               select 'أجهزة مابعتتش حاجة من امبارح: ' || string_agg(format('%s (%s)', d.hostname, e.full_name), '، ' order by e.full_name) x
                 from monitor.devices d join monitor.employees e on e.id = d.employee_id
                where d.status = 'active' and e.active and (v_scope is null or e.id = any (v_scope))
                  and d.last_seen_at < app_private.monitor_day_start(p_day)
                having count(*) > 0) y), '[]');
  return v_lines;
end $$;
revoke all on function app_private.monitor_day_lines(uuid, date) from public, anon, authenticated;

-- 0051's summary as it is, under another name
alter function public.notify_digest() set schema app_private;
alter function app_private.notify_digest() rename to notify_digest_base;
revoke all on function app_private.notify_digest_base() from public, anon, authenticated;

create function public.notify_digest()
returns jsonb language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_base jsonb := app_private.notify_digest_base(); v_out jsonb := '[]'; v_p record; v_lines jsonb; v_sec jsonb; v_i int;
        v_y date := (now() at time zone 'Africa/Cairo')::date - 1;
begin
  if not exists (select 1 from public.notify_types where code = 'monitor_daily' and active and email) then return v_base; end if;
  for v_p in select pr.* from public.profiles pr where pr.active and coalesce(pr.email, '') like '%@%'
               and (app_private.team_can(pr.id, 'monitor_view_all') or app_private.team_can(pr.id, 'monitor_view_group')
                    or app_private.team_can(pr.id, 'monitor_manage'))
               and not exists (select 1 from public.notify_mutes m where m.user_id = pr.id and m.code = 'monitor_daily') loop
    v_lines := app_private.monitor_day_lines(v_p.id, v_y);
    continue when jsonb_array_length(v_lines) = 0;
    v_sec := jsonb_build_object('title', 'متابعة الأجهزة — امبارح', 'link', format('monitor/attendance?from=%s&to=%s', v_y, v_y), 'lines', v_lines);
    select i - 1 into v_i from jsonb_array_elements(v_base) with ordinality t(x, i) where x->>'user' = v_p.id::text;
    if v_i is null then
      v_base := v_base || jsonb_build_object('user', v_p.id, 'email', v_p.email, 'name', coalesce(nullif(btrim(v_p.full_name), ''), v_p.email),
                                             'ids', '[]'::jsonb, 'sections', jsonb_build_array(v_sec));
    else
      v_base := jsonb_set(v_base, array[v_i::text, 'sections'], (v_base->v_i->'sections') || v_sec);
    end if;
    v_i := null;
  end loop;
  return v_base;
end $$;
revoke all on function public.notify_digest() from public, anon, authenticated;

-- 0078's, plus: the morning summary kind can only be in the summary
create or replace function public.notify_type_save(p_code text, p_timing text, p_email boolean, p_active boolean, p_params jsonb default null)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.team_actor(true); t public.notify_types; k text;
begin
  if v_me not in (select * from app_private.notify_managers()) then raise exception 'مش معاك صلاحية' using errcode = '42501'; end if;
  select * into t from public.notify_types where code = p_code;
  if not found then raise exception 'نوع إشعار مش معروف' using errcode = 'P0002'; end if;
  if p_timing is not null and p_timing <> all (case when t.code in ('weekly_team', 'monitor_weekly') then array['weekly']
                                                     when t.code = 'monitor_daily' then array['digest']
                                                     when t.code in ('queue_stale', 'review_stale') then array['twice', 'page']
                                                     else array['instant', 'digest', 'page'] end) then
    raise exception 'التوقيت ده مش متاح للإشعار ده' using errcode = '22023';
  end if;
  if t.locked and p_active is false then raise exception 'الإشعار ده مايتقفلش' using errcode = '22023'; end if;
  if p_params is not null then
    for k in select jsonb_object_keys(p_params) loop
      if not (t.params ? k) or coalesce(p_params->>k, '') !~ '^[0-9]+$' or (p_params->>k)::numeric not between 1 and 1000000 then
        raise exception 'القيمة «%» لازم تكون رقم صحيح', k using errcode = '22023';
      end if;
    end loop;
  end if;
  update public.notify_types
     set timing = coalesce(p_timing, timing),
         email = coalesce(p_email, email), active = coalesce(p_active, active),
         params = case when p_params is null then params else params || (select jsonb_object_agg(k2, (p_params->>k2)::numeric) from jsonb_object_keys(p_params) k2) end
   where code = p_code;
end $$;
revoke all on function public.notify_type_save(text, text, boolean, boolean, jsonb) from public, anon;
grant execute on function public.notify_type_save(text, text, boolean, boolean, jsonb) to authenticated;
