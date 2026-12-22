-- =====================================================================
-- 0119: شؤون الموظفين
--   * الوردية بتاريخ (من يوم لـ يوم): تغيير الوردية مابيغيّرش الأيام اللي فاتت، والشيفتات المتغيرة بتتعمل مقدماً.
--   * وردية بتعدّي نص الليل: بصمة لحد ساعة معينة (القواعد، 2:00) تبقى انصراف اليوم اللي قبله.
--   * مواعيد مؤقتة (رمضان): من تاريخ لتاريخ، لكل وردية مواعيدها.
--   * الإجازات الرسمية: اليوم الأصلي واليوم اللي اتاخدت فيه، وبدل لموظف واحد؛ وإجازات 2027.
--   * إذن نص يوم.
--   * رصيد السنة اللي خلصت: يترحّل أو ياخد بداله فلوس (الموظف يختار، والـ HR يعتمد).
--   * تنبيهات: مين اتأخر ومين ماجاش (للمدير)، ونسيت تبصم (للموظف). بتتشيّك كل كام دقيقة مع اتصال أجهزة البصمة.
-- الـ KPI ورقيب بيقروا مواعيد الموظف من نفس المكان (app_private.hr_schedule). الشرح: docs/hr.md.
-- =====================================================================

-- ---------- الورديات ----------
alter table public.hr_shifts add column past_midnight boolean not null default false;
alter table public.hr_employees add column custom_past_midnight boolean not null default false;
alter table public.hr_employees add column opening_leave_year int default (extract(year from (now() at time zone 'Africa/Cairo'))::int);

-- وردية موظف في مدة معينة. بتسبق وردية الموظف الحالية؛ والمواعيد اللي هنا (لو مكتوبة) بتسبق مواعيد الوردية نفسها.
create table public.hr_shift_assignments (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.hr_employees(id) on delete cascade,
  from_date date not null,
  to_date date not null,
  shift_id uuid references public.hr_shifts(id) on delete cascade,
  custom_start time, custom_end time, custom_grace int, custom_work_days int[], custom_past_midnight boolean not null default false,
  is_history boolean not null default false,       -- مواعيده القديمة قبل آخر تغيير (المؤقت بيسبقها)
  note text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  check (to_date >= from_date)
);
create index hr_shift_assignments_idx on public.hr_shift_assignments (employee_id, from_date);

-- مواعيد مؤقتة: hours = [{"shift_id": "…"|null, "start": "10:00", "end": "15:00"}] ، null = كل اللي مالهمش سطر
create table public.hr_season_hours (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  from_date date not null,
  to_date date not null,
  hours jsonb not null default '[]',
  created_at timestamptz not null default now(),
  check (to_date >= from_date)
);

-- ---------- الإجازات الرسمية ----------
alter table public.hr_holidays add column official_day date;            -- اليوم الأصلي لو اتاخدت في يوم تاني
alter table public.hr_holidays add column tentative boolean not null default false;   -- متوقع: مستني رؤية الهلال أو قرار
update public.hr_holidays set official_day = day where official_day is null;

-- إجازات رسمية مش محسوبة عندنا (موجودة في الكشف بس، ومابتأثرش على حاجة)
create table public.hr_holidays_skipped (
  day date primary key,
  official_day date,
  name text not null,
  tentative boolean not null default false
);

create table public.hr_holiday_swaps (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.hr_employees(id) on delete cascade,
  holiday_day date not null,        -- الإجازة اللي اشتغل فيها
  taken_on date not null,           -- اليوم اللي أخده بدالها
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  unique (employee_id, holiday_day), unique (employee_id, taken_on)
);

insert into public.hr_holidays (day, official_day, name, tentative) values
  ('2027-01-07', '2027-01-07', 'عيد الميلاد المجيد', false),
  ('2027-01-25', '2027-01-25', 'عيد الشرطة وثورة 25 يناير', false),
  ('2027-03-09', '2027-03-09', 'عيد الفطر (أول يوم)', true),
  ('2027-03-10', '2027-03-10', 'عيد الفطر (تاني يوم)', true),
  ('2027-03-11', '2027-03-11', 'عيد الفطر (تالت يوم)', true),
  ('2027-04-25', '2027-04-25', 'عيد تحرير سيناء', false),
  ('2027-05-01', '2027-05-01', 'عيد العمال', false),
  ('2027-05-03', '2027-05-03', 'شم النسيم', false),
  ('2027-05-15', '2027-05-15', 'وقفة عرفات', true),
  ('2027-05-16', '2027-05-16', 'عيد الأضحى (أول يوم)', true),
  ('2027-05-17', '2027-05-17', 'عيد الأضحى (تاني يوم)', true),
  ('2027-05-18', '2027-05-18', 'عيد الأضحى (تالت يوم)', true),
  ('2027-06-06', '2027-06-06', 'رأس السنة الهجرية', true),
  ('2027-06-30', '2027-06-30', 'ثورة 30 يونيو', false),
  ('2027-07-23', '2027-07-23', 'ثورة 23 يوليو', false),
  ('2027-08-14', '2027-08-14', 'المولد النبوي', true),
  ('2027-10-06', '2027-10-06', 'عيد القوات المسلحة', false)
on conflict (day) do nothing;

-- ---------- إذن نص يوم ----------
alter table public.hr_requests drop constraint hr_requests_type_check;
alter table public.hr_requests add constraint hr_requests_type_check
  check (type in ('annual', 'casual', 'sick', 'unpaid', 'late', 'early', 'mission', 'half'));
alter table public.hr_requests add column half text check (half in ('first', 'second'));   -- أول النهار ولا آخره

create or replace function app_private.hr_request_label(r public.hr_requests) returns text
language sql immutable set search_path = '' as $$
  select (case r.type when 'annual' then 'إجازة اعتيادية' when 'casual' then 'إجازة عارضة' when 'sick' then 'إجازة مرضية'
                      when 'unpaid' then 'إجازة بدون مرتب' when 'late' then 'إذن تأخير' when 'early' then 'إذن انصراف بدري'
                      when 'mission' then 'مأمورية'
                      when 'half' then 'إذن نص يوم' || case r.half when 'first' then ' (أول النهار)' when 'second' then ' (آخر النهار)' else '' end
                      else r.type end)
      || case when r.end_date > r.start_date then ' من ' || to_char(r.start_date, 'DD/MM') || ' لـ ' || to_char(r.end_date, 'DD/MM')
              else ' يوم ' || to_char(r.start_date, 'DD/MM') end
$$;

-- ---------- رصيد السنة اللي خلصت ----------
create table public.hr_leave_years (
  employee_id uuid not null references public.hr_employees(id) on delete cascade,
  year int not null,
  choice text check (choice in ('carry', 'cash')),     -- اختيار الموظف
  chosen_at timestamptz,
  status text not null default 'chosen' check (status in ('chosen', 'approved')),
  remaining numeric not null default 0,
  carry_days numeric not null default 0 check (carry_days >= 0),
  cash_days numeric not null default 0 check (cash_days >= 0),
  cash_amount numeric not null default 0 check (cash_amount >= 0),
  period_key text,
  adjustment_id uuid references public.hr_adjustments(id) on delete set null,
  decided_by uuid references public.profiles(id) on delete set null,
  decided_at timestamptz,
  note text,
  primary key (employee_id, year)
);
-- الترحيل من غير حد أقصى (الاختيار لكل موظف)، و14 يوم رصيد = شهر مرتب؛ الاتنين يتعدّلوا من القواعد
update public.hr_settings set rules = jsonb_set(jsonb_set(rules, '{annual,carry_over_max}', 'null'), '{annual,cash_month_days}', '14')
 where id = 1 and rules ? 'annual';

-- ---------- الصلاحيات والسجل ----------
do $$
declare t text;
begin
  foreach t in array array['hr_shift_assignments', 'hr_season_hours', 'hr_holiday_swaps', 'hr_leave_years', 'hr_holidays_skipped'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon', t);
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
    execute format('create policy %I on public.%I for all to authenticated using (app_private.hr_is_manager()) with check (app_private.hr_is_manager())', t || '_hr', t);
    execute format('create trigger hr_audit_row after insert or update or delete on public.%I for each row execute function app_private.hr_audit_row()', t);
  end loop;
end $$;
create policy hr_shift_assignments_own on public.hr_shift_assignments for select to authenticated using (employee_id = public.hr_my_employee_id());
create policy hr_holiday_swaps_own on public.hr_holiday_swaps for select to authenticated using (employee_id = public.hr_my_employee_id());
create policy hr_leave_years_own on public.hr_leave_years for select to authenticated using (employee_id = public.hr_my_employee_id());
create policy hr_season_hours_read on public.hr_season_hours for select to authenticated using (app_private.is_active_member());

-- تغيير مواعيد موظف أو أكتر من يوم معين. p_to مكتوب = مؤقت وبيرجع لمواعيده بعدها؛ فاضي = على طول، واللي قبل p_from بيفضل زي ما كان.
-- p_row: {shift_id, custom_start, custom_end, custom_grace, custom_work_days, custom_past_midnight}
create function public.hr_set_schedule(p_employees uuid[], p_from date, p_to date, p_row jsonb) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare e public.hr_employees; r public.hr_shift_assignments; v_from date;
begin
  if not app_private.hr_is_manager() then raise exception 'مش مسموح' using errcode = '42501'; end if;
  if p_from is null then raise exception 'اختار من يوم إيه'; end if;
  if p_to < p_from then raise exception 'تاريخ النهاية قبل البداية'; end if;
  r := jsonb_populate_record(null::public.hr_shift_assignments, p_row);
  r.custom_past_midnight := coalesce(r.custom_past_midnight, false);
  r.custom_work_days := nullif(r.custom_work_days, '{}');
  for e in select * from public.hr_employees where id = any (p_employees) for update loop
    if p_to is not null then
      insert into public.hr_shift_assignments (employee_id, from_date, to_date, shift_id, custom_start, custom_end, custom_grace, custom_work_days, custom_past_midnight, created_by)
      values (e.id, p_from, p_to, r.shift_id, r.custom_start, r.custom_end, r.custom_grace, r.custom_work_days, r.custom_past_midnight, auth.uid());
      continue;
    end if;
    -- المواعيد القديمة تتحفظ لحد اليوم اللي قبل التغيير
    delete from public.hr_shift_assignments where employee_id = e.id and is_history and from_date >= p_from;
    update public.hr_shift_assignments set to_date = p_from - 1 where employee_id = e.id and is_history and to_date >= p_from;
    select coalesce(max(to_date) + 1, date '2000-01-01') into v_from from public.hr_shift_assignments where employee_id = e.id and is_history;
    if v_from < p_from then
      insert into public.hr_shift_assignments (employee_id, from_date, to_date, shift_id, custom_start, custom_end, custom_grace, custom_work_days, custom_past_midnight, is_history, created_by)
      values (e.id, v_from, p_from - 1, e.shift_id, e.custom_start, e.custom_end, e.custom_grace, e.custom_work_days, e.custom_past_midnight, true, auth.uid());
    end if;
    update public.hr_employees set shift_id = r.shift_id, custom_start = r.custom_start, custom_end = r.custom_end, custom_grace = r.custom_grace,
           custom_work_days = r.custom_work_days, custom_past_midnight = r.custom_past_midnight where id = e.id;
  end loop;
end $$;
revoke all on function public.hr_set_schedule(uuid[], date, date, jsonb) from public, anon;
grant execute on function public.hr_set_schedule(uuid[], date, date, jsonb) to authenticated;

-- ---------- مواعيد موظف في يوم (نفس حساب engine.js scheduleOn) ----------
create function app_private.hr_schedule(p_emp uuid, p_day date)
returns table (start_time time, end_time time, grace int, work_days int[], night_cut time, given boolean)
language plpgsql stable security definer set search_path = '' as $$
declare e public.hr_employees; a public.hr_shift_assignments; s public.hr_shifts; st public.hr_settings; h jsonb; v_shift uuid;
        c_start time; c_end time; c_grace int; c_days int[]; v_night boolean;
begin
  select * into e from public.hr_employees where id = p_emp;
  if not found then return; end if;
  select * into st from public.hr_settings where id = 1;
  select * into a from public.hr_shift_assignments x
   where x.employee_id = p_emp and p_day between x.from_date and x.to_date order by x.is_history, x.from_date desc, x.created_at desc limit 1;
  if found then
    v_shift := a.shift_id; c_start := a.custom_start; c_end := a.custom_end; c_grace := a.custom_grace; c_days := a.custom_work_days; v_night := a.custom_past_midnight;
  else
    v_shift := e.shift_id; c_start := e.custom_start; c_end := e.custom_end; c_grace := e.custom_grace; c_days := e.custom_work_days; v_night := e.custom_past_midnight;
  end if;
  select * into s from public.hr_shifts where id = v_shift;
  given := v_shift is not null or c_start is not null or c_end is not null or coalesce(cardinality(c_days), 0) > 0;
  start_time := coalesce(c_start, s.start_time, time '09:00');
  end_time := coalesce(c_end, s.end_time, time '17:00');
  grace := coalesce(c_grace, s.grace_minutes, 15);
  work_days := coalesce(nullif(c_days, '{}'), nullif(s.work_days, '{}'),
                        array(select x from unnest(array[0, 1, 2, 3, 4, 5, 6]) x where not x = any (coalesce(st.weekend_days, '{5}'))));
  -- مواعيد مؤقتة (رمضان): سطر الوردية (لو مالوش مواعيد خاصة)، وإلا السطر العام
  select y.v into h from public.hr_season_hours z, jsonb_array_elements(z.hours) y(v)
   where p_day between z.from_date and z.to_date
     and (nullif(y.v->>'shift_id', '') is null or (c_start is null and c_end is null and (y.v->>'shift_id')::uuid = v_shift))
     and nullif(y.v->>'start', '') is not null and nullif(y.v->>'end', '') is not null
   order by z.from_date desc, z.created_at desc, (nullif(y.v->>'shift_id', '') is null) limit 1;
  if h is not null then start_time := (h->>'start')::time; end_time := (h->>'end')::time; end if;
  -- آخر بصمة بعد نص الليل بتتحسب على اليوم ده
  if end_time <= start_time then
    night_cut := greatest(coalesce(nullif(st.rules->'night'->>'until', '')::time, time '02:00'), end_time + interval '2 hours');
  elsif coalesce(s.past_midnight, false) or coalesce(v_night, false) then
    night_cut := coalesce(nullif(st.rules->'night'->>'until', '')::time, time '02:00');
  end if;
  return next;
end $$;
revoke all on function app_private.hr_schedule(uuid, date) from public, anon, authenticated;

-- أول وآخر بصمة لليوم: بعد نص الليل لحد night_cut تبع اليوم اللي قبله
create function app_private.hr_day_times(p_emp uuid, p_day date)
returns table (first timestamp, last timestamp)
language sql stable security definer set search_path = '' as $$
  select min(p.punched_at), max(p.punched_at)
    from public.hr_employees e
    cross join lateral (select (select night_cut from app_private.hr_schedule(e.id, p_day - 1)) prev, (select night_cut from app_private.hr_schedule(e.id, p_day)) own) c
    join public.hr_punches p on p.device_user_id = coalesce(nullif(btrim(e.device_user_id), ''), e.code)
                            and (e.device_sn is null or p.device_sn = e.device_sn)
   where e.id = p_emp
     and p.punched_at >= p_day and p.punched_at < p_day + 2
     and (c.prev is null or date_trunc('minute', p.punched_at) > p_day + c.prev)
     and (p.punched_at < p_day + 1 or (c.own is not null and date_trunc('minute', p.punched_at) <= p_day + 1 + c.own))
$$;
revoke all on function app_private.hr_day_times(uuid, date) from public, anon, authenticated;

-- إجازة رسمية للموظف ده في اليوم ده؟ (بعد حساب البدل)
create function app_private.hr_is_holiday(p_emp uuid, p_day date)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.hr_holiday_swaps s where s.employee_id = p_emp and s.taken_on = p_day)
      or (exists (select 1 from public.hr_holidays h where h.day = p_day)
          and not exists (select 1 from public.hr_holiday_swaps s where s.employee_id = p_emp and s.holiday_day = p_day))
$$;
revoke all on function app_private.hr_is_holiday(uuid, date) from public, anon, authenticated;

-- ---------- رقيب والـ KPI على نفس المواعيد ----------
create or replace function app_private.monitor_hr_schedule(p_employee bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('work_days', to_jsonb(s.work_days), 'work_start', to_char(s.start_time, 'HH24:MI'), 'work_end', to_char(s.end_time, 'HH24:MI'))
    from monitor.employees e
    join public.hr_employees h on h.profile_id = e.profile_id
    cross join lateral app_private.hr_schedule(h.id, (now() at time zone 'Africa/Cairo')::date) s
   where e.id = p_employee and h.active and s.given and s.start_time < s.end_time
$$;

create or replace function app_private.monitor_punch(p_employee bigint, p_day date)
returns jsonb language sql stable security definer set search_path = '' as $$
  select case when x.first is not null then jsonb_build_object(
           'in', to_char(x.first, 'HH24:MI'),
           'out', case when x.last - x.first >= interval '30 minutes' then to_char(x.last, 'HH24:MI') end) end
    from monitor.employees e
    join public.hr_employees h on h.profile_id = e.profile_id
    cross join lateral app_private.hr_day_times(h.id, p_day) x
   where e.id = p_employee
$$;

create or replace function app_private.team_attendance(p uuid, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare e public.hr_employees; k jsonb := app_private.team_kpi_opts(); sc record; d date; v_pin text; v_first timestamp; v_since date; v_start timestamp;
        n_work int := 0; n_abs int := 0; n_late int := 0; v_to date := least(p_to, app_private.cairo_today() - 1);
begin
  select * into e from public.hr_employees where profile_id = p and active;
  if not found then return null; end if;
  v_pin := coalesce(nullif(btrim(e.device_user_id), ''), e.code);
  -- attendance counts from the person's first fingerprint: someone who never punches (no device) is not "absent"
  select min(pu.punched_at)::date into v_since from public.hr_punches pu
   where pu.device_user_id = v_pin and (e.device_sn is null or pu.device_sn = e.device_sn);
  if v_since is null then return null; end if;
  for d in select g::date from generate_series(greatest(p_from, coalesce(e.hire_date, p_from), v_since), v_to, interval '1 day') g loop
    select * into sc from app_private.hr_schedule(e.id, d);
    continue when app_private.hr_is_holiday(e.id, d);
    continue when not extract(dow from d)::int = any (sc.work_days);
    continue when exists (select 1 from public.hr_requests r where r.employee_id = e.id and r.status = 'approved'
                            and r.type not in ('late', 'early', 'half') and d between r.start_date and r.end_date);
    continue when exists (select 1 from public.hr_exceptions x where x.employee_id = e.id and x.day = d);
    n_work := n_work + 1;
    select t.first into v_first from app_private.hr_day_times(e.id, d) t;
    v_start := d + sc.start_time;
    if v_first is null then
      n_abs := n_abs + 1;
    elsif v_first < d + 1 and v_first > v_start + make_interval(mins => sc.grace + 1) - interval '1 second'   -- بصمة بعد نص الليل بس = نسي يبصم حضور، مش تأخير
          and not exists (select 1 from public.hr_requests r where r.employee_id = e.id and r.status = 'approved'
                            and (r.type = 'late' or (r.type = 'half' and r.half = 'first')) and d between r.start_date and r.end_date) then
      n_late := n_late + 1;
    end if;
  end loop;
  return jsonb_build_object('work_days', n_work, 'absent', n_abs, 'late', n_late,
    'score', case when n_work = 0 then null
                  else greatest(0, 100 - n_abs * coalesce((k->>'absence_penalty')::numeric, 10)
                                       - n_late * coalesce((k->>'late_penalty')::numeric, 3)) end);
end $$;

-- ---------- رصيد السنة: اختيار الموظف، واعتماد الـ HR ----------
insert into public.notify_types (code, label, audience, timing, email, locked, params, sort) values
  ('hr_attendance_day',  'مين اتأخر ومين ماجاش',          'manager',  'instant', false, false, '{}', 54),
  ('hr_punch_in',        'افتكر تبصم حضور',               'employee', 'instant', false, false, '{}', 55),
  ('hr_punch_out',       'افتكر تبصم انصراف',             'employee', 'instant', false, false, '{}', 56),
  ('hr_leave_choice',    'اختيار رصيد السنة (ترحيل/فلوس)', 'manager',  'instant', false, false, '{}', 57)
on conflict (code) do nothing;

create function public.hr_leave_year_choose(p_year int, p_choice text) returns void
language plpgsql volatile security definer set search_path = public, app_private as $$
declare e public.hr_employees; m uuid;
begin
  if p_choice not in ('carry', 'cash') then raise exception 'اختيار مش معروف'; end if;
  if p_year <> extract(year from (now() at time zone 'Africa/Cairo'))::int - 1 then raise exception 'الاختيار لرصيد السنة اللي فاتت بس'; end if;
  select * into e from public.hr_employees where profile_id = auth.uid() and active;
  if not found then raise exception 'حسابك مش مربوط بموظف'; end if;
  if exists (select 1 from public.hr_leave_years where employee_id = e.id and year = p_year and status = 'approved') then
    raise exception 'رصيد السنة دي اتقفل خلاص، كلم شؤون الموظفين';
  end if;
  insert into public.hr_leave_years (employee_id, year, choice, chosen_at) values (e.id, p_year, p_choice, now())
  on conflict (employee_id, year) do update set choice = excluded.choice, chosen_at = now();
  for m in select * from app_private.hr_managers() loop
    if m is distinct from e.profile_id then
      perform app_private.notify_push(m, 'hr_leave_choice', 'hr_leave_year:' || e.id || ':' || p_year,
        e.full_name || ' اختار ' || case p_choice when 'carry' then 'يرحّل رصيد ' else 'ياخد فلوس بدل رصيد ' end || p_year, null, 'hr/leave-year', '{}');
    end if;
  end loop;
end $$;
revoke all on function public.hr_leave_year_choose(int, text) from public, anon;
grant execute on function public.hr_leave_year_choose(int, text) to authenticated;

-- الـ HR يعتمد: أيام تترحل، وأيام بفلوس (بتنزل مكافأة في شهر المرتب اللي يختاره)
create function public.hr_leave_year_decide(p_employee uuid, p_year int, p_remaining numeric, p_carry numeric, p_cash_days numeric, p_amount numeric, p_period text, p_note text default null)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_adj uuid;
begin
  if not app_private.hr_is_manager() then raise exception 'مش مسموح' using errcode = '42501'; end if;
  if least(p_remaining, p_carry, p_cash_days, p_amount) < 0 then raise exception 'مفيش أرقام بالسالب'; end if;
  if p_carry + p_cash_days > p_remaining then raise exception 'الأيام اللي هتترحل والفلوس أكتر من الرصيد'; end if;
  if exists (select 1 from public.hr_leave_years where employee_id = p_employee and year = p_year and status = 'approved') then
    raise exception 'رصيد السنة دي معتمد. الغي الاعتماد الأول لو عاوز تغيّره';
  end if;
  if p_amount > 0 then
    if coalesce(p_period, '') !~ '^\d{4}-\d{2}$' then raise exception 'اختار شهر المرتب'; end if;
    if exists (select 1 from public.hr_payroll_runs where period_key = p_period and status = 'approved') then raise exception 'مرتب الشهر ده اتعتمد، اختار الشهر اللي بعده'; end if;
    insert into public.hr_adjustments (employee_id, period_key, kind, amount, days, note, created_by)
    values (p_employee, p_period, 'bonus', p_amount, 0, 'بدل إجازات ' || p_year || ' (' || trim_scale(p_cash_days) || ' يوم)', auth.uid()) returning id into v_adj;
  end if;
  insert into public.hr_leave_years (employee_id, year, status, remaining, carry_days, cash_days, cash_amount, period_key, adjustment_id, decided_by, decided_at, note)
  values (p_employee, p_year, 'approved', p_remaining, p_carry, p_cash_days, p_amount, case when p_amount > 0 then p_period end, v_adj, auth.uid(), now(), p_note)
  on conflict (employee_id, year) do update set status = 'approved', remaining = excluded.remaining, carry_days = excluded.carry_days, cash_days = excluded.cash_days,
     cash_amount = excluded.cash_amount, period_key = excluded.period_key, adjustment_id = excluded.adjustment_id, decided_by = excluded.decided_by, decided_at = excluded.decided_at, note = excluded.note;
  perform app_private.notify_resolve('hr_leave_year:' || p_employee || ':' || p_year);
end $$;
revoke all on function public.hr_leave_year_decide(uuid, int, numeric, numeric, numeric, numeric, text, text) from public, anon;
grant execute on function public.hr_leave_year_decide(uuid, int, numeric, numeric, numeric, numeric, text, text) to authenticated;

create function public.hr_leave_year_undo(p_employee uuid, p_year int) returns void
language plpgsql volatile security definer set search_path = public, app_private as $$
declare y public.hr_leave_years;
begin
  if not app_private.hr_is_manager() then raise exception 'مش مسموح' using errcode = '42501'; end if;
  select * into y from public.hr_leave_years where employee_id = p_employee and year = p_year for update;
  if not found or y.status <> 'approved' then return; end if;
  if y.adjustment_id is not null and exists (select 1 from public.hr_payroll_runs where period_key = y.period_key and status = 'approved') then
    raise exception 'الفلوس نزلت في مرتب شهر معتمد، مش هينفع تتلغي';
  end if;
  delete from public.hr_adjustments where id = y.adjustment_id;
  if y.choice is null then delete from public.hr_leave_years where employee_id = p_employee and year = p_year;
  else update public.hr_leave_years set status = 'chosen', carry_days = 0, cash_days = 0, cash_amount = 0, period_key = null, adjustment_id = null, decided_by = null, decided_at = null
        where employee_id = p_employee and year = p_year; end if;
end $$;
revoke all on function public.hr_leave_year_undo(uuid, int) from public, anon;
grant execute on function public.hr_leave_year_undo(uuid, int) to authenticated;

-- ---------- تنبيهات الحضور ----------
create table app_private.hr_tick_state (id int primary key default 1 check (id = 1), last_at timestamptz not null default '-infinity');
insert into app_private.hr_tick_state default values;
revoke all on app_private.hr_tick_state from public, anon, authenticated;

create function app_private.hr_attendance_scan(p_now timestamptz default now()) returns void
language plpgsql volatile security definer set search_path = public, app_private as $$
declare a jsonb := coalesce((select rules->'alerts' from public.hr_settings where id = 1), '{}');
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
revoke all on function app_private.hr_attendance_scan(timestamptz) from public, anon, authenticated;

-- السيرفر بيناديها مع كل اتصال من جهاز بصمة، وهي بتشتغل مرة كل 4 دقايق بالكتير
create function public.hr_attendance_tick() returns boolean
language plpgsql volatile security definer set search_path = public, app_private as $$
begin
  perform 1 from app_private.hr_tick_state where last_at < now() - interval '4 minutes' for update skip locked;
  if not found then return false; end if;
  update app_private.hr_tick_state set last_at = now();
  perform app_private.hr_attendance_scan(now());
  return true;
end $$;
revoke all on function public.hr_attendance_tick() from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then grant execute on function public.hr_attendance_tick() to service_role; end if;
end $$;
