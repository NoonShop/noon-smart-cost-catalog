-- =====================================================================
-- 0090: شؤون الموظفين (HR) جوه الموقع
-- الحضور من أجهزة البصمة، والإجازات والأذونات بالموافقة، والقواعد والاستثناءات، والمرتبات.
-- اتنقل من موقع hr-system المستقل. الجداول كلها hr_* في public وعليها RLS:
--   * اللي معاه صلاحية hr_manage (والأدمن) بيشوف ويعدّل كله.
--   * الموظف المربوط بحسابه (hr_employees.profile_id) بيشوف بياناته بس، ويقدّم طلبات ويلغيها وهي لسه مستنية.
-- الحسابات نفسها هي حسابات الموقع (profiles): الموظف = سجل hr_employees، وممكن يتربط بحساب أو لأ.
-- =====================================================================

-- ---------- الصلاحيات الجديدة ----------
create or replace function app_private.all_permissions()
returns text[] language sql immutable set search_path = '' as $$
  select array['import', 'sync_catalog', 'sync_product', 'edit_details',
               'edit_quantity_discount', 'manual_cost', 'noon_price', 'team_send', 'team_work', 'team_manage',
               'monitor_view_all', 'monitor_view_group', 'monitor_screenshots', 'monitor_alerts', 'monitor_manage',
               'hr_manage', 'hr_payroll']
$$;
revoke all on function app_private.all_permissions() from public, anon;
grant execute on function app_private.all_permissions() to service_role, authenticated;

create or replace function app_private.permission_label(p_permission text)
returns text language sql immutable set search_path = '' as $$
  select case p_permission
    when 'import'                 then 'استيراد كتالوج Noon'
    when 'sync_catalog'           then 'مزامنة الكتالوج كله من Odoo'
    when 'sync_product'           then 'مزامنة منتج واحد'
    when 'edit_details'           then 'تعديل بيانات المنتج'
    when 'edit_quantity_discount' then 'تعديل عدد القطع والخصم'
    when 'manual_cost'            then 'التكلفة اليدوية'
    when 'noon_price'             then 'تعديل سعر Noon'
    when 'team_send'              then 'يبعت مهام للفريق'
    when 'team_work'              then 'يستلم مهام ويشتغل عليها'
    when 'team_manage'            then 'يتابع ويدير كل مهام الفريق'
    when 'monitor_view_all'       then 'يشوف متابعة أجهزة كل الموظفين'
    when 'monitor_view_group'     then 'يشوف متابعة موظفين أقسامه بس'
    when 'monitor_screenshots'    then 'يشوف لقطات الشاشة'
    when 'monitor_alerts'         then 'يراجع تنبيهات التلاعب'
    when 'monitor_manage'         then 'يدير الأجهزة والسياسات والتحديثات'
    when 'hr_manage'              then 'شؤون الموظفين: الحضور والطلبات والقواعد'
    when 'hr_payroll'             then 'شؤون الموظفين: المرتبات'
    else p_permission
  end
$$;
revoke all on function app_private.permission_label(text) from public, anon, authenticated;
-- nobody gets an hr_* permission by default: the admin gives it

create or replace function app_private.hr_is_manager()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles p where p.id = auth.uid() and p.active
                 and (p.role = 'admin' or (p.role = 'editor' and 'hr_manage' = any (p.permissions))))
$$;
create or replace function app_private.hr_can_payroll()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.profiles p where p.id = auth.uid() and p.active
                 and (p.role = 'admin' or (p.role = 'editor' and 'hr_payroll' = any (p.permissions))))
$$;
revoke all on function app_private.hr_is_manager() from public, anon;
revoke all on function app_private.hr_can_payroll() from public, anon;
grant execute on function app_private.hr_is_manager(), app_private.hr_can_payroll() to authenticated;
grant usage on schema app_private to authenticated;

-- ---------- الإعدادات (صف واحد) ----------
create table public.hr_settings (
  id int primary key default 1 check (id = 1),
  company_name text not null default 'شوب',
  payroll_start_day int not null default 28 check (payroll_start_day between 1 and 28),
  daily_divisor numeric not null default 30,
  weekend_days int[] not null default '{5}',          -- 0=الأحد ... 5=الجمعة 6=السبت
  rules jsonb not null default '{
    "absence": {"allowance_per_month": 2, "beyond_deduct_days": 1, "beyond_penalty_days": 1},
    "late": {"tiers": [{"up_to": 60, "days": 0.25}, {"up_to": 120, "days": 0.5}, {"up_to": 100000, "days": 1}], "warning_at": 5},
    "early": {"tiers": [{"up_to": 60, "days": 0.25}, {"up_to": 120, "days": 0.5}, {"up_to": 100000, "days": 1}]},
    "permission": {"per_month": 2, "max_minutes": 120, "over_limit_days": 0.25},
    "missing_punch_days": 0,
    "annual": {"default_days": 21, "min_notice_days": 0, "carry_over_max": 7},
    "sick_deducts": false,
    "unpaid_deduct_days": 1
  }'::jsonb,
  exception_reasons text[] not null default '{"حالة وفاة","مرضي بتقرير","مأمورية","زواج","عطل البصمة","ظرف طارئ"}',
  device_last_seen timestamptz,
  updated_at timestamptz default now()
);
insert into public.hr_settings (id) values (1);

create table public.hr_shifts (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  start_time time not null default '09:00',
  end_time time not null default '17:00',
  grace_minutes int not null default 15,
  work_days int[] not null default '{0,1,2,3,4,6}',     -- أيام الشغل (الجمعة إجازة)
  created_at timestamptz default now()
);
insert into public.hr_shifts (name, start_time, end_time, grace_minutes) values ('صباحي', '09:00', '17:00', 15);

-- ---------- توكن برنامج البصمة (بيتكتب من صفحة القواعد، والـ HR بس يشوفه) ----------
create table public.hr_device_config (
  id int primary key default 1 check (id = 1),
  token text check (token is null or length(token) >= 8),
  updated_at timestamptz default now()
);
insert into public.hr_device_config (id) values (1);

-- ---------- أجهزة البصمة ----------
create table public.hr_devices (
  serial text primary key,
  name text,
  last_seen timestamptz,
  created_at timestamptz default now()
);
create table public.hr_device_users (       -- الأسماء المسجلة على كل جهاز
  device_sn text not null,
  pin text not null,
  name text,
  updated_at timestamptz default now(),
  primary key (device_sn, pin)
);

-- ---------- الموظفين ----------
create table public.hr_employees (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid unique references public.profiles(id) on delete set null,   -- حسابه على الموقع (لو ليه)
  code text unique not null,
  full_name text not null,
  phone text unique,
  email text unique,
  department text,
  job_title text,
  shift_id uuid references public.hr_shifts(id) on delete set null,
  custom_start time,
  custom_end time,
  custom_grace int,
  custom_work_days int[],
  base_salary numeric not null default 0,
  annual_leave_days numeric,
  opening_leave_used numeric not null default 0,
  device_sn text,                          -- الجهاز اللي بيبصم عليه (نفس الرقم ممكن يتكرر على جهازين)
  device_user_id text,                     -- رقمه على جهاز البصمة (فاضي = الكود)
  hire_date date,
  active boolean not null default true,
  created_at timestamptz default now(),
  unique (device_sn, device_user_id)
);

-- ---------- البصمات ----------
create table public.hr_punches (
  id bigserial primary key,
  device_sn text not null default '',
  device_user_id text not null,
  punched_at timestamp not null,          -- بتوقيت القاهرة (توقيت الجهاز)
  source text not null default 'device' check (source in ('device','upload','manual')),
  note text,
  created_by uuid,
  created_at timestamptz default now(),
  unique (device_sn, device_user_id, punched_at)
);
create index hr_punches_time on public.hr_punches (punched_at);

-- ---------- الطلبات والاستثناءات والتسويات ----------
create table public.hr_requests (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.hr_employees(id) on delete cascade,
  type text not null check (type in ('annual','casual','sick','unpaid','late','early','mission')),
  start_date date not null,
  end_date date not null,
  at_time time,
  minutes int,
  reason text,
  attachment_url text,
  status text not null default 'pending' check (status in ('pending','approved','rejected','cancelled')),
  is_exception boolean not null default false,
  decided_by uuid references public.profiles(id) on delete set null,
  decided_at timestamptz,
  decision_note text,
  created_at timestamptz default now(),
  check (end_date >= start_date)
);
create table public.hr_exceptions (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.hr_employees(id) on delete cascade,
  day date not null,
  reason text not null,
  waive_deduction boolean not null default true,
  waive_balance boolean not null default true,
  note text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz default now(),
  unique (employee_id, day)
);
create table public.hr_adjustments (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.hr_employees(id) on delete cascade,
  period_key text not null,
  kind text not null check (kind in ('overtime','commission','bonus','penalty','deduction')),
  amount numeric not null default 0,
  days numeric not null default 0,
  note text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz default now()
);
create table public.hr_holidays (
  day date primary key,
  name text not null
);
create table public.hr_payroll_runs (
  period_key text primary key,
  status text not null default 'approved',
  approved_by uuid references public.profiles(id) on delete set null,
  approved_at timestamptz default now(),
  data jsonb not null
);
create table public.hr_audit_log (
  id bigserial primary key,
  actor uuid,
  action text not null,
  details jsonb,
  created_at timestamptz default now()
);

-- ---------- دوال للموقع ----------
create or replace function public.hr_my_employee_id() returns uuid
language sql stable security definer set search_path = '' as $$
  select id from public.hr_employees where profile_id = auth.uid() and active limit 1
$$;
revoke all on function public.hr_my_employee_id() from public, anon;
grant execute on function public.hr_my_employee_id() to authenticated;

-- أنا HR؟ وأقدر أشوف المرتبات؟ (للواجهة بس، والحماية الحقيقية في RLS)
create or replace function public.hr_access() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('manage', app_private.hr_is_manager(), 'payroll', app_private.hr_can_payroll(),
                            'employee_id', public.hr_my_employee_id())
$$;
revoke all on function public.hr_access() from public, anon;
grant execute on function public.hr_access() to authenticated;

-- الدخول بكود الموظف أو موبايله: بترجع إيميل حسابه بس
create or replace function public.hr_login_email(identifier text) returns text
language sql stable security definer set search_path = '' as $$
  select p.email from public.hr_employees e join public.profiles p on p.id = e.profile_id
   where e.active and p.active
     and (lower(e.code) = lower(btrim(identifier)) or e.phone = btrim(identifier))
   limit 1
$$;
revoke all on function public.hr_login_email(text) from public;
grant execute on function public.hr_login_email(text) to anon, authenticated;

-- مرتبات الموظف المعتمدة (من غير ما يشوف مرتبات غيره)
create or replace function public.hr_my_payslips() returns table(period_key text, approved_at timestamptz, line jsonb)
language sql stable security definer set search_path = '' as $$
  select r.period_key, r.approved_at, l
    from public.hr_payroll_runs r, jsonb_array_elements(r.data->'lines') l
   where l->>'employee_id' = (select id::text from public.hr_employees where profile_id = auth.uid())
   order by r.period_key desc
$$;
revoke all on function public.hr_my_payslips() from public, anon;
grant execute on function public.hr_my_payslips() to authenticated;

-- الحسابات اللي ممكن تتربط بموظف (للـ HR)
create or replace function public.hr_link_candidates() returns table(id uuid, full_name text, email text, linked boolean)
language sql stable security definer set search_path = '' as $$
  select p.id, p.full_name, p.email, exists (select 1 from public.hr_employees e where e.profile_id = p.id)
    from public.profiles p where app_private.hr_is_manager() order by p.full_name
$$;
revoke all on function public.hr_link_candidates() from public, anon;
grant execute on function public.hr_link_candidates() to authenticated;

-- ---------- RLS ----------
do $$
declare t text;
begin
  foreach t in array array['hr_settings','hr_device_config','hr_shifts','hr_devices','hr_device_users','hr_employees','hr_punches',
                           'hr_requests','hr_exceptions','hr_adjustments','hr_holidays','hr_payroll_runs','hr_audit_log'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon', t);
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
  end loop;
end $$;
grant usage on sequence public.hr_punches_id_seq, public.hr_audit_log_id_seq to authenticated;

-- الإعدادات والورديات والإجازات الرسمية: أي موظف مربوط يقراها، والـ HR بس يعدّل
create policy hr_settings_read on public.hr_settings for select to authenticated
  using (app_private.hr_is_manager() or public.hr_my_employee_id() is not null);
create policy hr_settings_write on public.hr_settings for update to authenticated
  using (app_private.hr_is_manager()) with check (app_private.hr_is_manager());
create policy hr_shifts_read on public.hr_shifts for select to authenticated
  using (app_private.hr_is_manager() or public.hr_my_employee_id() is not null);
create policy hr_shifts_write on public.hr_shifts for all to authenticated
  using (app_private.hr_is_manager()) with check (app_private.hr_is_manager());
create policy hr_holidays_read on public.hr_holidays for select to authenticated
  using (app_private.hr_is_manager() or public.hr_my_employee_id() is not null);
create policy hr_holidays_write on public.hr_holidays for all to authenticated
  using (app_private.hr_is_manager()) with check (app_private.hr_is_manager());

create policy hr_device_config_all on public.hr_device_config for all to authenticated
  using (app_private.hr_is_manager()) with check (app_private.hr_is_manager());

-- الأجهزة: HR بس
create policy hr_devices_all on public.hr_devices for all to authenticated
  using (app_private.hr_is_manager()) with check (app_private.hr_is_manager());
create policy hr_device_users_all on public.hr_device_users for all to authenticated
  using (app_private.hr_is_manager()) with check (app_private.hr_is_manager());

-- الموظفين: HR كله، والموظف نفسه بس (قراية)
create policy hr_employees_read on public.hr_employees for select to authenticated
  using (app_private.hr_is_manager() or profile_id = auth.uid());
create policy hr_employees_write on public.hr_employees for all to authenticated
  using (app_private.hr_is_manager()) with check (app_private.hr_is_manager());

-- البصمات: HR كله، والموظف بصماته بس
create policy hr_punches_read on public.hr_punches for select to authenticated using (
  app_private.hr_is_manager() or exists (
    select 1 from public.hr_employees e where e.profile_id = auth.uid()
       and coalesce(e.device_user_id, e.code) = hr_punches.device_user_id
       and (e.device_sn is null or e.device_sn = hr_punches.device_sn)));
create policy hr_punches_write on public.hr_punches for all to authenticated
  using (app_private.hr_is_manager()) with check (app_private.hr_is_manager());

-- الطلبات: الموظف يقدّم لنفسه (مستني) ويلغي اللي لسه مستني، والـ HR يقرر
create policy hr_requests_read on public.hr_requests for select to authenticated
  using (app_private.hr_is_manager() or employee_id = public.hr_my_employee_id());
create policy hr_requests_insert on public.hr_requests for insert to authenticated with check (
  app_private.hr_is_manager()
  or (employee_id = public.hr_my_employee_id() and status = 'pending' and decided_by is null and not is_exception));
create policy hr_requests_update on public.hr_requests for update to authenticated
  using (app_private.hr_is_manager() or (employee_id = public.hr_my_employee_id() and status = 'pending'))
  with check (app_private.hr_is_manager() or (employee_id = public.hr_my_employee_id() and status = 'cancelled'));
create policy hr_requests_delete on public.hr_requests for delete to authenticated using (app_private.hr_is_manager());

create policy hr_exceptions_read on public.hr_exceptions for select to authenticated
  using (app_private.hr_is_manager() or employee_id = public.hr_my_employee_id());
create policy hr_exceptions_write on public.hr_exceptions for all to authenticated
  using (app_private.hr_is_manager()) with check (app_private.hr_is_manager());

create policy hr_adjustments_read on public.hr_adjustments for select to authenticated
  using (app_private.hr_is_manager() or employee_id = public.hr_my_employee_id());
create policy hr_adjustments_write on public.hr_adjustments for all to authenticated
  using (app_private.hr_is_manager()) with check (app_private.hr_is_manager());

-- المرتبات المعتمدة: اللي معاه صلاحية المرتبات (والموظف بيقرا مرتبه من hr_my_payslips)
create policy hr_payroll_read on public.hr_payroll_runs for select to authenticated using (app_private.hr_can_payroll());
create policy hr_payroll_write on public.hr_payroll_runs for all to authenticated
  using (app_private.hr_can_payroll()) with check (app_private.hr_can_payroll());

create policy hr_audit_read on public.hr_audit_log for select to authenticated using (app_private.hr_is_manager());
create policy hr_audit_write on public.hr_audit_log for insert to authenticated
  with check (actor = auth.uid());

-- ---------- المرفقات (لو الـ storage موجود) ----------
do $$
begin
  if exists (select 1 from pg_namespace where nspname = 'storage')
     and exists (select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'storage' and c.relname = 'buckets') then
    execute $q$insert into storage.buckets (id, name, public) values ('hr-attachments', 'hr-attachments', false) on conflict do nothing$q$;
    execute $q$drop policy if exists hr_att_insert on storage.objects$q$;
    execute $q$create policy hr_att_insert on storage.objects for insert to authenticated
      with check (bucket_id = 'hr-attachments' and (storage.foldername(name))[1] = auth.uid()::text)$q$;
    execute $q$drop policy if exists hr_att_read on storage.objects$q$;
    execute $q$create policy hr_att_read on storage.objects for select to authenticated
      using (bucket_id = 'hr-attachments' and ((storage.foldername(name))[1] = auth.uid()::text or app_private.hr_is_manager()))$q$;
  end if;
end $$;
