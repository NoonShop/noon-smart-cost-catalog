-- =====================================================================
-- 0120: تذكير «نسيت تبصم انصراف؟» من وقت حضور الموظف، مش من ميعاد الوردية المكتوب:
-- اللي جه متأخر بيكمّل ساعاته (rules.flex)، فالتذكير بيتبعت بعد ميعاده الفعلي. نفس دالة 0119 غير كده.
-- =====================================================================
create or replace function app_private.hr_attendance_scan(p_now timestamptz default now()) returns void
language plpgsql volatile security definer set search_path = public, app_private as $$
declare a jsonb := coalesce((select rules->'alerts' from public.hr_settings where id = 1), '{}');
        v_flex jsonb := coalesce((select rules->'flex' from public.hr_settings where id = 1), '{}');
        v_now timestamp := p_now at time zone 'Africa/Cairo'; v_today date := (p_now at time zone 'Africa/Cairo')::date;
        n_in int := coalesce((a->>'in_after')::int, 15); n_mgr int := coalesce((a->>'manager_after')::int, 30); n_out int := coalesce((a->>'out_after')::int, 30);
        e record; sc record; t record; q record; d date; v_start timestamp; v_end timestamp; v_mid timestamp; v_due timestamp; v_fresh boolean;
        g jsonb := '{}'; k text; m uuid; v_late text[]; v_miss text[];
begin
  if coalesce((a->>'enabled')::boolean, true) is false then return; end if;
  -- تنبيهات امبارح خلصت
  update public.notifications set resolved_at = now()
   where resolved_at is null and code in ('hr_attendance_day', 'hr_punch_in', 'hr_punch_out') and (data->>'day')::date < v_today - 1;
  update public.notifications set resolved_at = now()
   where resolved_at is null and code in ('hr_attendance_day', 'hr_punch_in') and (data->>'day')::date < v_today;

  for e in select h.* from public.hr_employees h where h.active and coalesce(h.device_user_id, h.code) is not null loop
    -- الجهاز بتاعه لازم يكون متوصل دلوقتي (وإلا البصمة ممكن تكون لسه ماوصلتش)، والموظف بيبصم أصلاً
    select exists (select 1 from public.hr_devices v where (e.device_sn is null or v.serial = e.device_sn) and v.last_seen > p_now - interval '20 minutes') into v_fresh;
    continue when not v_fresh;
    continue when not exists (select 1 from public.hr_punches p where p.device_user_id = coalesce(nullif(btrim(e.device_user_id), ''), e.code)
                                 and (e.device_sn is null or p.device_sn = e.device_sn) and p.punched_at > v_now - interval '30 days' and p.punched_at < v_today);
    foreach d in array array[v_today - 1, v_today] loop
      continue when e.hire_date is not null and d < e.hire_date;
      continue when e.end_date is not null and d > e.end_date;
      select * into sc from app_private.hr_schedule(e.id, d);
      continue when not extract(dow from d)::int = any (sc.work_days) or app_private.hr_is_holiday(e.id, d);
      continue when exists (select 1 from public.hr_requests r where r.employee_id = e.id and r.status = 'approved'
                              and r.type not in ('late', 'early', 'half') and d between r.start_date and r.end_date);
      v_start := d + sc.start_time;
      v_end := d + sc.end_time + case when sc.end_time <= sc.start_time then interval '1 day' else interval '0' end;
      k := to_char(v_start, 'HH24:MI');
      v_mid := v_start + (v_end - v_start) / 2;
      select coalesce(max(r.minutes) filter (where r.type = 'late'), 0) late_m, coalesce(max(r.minutes) filter (where r.type = 'early'), 0) early_m,
             bool_or(r.type = 'half' and r.half = 'first') h1, bool_or(r.type = 'half' and r.half is distinct from 'first') h2
        into q from public.hr_requests r where r.employee_id = e.id and r.status = 'approved' and d between r.start_date and r.end_date;
      if q.h1 then v_start := v_mid; else v_start := v_start + make_interval(mins => q.late_m); end if;
      if q.h2 then v_end := v_mid; else v_end := v_end - make_interval(mins => q.early_m); end if;
      select * into t from app_private.hr_day_times(e.id, d);
      -- الانصراف من وقت الحضور (0120): اللي اتأخر لسه عليه يكمّل ساعاته، فالتذكير بيستنى
      if t.first > v_start and coalesce((v_flex->>'enabled')::boolean, true) and coalesce((v_flex->>'late_makes_up')::boolean, true) then
        v_end := v_end + (t.first - v_start);
      end if;
      v_due := v_start + make_interval(mins => sc.grace);

      -- الموظف: افتكر تبصم حضور
      if t.first is not null then
        perform app_private.notify_resolve('hr_in:' || e.id || ':' || d);
      elsif d = v_today and v_now >= v_due + make_interval(mins => n_in) and v_now < v_end and e.profile_id is not null then
        perform app_private.notify_push(e.profile_id, 'hr_punch_in', 'hr_in:' || e.id || ':' || d, 'مفيش بصمة حضور ليك النهارده',
          'لو انت في الشغل، افتكر تبصم. لو مش جاي، قدّم طلب إجازة.', 'hr/me', jsonb_build_object('day', d));
      end if;
      -- الموظف: افتكر تبصم انصراف
      if t.first is not null and t.last - t.first >= interval '30 minutes' then
        perform app_private.notify_resolve('hr_out:' || e.id || ':' || d);
      elsif t.first is not null and v_now >= v_end + make_interval(mins => n_out) and v_now < v_end + make_interval(mins => n_out + 180) and e.profile_id is not null then
        perform app_private.notify_push(e.profile_id, 'hr_punch_out', 'hr_out:' || e.id || ':' || d, 'نسيت تبصم انصراف؟',
          'ميعاد انصرافك كان ' || to_char(v_end, 'HH12:MI') || ' ومفيش بصمة انصراف. لو لسه في المكان ابصم، ولو مشيت كلم شؤون الموظفين.', 'hr/my-attendance', jsonb_build_object('day', d));
      end if;
      -- المدير: مين اتأخر ومين ماجاش، لكل ميعاد وردية
      if d = v_today and v_now >= v_due + make_interval(mins => n_mgr) then
        if not g ? k then g := g || jsonb_build_object(k, jsonb_build_object('late', '[]'::jsonb, 'miss', '[]'::jsonb)); end if;
        if t.first is null then g := jsonb_set(g, array[k, 'miss'], (g->k->'miss') || to_jsonb(e.full_name));
        elsif date_trunc('minute', t.first) > v_due then
          g := jsonb_set(g, array[k, 'late'], (g->k->'late') || to_jsonb(e.full_name || ' (' || (extract(epoch from date_trunc('minute', t.first) - v_start) / 60)::int || ' د)'));
        end if;
      end if;
    end loop;
  end loop;

  for k in select jsonb_object_keys(g) loop
    v_late := array(select jsonb_array_elements_text(g->k->'late')); v_miss := array(select jsonb_array_elements_text(g->k->'miss'));
    continue when cardinality(v_late) + cardinality(v_miss) = 0;
    for m in select * from app_private.hr_managers() loop
      perform app_private.notify_push(m, 'hr_attendance_day', 'hr_att:' || v_today || ':' || k,
        'حضور وردية ' || k || ': ' || concat_ws('، ', case when cardinality(v_miss) > 0 then cardinality(v_miss) || ' ماحضرش' end, case when cardinality(v_late) > 0 then cardinality(v_late) || ' متأخر' end),
        concat_ws(' — ', case when cardinality(v_miss) > 0 then 'ماحضرش: ' || array_to_string(v_miss, '، ') end, case when cardinality(v_late) > 0 then 'متأخر: ' || array_to_string(v_late, '، ') end),
        'hr/attendance', jsonb_build_object('day', v_today));
    end loop;
  end loop;
end $$;
