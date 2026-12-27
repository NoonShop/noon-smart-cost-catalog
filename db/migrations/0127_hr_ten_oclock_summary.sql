-- =====================================================================
-- 0127: ملخص الساعة 10 للـ HR (بدل التذكير اليومي بتاع 9 الصبح)
--   إشعار واحد: مين اتأخر ومين لسه ماجاش، كام طلب مستني، والعقود والملفات وأعياد الميلاد.
--   الساعة من القواعد: rules.alerts.summary_hour (الافتراضي 10، وفاضي أو -1 = مقفول).
-- =====================================================================
update public.notify_types set label = 'ملخص الصبح: الحضور والطلبات والمواعيد' where code = 'hr_daily';

create or replace function app_private.hr_daily_alerts(p_now timestamptz default now()) returns void
language plpgsql volatile security definer set search_path = public, app_private as $$
declare a jsonb := coalesce((select rules->'alerts' from public.hr_settings where id = 1), '{}');
        v_hour int := coalesce((a->>'summary_hour')::int, 10);
        v_now timestamp := p_now at time zone 'Africa/Cairo'; v_today date := (p_now at time zone 'Africa/Cairo')::date;
        m uuid; v text[] := '{}'; x text; e record; sc record; t record; v_perm int; v_half boolean; v_start timestamp;
        n_all int := 0; n_here int := 0; v_late text[] := '{}'; v_miss text[] := '{}'; v_live boolean; v_title text; n_ask int;
        names constant int := 6;
begin
  if coalesce((a->>'enabled')::boolean, true) is false or v_hour < 0 or extract(hour from v_now) < v_hour then return; end if;
  if exists (select 1 from public.notifications where code = 'hr_daily' and key = 'hr_daily:' || v_today) then return; end if;
  update public.notifications set resolved_at = now() where code = 'hr_daily' and resolved_at is null;

  -- الحضور: اللي عندهم شغل النهارده وبيبصموا أصلاً، من غير اللي واخد إجازة
  for e in select h.* from public.hr_employees h where h.active and coalesce(h.device_user_id, h.code) is not null
              and (h.hire_date is null or h.hire_date <= v_today) and (h.end_date is null or h.end_date >= v_today) order by h.full_name loop
    continue when not exists (select 1 from public.hr_punches p where p.device_user_id = coalesce(nullif(btrim(e.device_user_id), ''), e.code)
                                 and (e.device_sn is null or p.device_sn = e.device_sn) and p.punched_at > v_now - interval '30 days' and p.punched_at < v_now);
    select * into sc from app_private.hr_schedule(e.id, v_today);
    continue when not extract(dow from v_today)::int = any (sc.work_days) or app_private.hr_is_holiday(e.id, v_today);
    continue when exists (select 1 from public.hr_requests r where r.employee_id = e.id and r.status = 'approved'
                            and r.type not in ('late', 'early', 'half') and v_today between r.start_date and r.end_date);
    select coalesce(max(r.minutes) filter (where r.type = 'late'), 0), coalesce(bool_or(r.type = 'half' and r.half = 'first'), false)
      into v_perm, v_half from public.hr_requests r where r.employee_id = e.id and r.status = 'approved' and v_today between r.start_date and r.end_date;
    v_start := v_today + sc.start_time;
    if v_half then v_start := v_start + (case when sc.end_time <= sc.start_time then interval '1 day' else interval '0' end + (sc.end_time - sc.start_time)) / 2;
    else v_start := v_start + make_interval(mins => v_perm); end if;
    select * into t from app_private.hr_day_times(e.id, v_today);
    if t.first is null or t.first > v_now then
      continue when v_now <= v_start + make_interval(mins => sc.grace);      -- ورديته لسه مابدأتش
      n_all := n_all + 1; v_miss := v_miss || e.full_name;
    else
      n_all := n_all + 1; n_here := n_here + 1;
      if date_trunc('minute', t.first) > v_start + make_interval(mins => sc.grace) then
        v_late := v_late || (e.full_name || ' (' || (extract(epoch from date_trunc('minute', t.first) - v_start) / 60)::int || ' د)');
      end if;
    end if;
  end loop;
  select coalesce(bool_or(last_seen > p_now - interval '30 minutes'), false) into v_live from public.hr_devices;
  if n_all > 0 then
    if not v_live then v := v || 'جهاز البصمة مقطوع، فالحضور ده ممكن يكون ناقص'::text; end if;
    if cardinality(v_miss) > 0 then
      v := v || ('لسه ماجاش: ' || array_to_string(v_miss[1:names], '، ') || case when cardinality(v_miss) > names then ' و' || cardinality(v_miss) - names || ' كمان' else '' end); end if;
    if cardinality(v_late) > 0 then
      v := v || ('متأخر: ' || array_to_string(v_late[1:names], '، ') || case when cardinality(v_late) > names then ' و' || cardinality(v_late) - names || ' كمان' else '' end); end if;
    if cardinality(v_miss) + cardinality(v_late) = 0 then v := v || 'كله حضر في ميعاده'::text; end if;
  end if;

  select count(*), min(created_at)::text into n_ask, x from (select created_at from public.hr_services where status = 'pending' union all select created_at from public.hr_requests where status = 'pending'
    union all select created_at from public.hr_appeals where status = 'pending') q;
  if n_ask > 0 then
    v := v || ('طلبات مستنية ردك: ' || n_ask || case when x::timestamptz < p_now - interval '2 days' then '، أقدمها يوم ' || to_char(x::timestamptz at time zone 'Africa/Cairo', 'DD/MM') else '' end); end if;

  -- قبلها بشهر وأسبوعين وأسبوع ويوم، ويومها: من غير زن كل يوم
  select string_agg(h.full_name || ' (' || to_char(i.contract_end, 'DD/MM') || ')', '، ' order by i.contract_end) into x
    from public.hr_employee_info i join public.hr_employees h on h.id = i.employee_id where h.active and i.contract_end - v_today in (30, 14, 7, 1, 0);
  if x is not null then v := v || ('عقود بتخلص: ' || x); end if;
  select string_agg(h.full_name || ' — ' || d.name || ' (' || to_char(d.expires_on, 'DD/MM') || ')', '، ' order by d.expires_on) into x
    from public.hr_documents d join public.hr_employees h on h.id = d.employee_id where h.active and d.expires_on - v_today in (30, 14, 7, 1, 0);
  if x is not null then v := v || ('ملفات بتخلص: ' || x); end if;
  select string_agg(full_name || ' (' || to_char(probation_end, 'DD/MM') || ')', '، ') into x
    from public.hr_employees where active and probation_end - v_today in (7, 0) and probation_result is distinct from 'passed';
  if x is not null then v := v || ('فترة اختبار بتخلص: ' || x); end if;
  select string_agg(h.full_name, '، ') into x from public.hr_employee_info i join public.hr_employees h on h.id = i.employee_id
   where h.active and to_char(i.birth_date, 'MM-DD') = to_char(v_today, 'MM-DD');
  if x is not null then v := v || ('🎂 عيد ميلاد النهارده: ' || x); end if;
  if cardinality(v) = 0 then return; end if;

  v_title := case when n_all > 0 then 'ملخص النهارده: ' || n_here || ' من ' || n_all || ' وصلوا' || case when cardinality(v_late) > 0 then '، ' || cardinality(v_late) || ' متأخر' else '' end
                  else 'ملخص شؤون الموظفين النهارده' end;
  for m in select * from app_private.hr_managers() loop
    perform app_private.notify_push(m, 'hr_daily', 'hr_daily:' || v_today, v_title, array_to_string(v, E'\n'), 'hr', '{}');
  end loop;
end $$;
revoke all on function app_private.hr_daily_alerts(timestamptz) from public, anon, authenticated;
