-- =====================================================================
-- 0095: إضافات المرتبات
--   * نوع المرتب: شهري / باليوم / بالساعة، وبدلات ثابتة (بعضها معفي من الضريبة)
--   * السُلف: مبلغ وقسط شهري من فترة معينة، والشهور اللي اتأجلت
--   * سجل المرتب: المرتب الأساسي من تاريخ لتاريخ، عشان الشهور القديمة تتحسب بمرتبها
--   * ملفات الموظف (عقد، بطاقة، شهادات) بتاريخ انتهاء
--   * تسوية نهاية الخدمة (آخر يوم شغل + الحساب اللي اتعمل)
-- =====================================================================

alter table public.hr_employees
  add column pay_type text not null default 'monthly' check (pay_type in ('monthly', 'daily', 'hourly')),
  add column daily_rate numeric check (daily_rate is null or daily_rate >= 0),
  add column hourly_rate numeric check (hourly_rate is null or hourly_rate >= 0),
  add column allowances jsonb not null default '[]'::jsonb,          -- [{name, amount, taxable}]
  add column end_date date;                                          -- آخر يوم شغل (بعد التسوية)

-- ---------- السُلف ----------
create table public.hr_loans (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.hr_employees(id) on delete cascade,
  amount numeric not null check (amount > 0),
  installment numeric not null check (installment > 0),
  start_period text not null check (start_period ~ '^\d{4}-\d{2}$'),   -- أول شهر مرتب يتخصم فيه (مفتاح الفترة)
  skips text[] not null default '{}',                                -- شهور اتأجل فيها القسط
  note text,
  closed boolean not null default false,                             -- اتسددت أو اتلغت
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now()
);

-- ---------- سجل المرتب ----------
create table public.hr_salary_changes (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.hr_employees(id) on delete cascade,
  effective_from date not null,
  base_salary numeric not null check (base_salary >= 0),
  note text,
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now(),
  unique (employee_id, effective_from)
);

-- ---------- ملفات الموظف ----------
create table public.hr_documents (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.hr_employees(id) on delete cascade,
  kind text not null default 'other' check (kind in ('contract', 'id', 'certificate', 'other')),
  name text not null,
  path text not null,                     -- في hr-attachments
  expires_on date,
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now()
);

-- ---------- تسوية نهاية الخدمة ----------
create table public.hr_settlements (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.hr_employees(id) on delete cascade,
  last_day date not null,
  data jsonb not null,
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now()
);

do $$
declare t text;
begin
  foreach t in array array['hr_loans', 'hr_salary_changes', 'hr_documents', 'hr_settlements'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon', t);
    execute format('grant select, insert, update, delete on public.%I to authenticated', t);
    execute format('create policy %I on public.%I for all to authenticated using (app_private.hr_is_manager()) with check (app_private.hr_is_manager())', t || '_hr', t);
  end loop;
end $$;
-- الموظف بيشوف سُلفه وسجل مرتبه وتسويته (عشان قسيمته تبقى صح)، والملفات للـ HR بس
create policy hr_loans_own on public.hr_loans for select to authenticated using (employee_id = public.hr_my_employee_id());
create policy hr_salary_changes_own on public.hr_salary_changes for select to authenticated using (employee_id = public.hr_my_employee_id());
create policy hr_settlements_own on public.hr_settlements for select to authenticated using (employee_id = public.hr_my_employee_id());

-- المرتب الحالي لكل موظف يبقى أول سطر في سجله (من أول ما اتعين)
insert into public.hr_salary_changes (employee_id, effective_from, base_salary, note)
select id, coalesce(hire_date, '2000-01-01'), base_salary, 'المرتب وقت ما اتعمل السجل'
  from public.hr_employees where base_salary > 0;

-- الـ HR يمسح ملف من المرفقات
do $$
begin
  if exists (select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'storage' and c.relname = 'objects') then
    execute $q$drop policy if exists hr_att_delete on storage.objects$q$;
    execute $q$create policy hr_att_delete on storage.objects for delete to authenticated
      using (bucket_id = 'hr-attachments' and app_private.hr_is_manager())$q$;
  end if;
end $$;
