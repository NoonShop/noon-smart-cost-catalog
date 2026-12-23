-- =====================================================================
-- 0122: شؤون الموظفين
--   * صرف المرتبات: مين اتصرف له، إمتى، وبإيه (كاش / InstaPay / تحويل)، وإشعار للموظف.
--   * اعتراض الموظف على يوم (نسي يبصم، خصم مش مظبوط)، والـ HR يوافق أو يرفض.
--   * إعلانات للكل أو لفريق، ومين قراها.
--   * العهد: عهدة كل موظف، ومفيش تسوية قبل ما ترجع.
--   * الموظف الجديد: قايمة خطوات وفترة الاختبار.
--   * التوظيف: المتقدمين والمقابلات.
-- =====================================================================

insert into public.notify_types (code, label, audience, timing, email, locked, params, sort) values
  ('hr_paid',           'مرتبك اتصرف',                   'employee', 'instant', false, false, '{}', 58),
  ('hr_appeal_new',     'اعتراض جديد على يوم',           'manager',  'instant', false, false, '{}', 59),
  ('hr_appeal_decided', 'الرد على اعتراضك',              'employee', 'instant', false, false, '{}', 60),
  ('hr_announcement',   'إعلان من الإدارة',              'employee', 'instant', false, false, '{}', 61)
on conflict (code) do nothing;

-- ---------- صرف المرتبات ----------
create table public.hr_salary_payments (
  id uuid primary key default gen_random_uuid(),
  period_key text not null references public.hr_payroll_runs(period_key) on delete restrict,   -- شهر اتصرف منه حاجة مايتفتحش
  employee_id uuid not null references public.hr_employees(id) on delete cascade,
  amount numeric not null,
  method text not null check (method in ('cash', 'instapay', 'transfer')),
  paid_on date not null,
  note text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  unique (period_key, employee_id)
);
alter table public.hr_salary_payments enable row level security;
revoke all on public.hr_salary_payments from anon, authenticated;
grant select on public.hr_salary_payments to authenticated;
create policy hr_salary_payments_read on public.hr_salary_payments for select to authenticated
  using (app_private.hr_can_payroll() or employee_id = public.hr_my_employee_id());

-- المبلغ من الشهر المعتمد نفسه، مش من الشاشة
create function public.hr_mark_paid(p_period text, p_employees uuid[], p_method text, p_paid_on date, p_note text default null)
returns int language plpgsql volatile security definer set search_path = public, app_private as $$
declare l jsonb; p uuid; n int := 0; v_amount numeric; v_emp uuid;
begin
  if not app_private.hr_can_payroll() then raise exception 'مش مسموح' using errcode = '42501'; end if;
  if p_method not in ('cash', 'instapay', 'transfer') then raise exception 'اختار طريقة الصرف'; end if;
  if p_paid_on is null or p_paid_on > (now() at time zone 'Africa/Cairo')::date then raise exception 'تاريخ الصرف مش مظبوط'; end if;
  if not exists (select 1 from public.hr_payroll_runs where period_key = p_period and status = 'approved') then raise exception 'اعتمد الشهر الأول'; end if;
  for l in select x from public.hr_payroll_runs r, jsonb_array_elements(r.data->'lines') x
            where r.period_key = p_period and (x->>'employee_id')::uuid = any (p_employees) loop
    v_emp := (l->>'employee_id')::uuid; v_amount := round(coalesce((l->>'net')::numeric, 0), 2);
    insert into public.hr_salary_payments (period_key, employee_id, amount, method, paid_on, note, created_by)
    values (p_period, v_emp, v_amount, p_method, p_paid_on, nullif(btrim(p_note), ''), auth.uid())
    on conflict (period_key, employee_id) do nothing;
    continue when not found;
    n := n + 1;
    select profile_id into p from public.hr_employees where id = v_emp;
    perform app_private.notify_push(p, 'hr_paid', 'hr_paid:' || p_period, '💵 مرتبك اتصرف',
      to_char(v_amount, 'FM999,999,990') || ' ج.م ' || case p_method when 'cash' then 'كاش' when 'instapay' then 'على InstaPay' else 'تحويل بنكي' end || ' يوم ' || to_char(p_paid_on, 'DD/MM'),
      'hr/my-pay', jsonb_build_object('period', p_period));
  end loop;
  return n;
end $$;
revoke all on function public.hr_mark_paid(text, uuid[], text, date, text) from public, anon;
grant execute on function public.hr_mark_paid(text, uuid[], text, date, text) to authenticated;

create function public.hr_unmark_paid(p_period text, p_employee uuid) returns void
language plpgsql volatile security definer set search_path = public, app_private as $$
begin
  if not app_private.hr_can_payroll() then raise exception 'مش مسموح' using errcode = '42501'; end if;
  delete from public.hr_salary_payments where period_key = p_period and employee_id = p_employee;
  update public.notifications n set resolved_at = now() from public.hr_employees e
   where e.id = p_employee and n.user_id = e.profile_id and n.key = 'hr_paid:' || p_period and n.resolved_at is null;
end $$;
revoke all on function public.hr_unmark_paid(text, uuid) from public, anon;
grant execute on function public.hr_unmark_paid(text, uuid) to authenticated;

-- ---------- اعتراض على يوم ----------
create table public.hr_appeals (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.hr_employees(id) on delete cascade,
  day date not null,
  reason text not null check (length(btrim(reason)) between 2 and 500),
  time_in time,                                  -- لو نسي يبصم: الوقت اللي بيقول عليه
  time_out time,
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected')),
  action text check (action in ('exception', 'punch')),
  decision_note text,
  decided_by uuid references public.profiles(id) on delete set null,
  decided_by_name text,
  decided_at timestamptz,
  created_at timestamptz not null default now()
);
create unique index hr_appeals_open on public.hr_appeals (employee_id, day) where status = 'pending';
alter table public.hr_appeals enable row level security;
revoke all on public.hr_appeals from anon, authenticated;
grant select on public.hr_appeals to authenticated;
create policy hr_appeals_read on public.hr_appeals for select to authenticated
  using (app_private.hr_is_manager() or employee_id = public.hr_my_employee_id());

create function app_private.hr_period_key(p_day date) returns text
language sql stable security definer set search_path = '' as $$
  select to_char(case when s.payroll_start_day > 1 and extract(day from p_day) >= s.payroll_start_day
                      then date_trunc('month', p_day) + interval '1 month' else date_trunc('month', p_day) end, 'YYYY-MM')
    from public.hr_settings s where s.id = 1
$$;
revoke all on function app_private.hr_period_key(date) from public, anon, authenticated;

create function public.hr_appeal_add(p_day date, p_reason text, p_in time default null, p_out time default null) returns uuid
language plpgsql volatile security definer set search_path = public, app_private as $$
declare e public.hr_employees; v uuid; m uuid; v_today date := (now() at time zone 'Africa/Cairo')::date;
begin
  select * into e from public.hr_employees where profile_id = auth.uid() and active;
  if not found then raise exception 'حسابك مش مربوط بموظف'; end if;
  if p_day > v_today or p_day < v_today - 62 then raise exception 'الاعتراض على أيام آخر شهرين بس'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 2 then raise exception 'اكتب السبب'; end if;
  if exists (select 1 from public.hr_payroll_runs where period_key = app_private.hr_period_key(p_day) and status = 'approved') then
    raise exception 'مرتب الشهر ده اتعتمد خلاص، كلم شؤون الموظفين'; end if;
  if exists (select 1 from public.hr_appeals where employee_id = e.id and day = p_day and status = 'pending') then
    raise exception 'اعتراضك على اليوم ده وصل ومستني الرد'; end if;
  insert into public.hr_appeals (employee_id, day, reason, time_in, time_out) values (e.id, p_day, btrim(p_reason), p_in, p_out) returning id into v;
  for m in select * from app_private.hr_managers() loop
    if m is distinct from e.profile_id then
      perform app_private.notify_push(m, 'hr_appeal_new', 'hr_appeal:' || v, e.full_name || ' معترض على يوم ' || to_char(p_day, 'DD/MM'), btrim(p_reason), 'hr/requests?v=appeals', '{}');
    end if;
  end loop;
  return v;
end $$;
revoke all on function public.hr_appeal_add(date, text, time, time) from public, anon;
grant execute on function public.hr_appeal_add(date, text, time, time) to authenticated;

-- الموافقة بتعمل الحاجة نفسها: استثناء لليوم، أو البصمة الناقصة
create function public.hr_appeal_decide(p_id uuid, p_action text, p_note text default null, p_in time default null, p_out time default null) returns void
language plpgsql volatile security definer set search_path = public, app_private as $$
declare a public.hr_appeals; e public.hr_employees; v_cut time;
begin
  if not app_private.hr_is_manager() then raise exception 'مش مسموح' using errcode = '42501'; end if;
  if p_action not in ('exception', 'punch', 'reject') then raise exception 'قرار مش معروف'; end if;
  select * into a from public.hr_appeals where id = p_id for update;
  if not found then raise exception 'الاعتراض مش موجود'; end if;
  if a.status <> 'pending' then raise exception 'اتردّ على الاعتراض ده خلاص'; end if;
  select * into e from public.hr_employees where id = a.employee_id;
  if p_action <> 'reject' and exists (select 1 from public.hr_payroll_runs where period_key = app_private.hr_period_key(a.day) and status = 'approved') then
    raise exception 'مرتب الشهر ده معتمد. افتح الشهر الأول'; end if;
  if p_action = 'exception' then
    insert into public.hr_exceptions (employee_id, day, reason, waive_deduction, waive_balance, note, created_by)
    values (a.employee_id, a.day, left('اعتراض: ' || a.reason, 200), true, true, nullif(btrim(p_note), ''), auth.uid())
    on conflict (employee_id, day) do update set reason = excluded.reason, waive_deduction = true, waive_balance = true, note = excluded.note, created_by = excluded.created_by;
  elsif p_action = 'punch' then
    if p_in is null and p_out is null then raise exception 'اكتب وقت الحضور أو الانصراف'; end if;
    select night_cut into v_cut from app_private.hr_schedule(e.id, a.day);
    insert into public.hr_punches (device_sn, device_user_id, punched_at, source, created_by, note)
    select coalesce(e.device_sn, ''), coalesce(nullif(btrim(e.device_user_id), ''), e.code), t, 'manual', auth.uid(), 'اعتراض: ' || left(a.reason, 150)
      from unnest(array[a.day + p_in, a.day + p_out + case when v_cut is not null and p_out <= v_cut then interval '1 day' else interval '0' end]) t where t is not null
    on conflict do nothing;
  end if;
  update public.hr_appeals set status = case p_action when 'reject' then 'rejected' else 'approved' end, action = case when p_action <> 'reject' then p_action end,
         decision_note = nullif(btrim(p_note), ''), decided_by = auth.uid(), decided_at = now(),
         decided_by_name = coalesce((select full_name from public.hr_employees where profile_id = auth.uid()), (select full_name from public.profiles where id = auth.uid()))
   where id = p_id;
  perform app_private.notify_resolve('hr_appeal:' || p_id);
  perform app_private.notify_push(e.profile_id, 'hr_appeal_decided', 'hr_appeal_done:' || p_id,
    case p_action when 'reject' then '❌ اترفض اعتراضك على يوم ' else '✅ اتقبل اعتراضك على يوم ' end || to_char(a.day, 'DD/MM'),
    coalesce(nullif(btrim(p_note), ''), case p_action when 'exception' then 'اليوم اتعمله استثناء ومش هيتخصم' when 'punch' then 'اتضافت البصمة الناقصة' else a.reason end),
    'hr/my-attendance', jsonb_build_object('day', a.day));
end $$;
revoke all on function public.hr_appeal_decide(uuid, text, text, time, time) from public, anon;
grant execute on function public.hr_appeal_decide(uuid, text, text, time, time) to authenticated;

-- ---------- الإعلانات ----------
create table public.hr_announcements (
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(btrim(title)) between 2 and 150),
  body text not null default '' check (length(body) <= 4000),
  team_id bigint references public.hr_teams(id) on delete cascade,      -- فاضي = لكل الموظفين
  active boolean not null default true,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now()
);
create table public.hr_announcement_reads (
  announcement_id uuid not null references public.hr_announcements(id) on delete cascade,
  employee_id uuid not null references public.hr_employees(id) on delete cascade,
  read_at timestamptz not null default now(),
  primary key (announcement_id, employee_id)
);
alter table public.hr_announcements enable row level security;
alter table public.hr_announcement_reads enable row level security;
revoke all on public.hr_announcements, public.hr_announcement_reads from anon, authenticated;
grant select, insert, update, delete on public.hr_announcements to authenticated;
grant select on public.hr_announcement_reads to authenticated;
create policy hr_announcements_hr on public.hr_announcements for all to authenticated using (app_private.hr_is_manager()) with check (app_private.hr_is_manager());
create policy hr_announcements_mine on public.hr_announcements for select to authenticated
  using (active and exists (select 1 from public.hr_employees e where e.id = public.hr_my_employee_id() and (hr_announcements.team_id is null or e.team_id = hr_announcements.team_id)));
create policy hr_announcement_reads_read on public.hr_announcement_reads for select to authenticated
  using (app_private.hr_is_manager() or employee_id = public.hr_my_employee_id());

create function app_private.hr_announcement_notify() returns trigger
language plpgsql security definer set search_path = public, app_private as $$
declare p uuid;
begin
  if tg_op = 'INSERT' and new.active then
    for p in select profile_id from public.hr_employees where active and profile_id is not null and profile_id is distinct from new.created_by
                and (new.team_id is null or team_id = new.team_id) loop
      perform app_private.notify_push(p, 'hr_announcement', 'hr_ann:' || new.id, '📢 ' || new.title, left(new.body, 300), 'hr/me', jsonb_build_object('announcement', new.id));
    end loop;
  elsif tg_op = 'DELETE' or (tg_op = 'UPDATE' and not new.active and old.active) then
    perform app_private.notify_resolve('hr_ann:' || old.id);
  end if;
  return null;
end $$;
create trigger hr_announcement_notify after insert or update or delete on public.hr_announcements for each row execute function app_private.hr_announcement_notify();

create function public.hr_announcement_read(p_id uuid) returns void
language plpgsql volatile security definer set search_path = public as $$
declare v uuid := public.hr_my_employee_id();
begin
  if v is null then raise exception 'حسابك مش مربوط بموظف'; end if;
  insert into public.hr_announcement_reads (announcement_id, employee_id)
  select a.id, v from public.hr_announcements a join public.hr_employees e on e.id = v where a.id = p_id and a.active and (a.team_id is null or a.team_id = e.team_id)
  on conflict do nothing;
  update public.notifications set resolved_at = now() where user_id = auth.uid() and key = 'hr_ann:' || p_id and resolved_at is null;
end $$;
revoke all on function public.hr_announcement_read(uuid) from public, anon;
grant execute on function public.hr_announcement_read(uuid) to authenticated;

-- ---------- العهد ----------
create table public.hr_assets (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.hr_employees(id) on delete cascade,
  name text not null check (length(btrim(name)) between 1 and 200),
  serial text,
  value numeric check (value >= 0),
  given_on date not null default ((now() at time zone 'Africa/Cairo')::date),
  note text,
  returned_on date,
  outcome text check (outcome in ('returned', 'lost')),       -- رجعت، أو ضاعت/تلفت
  return_note text,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  check ((returned_on is null) = (outcome is null))
);
create index hr_assets_emp on public.hr_assets (employee_id);

create function app_private.hr_settlement_assets() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v text;
begin
  select string_agg(name, '، ') into v from public.hr_assets where employee_id = new.employee_id and returned_on is null;
  if v is not null then raise exception 'لسه عليه عهدة: %. سجّل إنها رجعت الأول', v; end if;
  return new;
end $$;
create trigger hr_settlement_assets before insert on public.hr_settlements for each row execute function app_private.hr_settlement_assets();

-- ---------- الموظف الجديد ----------
alter table public.hr_employees add column probation_end date;
alter table public.hr_employees add column probation_result text check (probation_result in ('passed', 'extended'));
alter table public.hr_settings add column onboarding_steps jsonb not null default
  '["استلم صورة البطاقة وشهادة الميلاد والمؤهل","مضى عقد العمل","اتعرف على الفريق ومكان شغله","اتشرحله القواعد والحضور والأذونات","نزّل تطبيق BeCare","اتدرب على شغله"]'::jsonb;
create table public.hr_onboarding (
  employee_id uuid not null references public.hr_employees(id) on delete cascade,
  step text not null,
  done_by uuid references public.profiles(id) on delete set null default auth.uid(),
  done_at timestamptz not null default now(),
  primary key (employee_id, step)
);

-- ---------- التوظيف ----------
create table public.hr_candidates (
  id uuid primary key default gen_random_uuid(),
  full_name text not null check (length(btrim(full_name)) between 2 and 150),
  job text not null default '',
  phone text,
  email text,
  source text,                                   -- جه منين: إعلان، ترشيح…
  expected_salary numeric check (expected_salary >= 0),
  stage text not null default 'new' check (stage in ('new', 'interview', 'offer', 'hired', 'rejected')),
  interview_at timestamp,                        -- بتوقيت القاهرة
  rating int check (rating between 1 and 5),
  note text,
  cv_path text,                                  -- في hr-attachments
  cv_name text,
  employee_id uuid references public.hr_employees(id) on delete set null,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now()
);

-- ---------- الصلاحيات والسجل ----------
do $$
declare t text;
begin
  foreach t in array array['hr_assets', 'hr_onboarding', 'hr_candidates'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon', t);
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
    execute format('create policy %I on public.%I for all to authenticated using (app_private.hr_is_manager()) with check (app_private.hr_is_manager())', t || '_hr', t);
  end loop;
  foreach t in array array['hr_salary_payments', 'hr_appeals', 'hr_announcements', 'hr_assets', 'hr_onboarding', 'hr_candidates'] loop
    execute format('create trigger hr_audit_row after insert or update or delete on public.%I for each row execute function app_private.hr_audit_row()', t);
  end loop;
end $$;
create policy hr_assets_own on public.hr_assets for select to authenticated using (employee_id = public.hr_my_employee_id());
