-- =====================================================================
-- 0124: شؤون الموظفين كاملة
--   * ملف الموظف: بيانات شخصية، طوارئ، عقد وتاريخ نهايته، مدير مباشر، حساب صرف المرتب.
--   * طلبات الخدمات: سلفة، مصروفات بإيصال، شهادة، استقالة، تاني. الموافقة بتعمل الحاجة نفسها.
--   * مصروفات الموظف بتتضاف للمرتب من غير ضرايب ولا تأمينات (نوع expense في hr_adjustments).
--   * الشكاوى والاقتراحات (ممكن من غير اسم)، لوائح الشركة ومين قراها، تقييم الأداء، التدريب.
--   * تذكير يومي للـ HR: عقود وملفات بتخلص، فترات اختبار، طلبات متأخرة، أعياد ميلاد.
-- =====================================================================

insert into public.notify_types (code, label, audience, timing, email, locked, params, sort) values
  ('hr_service_new',     'طلب خدمة جديد (سلفة، مصروفات، شهادة…)', 'manager',  'instant', false, false, '{}', 62),
  ('hr_service_decided', 'الرد على طلب خدمة',                    'employee', 'instant', false, false, '{}', 63),
  ('hr_complaint_new',   'شكوى أو اقتراح جديد',                  'manager',  'instant', false, false, '{}', 64),
  ('hr_complaint_reply', 'الرد على شكوتك أو اقتراحك',             'employee', 'instant', false, false, '{}', 65),
  ('hr_policy',          'لايحة محتاجة تقراها',                   'employee', 'instant', false, false, '{}', 66),
  ('hr_review_ready',    'تقييمك جاهز',                          'employee', 'instant', false, false, '{}', 67),
  ('hr_training',        'تدريب جديد ليك',                       'employee', 'instant', false, false, '{}', 68),
  ('hr_daily',           'تذكير يومي: عقود، ملفات، طلبات متأخرة', 'manager',  'instant', false, false, '{}', 69)
on conflict (code) do nothing;

-- ---------- ملف الموظف ----------
create table public.hr_employee_info (
  employee_id uuid primary key references public.hr_employees(id) on delete cascade,
  national_id text check (national_id ~ '^[0-9]{14}$'),
  birth_date date,
  gender text check (gender in ('male', 'female')),
  marital_status text check (marital_status in ('single', 'married', 'divorced', 'widowed')),
  address text check (length(address) <= 300),
  qualification text check (length(qualification) <= 200),
  military_status text check (military_status in ('done', 'exempt', 'postponed', 'none')),
  insurance_no text check (length(insurance_no) <= 30),
  emergency_name text check (length(emergency_name) <= 150),
  emergency_phone text check (length(emergency_phone) <= 30),
  emergency_relation text check (length(emergency_relation) <= 50),
  contract_type text check (contract_type in ('permanent', 'fixed', 'temporary', 'part_time', 'training')),
  contract_start date,
  contract_end date,
  manager_id uuid references public.hr_employees(id) on delete set null,
  pay_method text check (pay_method in ('cash', 'instapay', 'transfer')),
  pay_account text check (length(pay_account) <= 100),
  updated_at timestamptz not null default now(),
  check (contract_end is null or contract_start is null or contract_end >= contract_start),
  check (manager_id is distinct from employee_id)
);

-- المدير المباشر مايلفّش: محدش يبقى مدير مديره
create function app_private.hr_manager_loop() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v uuid := new.manager_id; i int := 0;
begin
  new.updated_at := now();
  while v is not null loop
    if v = new.employee_id or i > 50 then raise exception 'المدير ده تحت الموظف نفسه في الهيكل، اختار حد تاني'; end if;
    select manager_id into v from public.hr_employee_info where employee_id = v; i := i + 1;
  end loop;
  return new;
end $$;
create trigger hr_manager_loop before insert or update on public.hr_employee_info for each row execute function app_private.hr_manager_loop();

-- الموظف بيكمّل بياناته الشخصية بنفسه. الرقم القومي وحساب المرتب: أول مرة بس، والتغيير من الـ HR
create function public.hr_save_my_file(p jsonb) returns void
language plpgsql volatile security definer set search_path = '' as $$
declare e uuid := public.hr_my_employee_id(); o public.hr_employee_info;
        t_nid text := nullif(btrim(p->>'national_id'), ''); t_acc text := nullif(btrim(p->>'pay_account'), ''); t_m text := nullif(p->>'pay_method', '');
begin
  if e is null then raise exception 'حسابك مش مربوط بموظف'; end if;
  insert into public.hr_employee_info (employee_id) values (e) on conflict do nothing;
  select * into o from public.hr_employee_info where employee_id = e for update;
  if t_nid is not null and t_nid !~ '^[0-9]{14}$' then raise exception 'الرقم القومي لازم 14 رقم'; end if;
  if o.national_id is not null and t_nid is distinct from o.national_id then raise exception 'الرقم القومي متسجل. لو فيه غلط كلم شؤون الموظفين'; end if;
  if o.pay_account is not null and (t_acc is distinct from o.pay_account or t_m is distinct from o.pay_method) then
    raise exception 'حساب المرتب متسجل. لو عاوز تغيّره كلم شؤون الموظفين'; end if;
  update public.hr_employee_info set
    national_id = t_nid, birth_date = nullif(p->>'birth_date', '')::date, gender = nullif(p->>'gender', ''),
    marital_status = nullif(p->>'marital_status', ''), address = nullif(btrim(p->>'address'), ''), qualification = nullif(btrim(p->>'qualification'), ''),
    military_status = nullif(p->>'military_status', ''), emergency_name = nullif(btrim(p->>'emergency_name'), ''),
    emergency_phone = nullif(btrim(p->>'emergency_phone'), ''), emergency_relation = nullif(btrim(p->>'emergency_relation'), ''),
    pay_method = t_m, pay_account = t_acc
   where employee_id = e;
end $$;
revoke all on function public.hr_save_my_file(jsonb) from public, anon;
grant execute on function public.hr_save_my_file(jsonb) to authenticated;

-- ---------- مصروفات في المرتب ----------
alter table public.hr_adjustments drop constraint hr_adjustments_kind_check;
alter table public.hr_adjustments add constraint hr_adjustments_kind_check
  check (kind in ('overtime', 'commission', 'bonus', 'penalty', 'deduction', 'expense'));

-- أول شهر مرتب لسه مااتعتمدش
create function app_private.hr_open_period() returns text
language plpgsql stable security definer set search_path = '' as $$
declare k text := app_private.hr_period_key((now() at time zone 'Africa/Cairo')::date);
begin
  while exists (select 1 from public.hr_payroll_runs where period_key = k and status = 'approved') loop
    k := to_char(to_date(k || '-01', 'YYYY-MM-DD') + interval '1 month', 'YYYY-MM');
  end loop;
  return k;
end $$;
revoke all on function app_private.hr_open_period() from public, anon, authenticated;

-- ---------- طلبات الخدمات ----------
create table public.hr_services (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.hr_employees(id) on delete cascade,
  kind text not null check (kind in ('loan', 'expense', 'certificate', 'resignation', 'other')),
  details text not null default '' check (length(details) <= 1000),
  amount numeric check (amount > 0 and amount < 10000000),
  installment numeric check (installment > 0),
  on_date date,                                   -- يوم المصروف، أو آخر يوم شغل في الاستقالة
  subtype text check (length(subtype) <= 100),    -- نوع المصروف أو الشهادة
  to_whom text check (length(to_whom) <= 200),
  file_path text,                                 -- في hr-attachments
  file_name text,
  status text not null default 'pending' check (status in ('pending', 'approved', 'rejected', 'cancelled')),
  decided_amount numeric,
  paid_how text check (paid_how in ('payroll', 'cash')),
  period_key text,                                -- نزل على مرتب شهر إيه
  loan_id uuid references public.hr_loans(id) on delete set null,
  adjustment_id uuid references public.hr_adjustments(id) on delete set null,
  decision_note text,
  decided_by uuid references public.profiles(id) on delete set null,
  decided_by_name text,
  decided_at timestamptz,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);
create index hr_services_emp on public.hr_services (employee_id, created_at desc);

create function app_private.hr_service_label(p_kind text) returns text
language sql immutable set search_path = '' as $$
  select case p_kind when 'loan' then 'سلفة' when 'expense' then 'مصروفات' when 'certificate' then 'شهادة' when 'resignation' then 'استقالة' else 'طلب' end
$$;

create function public.hr_service_add(p_kind text, p jsonb, p_employee uuid default null) returns uuid
language plpgsql volatile security definer set search_path = public, app_private as $$
declare e public.hr_employees; v uuid; m uuid; v_path text := nullif(p->>'file_path', ''); v_amount numeric := nullif(p->>'amount', '')::numeric;
        v_inst numeric := nullif(p->>'installment', '')::numeric; v_on date := nullif(p->>'on_date', '')::date; v_today date := (now() at time zone 'Africa/Cairo')::date;
begin
  if p_employee is not null and not app_private.hr_is_manager() then raise exception 'مش مسموح' using errcode = '42501'; end if;
  select * into e from public.hr_employees where active and case when p_employee is not null then id = p_employee else profile_id = auth.uid() end;
  if not found then raise exception 'حسابك مش مربوط بموظف'; end if;
  if v_path is not null and split_part(v_path, '/', 1) is distinct from auth.uid()::text then raise exception 'الملف مش مظبوط'; end if;
  if p_kind in ('loan', 'expense') and coalesce(v_amount, 0) <= 0 then raise exception 'اكتب المبلغ'; end if;
  if p_kind = 'loan' and (coalesce(v_inst, 0) <= 0 or v_inst > v_amount) then raise exception 'اكتب القسط الشهري (أقل من المبلغ أو قده)'; end if;
  if p_kind = 'expense' and (v_on is null or v_on > v_today) then raise exception 'اكتب يوم المصروف'; end if;
  if p_kind = 'resignation' and (v_on is null or v_on < v_today) then raise exception 'اكتب آخر يوم شغل'; end if;
  if p_kind in ('resignation', 'other') and length(btrim(coalesce(p->>'details', ''))) < 2 then raise exception 'اكتب التفاصيل'; end if;
  if p_kind = 'resignation' and exists (select 1 from public.hr_services where employee_id = e.id and kind = 'resignation' and status = 'pending') then
    raise exception 'الاستقالة وصلت ومستنية الرد'; end if;
  insert into public.hr_services (employee_id, kind, details, amount, installment, on_date, subtype, to_whom, file_path, file_name, created_by)
  values (e.id, p_kind, btrim(coalesce(p->>'details', '')), case when p_kind in ('loan', 'expense') then v_amount end, case when p_kind = 'loan' then v_inst end,
          v_on, nullif(btrim(p->>'subtype'), ''), nullif(btrim(p->>'to_whom'), ''), v_path, nullif(p->>'file_name', ''), auth.uid())
  returning id into v;
  for m in select * from app_private.hr_managers() loop
    if m is distinct from auth.uid() then
      perform app_private.notify_push(m, 'hr_service_new', 'hr_service:' || v, e.full_name || ': ' || app_private.hr_service_label(p_kind)
        || case when v_amount is not null and p_kind in ('loan', 'expense') then ' ' || to_char(v_amount, 'FM999,999,990') || ' ج.م' else '' end,
        left(coalesce(nullif(btrim(p->>'details'), ''), nullif(p->>'subtype', ''), ''), 300), 'hr/services', '{}');
    end if;
  end loop;
  return v;
end $$;
revoke all on function public.hr_service_add(text, jsonb, uuid) from public, anon;
grant execute on function public.hr_service_add(text, jsonb, uuid) to authenticated;

create function public.hr_service_cancel(p_id uuid) returns void
language plpgsql volatile security definer set search_path = public, app_private as $$
begin
  update public.hr_services set status = 'cancelled' where id = p_id and status = 'pending' and employee_id = public.hr_my_employee_id();
  if not found then raise exception 'الطلب ده اتردّ عليه خلاص'; end if;
  perform app_private.notify_resolve('hr_service:' || p_id);
end $$;
revoke all on function public.hr_service_cancel(uuid) from public, anon;
grant execute on function public.hr_service_cancel(uuid) to authenticated;

-- الموافقة بتعمل الحاجة نفسها: سلفة بأقساطها، أو المصروف على المرتب
create function public.hr_service_decide(p_id uuid, p_approve boolean, p_note text default null, p_amount numeric default null, p_installment numeric default null, p_pay text default 'payroll')
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare s public.hr_services; e public.hr_employees; v_amount numeric; v_inst numeric; v_key text; v_loan uuid; v_adj uuid; v_how text;
begin
  if not app_private.hr_is_manager() then raise exception 'مش مسموح' using errcode = '42501'; end if;
  select * into s from public.hr_services where id = p_id for update;
  if not found then raise exception 'الطلب مش موجود'; end if;
  if s.status <> 'pending' then raise exception 'اتردّ على الطلب ده خلاص'; end if;
  select * into e from public.hr_employees where id = s.employee_id;
  -- محدش يوافق لنفسه على فلوس غير المدير
  if p_approve and s.kind in ('loan', 'expense') and e.profile_id = auth.uid()
     and not exists (select 1 from public.profiles where id = auth.uid() and role = 'admin') then
    raise exception 'طلبك انت لازم حد تاني يوافق عليه' using errcode = '42501'; end if;
  if p_approve and s.kind in ('loan', 'expense') then
    v_amount := round(coalesce(p_amount, s.amount), 2);
    if v_amount <= 0 then raise exception 'المبلغ مش مظبوط'; end if;
    v_key := app_private.hr_open_period();
    if s.kind = 'loan' then
      v_inst := round(coalesce(p_installment, s.installment), 2);
      if v_inst <= 0 or v_inst > v_amount then raise exception 'القسط مش مظبوط'; end if;
      insert into public.hr_loans (employee_id, amount, installment, start_period, note, created_by)
      values (s.employee_id, v_amount, v_inst, v_key, nullif(left('طلب من الموظف: ' || s.details, 200), 'طلب من الموظف: '), auth.uid()) returning id into v_loan;
    else
      v_how := coalesce(p_pay, 'payroll');
      if v_how not in ('payroll', 'cash') then raise exception 'اختار هتتدفع إزاي'; end if;
      if v_how = 'payroll' then
        insert into public.hr_adjustments (employee_id, period_key, kind, amount, days, note, created_by)
        values (s.employee_id, v_key, 'expense', v_amount, 0, left(concat_ws(' · ', 'مصروفات ' || to_char(s.on_date, 'DD/MM'), s.subtype, nullif(s.details, '')), 200), auth.uid()) returning id into v_adj;
      else v_key := null; end if;
    end if;
  end if;
  update public.hr_services set status = case when p_approve then 'approved' else 'rejected' end, decided_amount = v_amount, installment = coalesce(v_inst, installment),
         paid_how = v_how, period_key = v_key, loan_id = v_loan, adjustment_id = v_adj, decision_note = nullif(btrim(p_note), ''), decided_by = auth.uid(), decided_at = now(),
         decided_by_name = coalesce((select full_name from public.hr_employees where profile_id = auth.uid()), (select full_name from public.profiles where id = auth.uid()))
   where id = p_id;
  perform app_private.notify_resolve('hr_service:' || p_id);
  if e.profile_id is distinct from auth.uid() then
    perform app_private.notify_push(e.profile_id, 'hr_service_decided', 'hr_service_done:' || p_id,
      case when p_approve then '✅ اتوافق على ' else '❌ اترفض ' end || app_private.hr_service_label(s.kind) || coalesce(' ' || to_char(v_amount, 'FM999,999,990') || ' ج.م', ''),
      coalesce(nullif(btrim(p_note), ''), case when p_approve and s.kind = 'loan' then 'القسط ' || to_char(v_inst, 'FM999,999,990') || ' ج.م في الشهر'
        when v_how = 'payroll' then 'هتنزل مع مرتبك' when v_how = 'cash' then 'هتاخدها كاش' when p_approve and s.kind = 'certificate' then 'استلمها من شؤون الموظفين' else '' end),
      'hr/my-services', '{}');
  end if;
end $$;
revoke all on function public.hr_service_decide(uuid, boolean, text, numeric, numeric, text) from public, anon;
grant execute on function public.hr_service_decide(uuid, boolean, text, numeric, numeric, text) to authenticated;

-- ---------- الشكاوى والاقتراحات ----------
create table public.hr_complaints (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid references public.hr_employees(id) on delete cascade,      -- فاضي = من غير اسم، ومفيش أي أثر لصاحبها
  kind text not null check (kind in ('complaint', 'suggestion')),
  body text not null check (length(btrim(body)) between 5 and 3000),
  status text not null default 'open' check (status in ('open', 'closed')),
  reply text check (length(reply) <= 2000),
  replied_by uuid references public.profiles(id) on delete set null,
  replied_at timestamptz,
  sent_on date not null default ((now() at time zone 'Africa/Cairo')::date)   -- اليوم بس من غير الساعة
);
create function public.hr_complaint_add(p_kind text, p_body text, p_anonymous boolean default false) returns void
language plpgsql volatile security definer set search_path = public, app_private as $$
declare e uuid := public.hr_my_employee_id(); v uuid; m uuid; v_name text;
begin
  if e is null then raise exception 'حسابك مش مربوط بموظف'; end if;
  if length(btrim(coalesce(p_body, ''))) < 5 then raise exception 'اكتب التفاصيل'; end if;
  if not p_anonymous then select full_name into v_name from public.hr_employees where id = e; end if;
  insert into public.hr_complaints (employee_id, kind, body) values (case when not p_anonymous then e end, p_kind, btrim(p_body)) returning id into v;
  for m in select * from app_private.hr_managers() loop
    if p_anonymous or m is distinct from auth.uid() then
      perform app_private.notify_push(m, 'hr_complaint_new', 'hr_complaint:' || v,
        case p_kind when 'complaint' then 'شكوى جديدة' else 'اقتراح جديد' end || coalesce(' من ' || v_name, ' من غير اسم'), left(btrim(p_body), 200), 'hr/complaints', '{}');
    end if;
  end loop;
end $$;
revoke all on function public.hr_complaint_add(text, text, boolean) from public, anon;
grant execute on function public.hr_complaint_add(text, text, boolean) to authenticated;

create function public.hr_complaint_reply(p_id uuid, p_reply text, p_close boolean default true) returns void
language plpgsql volatile security definer set search_path = public, app_private as $$
declare c public.hr_complaints; p uuid;
begin
  if not app_private.hr_is_manager() then raise exception 'مش مسموح' using errcode = '42501'; end if;
  update public.hr_complaints set reply = coalesce(nullif(btrim(p_reply), ''), reply), status = case when p_close then 'closed' else 'open' end,
         replied_by = auth.uid(), replied_at = now() where id = p_id returning * into c;
  if not found then raise exception 'مش موجودة'; end if;
  if p_close then perform app_private.notify_resolve('hr_complaint:' || p_id); end if;
  if c.employee_id is not null and nullif(btrim(p_reply), '') is not null then
    select profile_id into p from public.hr_employees where id = c.employee_id;
    perform app_private.notify_push(p, 'hr_complaint_reply', 'hr_complaint_done:' || p_id, case c.kind when 'complaint' then 'الرد على شكوتك' else 'الرد على اقتراحك' end, left(btrim(p_reply), 300), 'hr/my-services', '{}');
  end if;
end $$;
revoke all on function public.hr_complaint_reply(uuid, text, boolean) from public, anon;
grant execute on function public.hr_complaint_reply(uuid, text, boolean) to authenticated;

-- ---------- لوائح الشركة ----------
create table public.hr_policies (
  id uuid primary key default gen_random_uuid(),
  title text not null check (length(btrim(title)) between 2 and 150),
  body text not null check (length(btrim(body)) between 2 and 20000),
  version int not null default 1,                -- لما يزيد، الكل يقراها من جديد
  active boolean not null default true,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table public.hr_policy_reads (
  policy_id uuid not null references public.hr_policies(id) on delete cascade,
  employee_id uuid not null references public.hr_employees(id) on delete cascade,
  version int not null,
  read_at timestamptz not null default now(),
  primary key (policy_id, employee_id, version)
);
create function public.hr_policy_read(p_id uuid) returns void
language plpgsql volatile security definer set search_path = public, app_private as $$
declare e uuid := public.hr_my_employee_id();
begin
  if e is null then raise exception 'حسابك مش مربوط بموظف'; end if;
  insert into public.hr_policy_reads (policy_id, employee_id, version) select id, e, version from public.hr_policies where id = p_id and active on conflict do nothing;
  update public.notifications set resolved_at = now() where user_id = auth.uid() and key like 'hr_policy:' || p_id || ':%' and resolved_at is null;
end $$;
revoke all on function public.hr_policy_read(uuid) from public, anon;
grant execute on function public.hr_policy_read(uuid) to authenticated;

create function app_private.hr_policy_notify() returns trigger
language plpgsql security definer set search_path = public, app_private as $$
declare p uuid;
begin
  if tg_op = 'UPDATE' then
    if new.active and old.active and new.version = old.version then return null; end if;
    perform app_private.notify_resolve('hr_policy:' || new.id || ':%');
  end if;
  if new.active then
    for p in select e.profile_id from public.hr_employees e where e.active and e.profile_id is not null and e.profile_id is distinct from auth.uid()
                and not exists (select 1 from public.hr_policy_reads r where r.policy_id = new.id and r.employee_id = e.id and r.version = new.version) loop
      perform app_private.notify_push(p, 'hr_policy', 'hr_policy:' || new.id || ':' || new.version, '📘 ' || new.title, 'اقراها ودوس «قريت وموافق»', 'hr/my-file', '{}');
    end loop;
  end if;
  return null;
end $$;
create trigger hr_policy_notify after insert or update on public.hr_policies for each row execute function app_private.hr_policy_notify();

-- ---------- تقييم الأداء ----------
alter table public.hr_settings add column review_criteria jsonb not null default
  '["جودة الشغل","السرعة والإنجاز","الالتزام بالمواعيد","التعاون مع الفريق","المبادرة وحل المشاكل"]'::jsonb;
create table public.hr_reviews (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.hr_employees(id) on delete cascade,
  title text not null check (length(btrim(title)) between 2 and 100),          -- «آخر سنة 2026»
  review_date date not null default ((now() at time zone 'Africa/Cairo')::date),
  scores jsonb not null default '[]'::jsonb,       -- [{name, score 1-5}]
  total numeric check (total between 0 and 100),
  strengths text check (length(strengths) <= 2000),
  improve text check (length(improve) <= 2000),
  hr_note text check (length(hr_note) <= 2000),    -- للـ HR بس: مابتظهرش للموظف (hr_my_reviews)
  status text not null default 'draft' check (status in ('draft', 'final')),
  employee_note text check (length(employee_note) <= 1000),
  acknowledged_at timestamptz,
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now()
);
create function public.hr_my_reviews()
returns table (id uuid, title text, review_date date, scores jsonb, total numeric, strengths text, improve text, employee_note text, acknowledged_at timestamptz)
language sql stable security definer set search_path = '' as $$
  select r.id, r.title, r.review_date, r.scores, r.total, r.strengths, r.improve, r.employee_note, r.acknowledged_at
    from public.hr_reviews r where r.employee_id = public.hr_my_employee_id() and r.status = 'final' order by r.review_date desc
$$;
create function public.hr_review_ack(p_id uuid, p_note text default null) returns void
language plpgsql volatile security definer set search_path = public, app_private as $$
begin
  update public.hr_reviews set acknowledged_at = now(), employee_note = nullif(btrim(p_note), '')
   where id = p_id and status = 'final' and acknowledged_at is null and employee_id = public.hr_my_employee_id();
  if not found then raise exception 'التقييم مش موجود أو اتأكد قبل كده'; end if;
  update public.notifications set resolved_at = now() where user_id = auth.uid() and key = 'hr_review:' || p_id and resolved_at is null;
end $$;
revoke all on function public.hr_my_reviews(), public.hr_review_ack(uuid, text) from public, anon;
grant execute on function public.hr_my_reviews(), public.hr_review_ack(uuid, text) to authenticated;

create function app_private.hr_review_notify() returns trigger
language plpgsql security definer set search_path = public, app_private as $$
declare p uuid;
begin
  if new.status = 'final' and (tg_op = 'INSERT' or old.status <> 'final') then
    select profile_id into p from public.hr_employees where id = new.employee_id;
    perform app_private.notify_push(p, 'hr_review_ready', 'hr_review:' || new.id, '⭐ تقييمك جاهز: ' || new.title, coalesce('النتيجة ' || round(new.total) || '%', ''), 'hr/my-file', '{}');
  elsif tg_op = 'UPDATE' and new.status = 'draft' and old.status = 'final' then
    perform app_private.notify_resolve('hr_review:' || new.id);
  end if;
  return null;
end $$;
create trigger hr_review_notify after insert or update on public.hr_reviews for each row execute function app_private.hr_review_notify();

-- ---------- التدريب ----------
create table public.hr_trainings (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.hr_employees(id) on delete cascade,
  title text not null check (length(btrim(title)) between 2 and 200),
  provider text check (length(provider) <= 200),
  start_on date not null,
  end_on date,
  status text not null default 'planned' check (status in ('planned', 'done', 'missed')),
  cost numeric check (cost >= 0),
  note text check (length(note) <= 1000),
  created_by uuid references public.profiles(id) on delete set null default auth.uid(),
  created_at timestamptz not null default now(),
  check (end_on is null or end_on >= start_on)
);
create index hr_trainings_emp on public.hr_trainings (employee_id);
create function app_private.hr_training_notify() returns trigger
language plpgsql security definer set search_path = public, app_private as $$
declare p uuid;
begin
  if tg_op = 'INSERT' and new.status = 'planned' and new.start_on >= (now() at time zone 'Africa/Cairo')::date then
    select profile_id into p from public.hr_employees where id = new.employee_id;
    perform app_private.notify_push(p, 'hr_training', 'hr_training:' || new.id, '🎓 عندك تدريب: ' || new.title, 'يوم ' || to_char(new.start_on, 'DD/MM') || coalesce(' · ' || new.provider, ''), 'hr/my-file', '{}');
  elsif tg_op = 'DELETE' or (tg_op = 'UPDATE' and new.status <> 'planned') then
    perform app_private.notify_resolve('hr_training:' || old.id);
  end if;
  return null;
end $$;
create trigger hr_training_notify after insert or update or delete on public.hr_trainings for each row execute function app_private.hr_training_notify();

-- ---------- الصلاحيات والسجل ----------
do $$
declare t text;
begin
  foreach t in array array['hr_employee_info', 'hr_services', 'hr_complaints', 'hr_policies', 'hr_policy_reads', 'hr_reviews', 'hr_trainings'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
    execute format('create policy %I on public.%I for all to authenticated using (app_private.hr_is_manager()) with check (app_private.hr_is_manager())', t || '_hr', t);
  end loop;
  foreach t in array array['hr_employee_info', 'hr_policies', 'hr_reviews', 'hr_trainings'] loop
    execute format('grant insert, update, delete on public.%I to authenticated', t);
  end loop;
  foreach t in array array['hr_employee_info', 'hr_services', 'hr_policies', 'hr_reviews', 'hr_trainings'] loop
    execute format('create trigger hr_audit_row after insert or update or delete on public.%I for each row execute function app_private.hr_audit_row()', t);
  end loop;
end $$;
grant delete on public.hr_complaints to authenticated;      -- الـ HR بس (السياسة فوق). والشكاوى برة سجل التعديلات عشان صاحبها مايتعرفش
create policy hr_employee_info_own on public.hr_employee_info for select to authenticated using (employee_id = public.hr_my_employee_id());
create policy hr_services_own on public.hr_services for select to authenticated using (employee_id = public.hr_my_employee_id());
create policy hr_complaints_own on public.hr_complaints for select to authenticated using (employee_id = public.hr_my_employee_id());
create policy hr_policies_mine on public.hr_policies for select to authenticated using (active and public.hr_my_employee_id() is not null);
create policy hr_policy_reads_own on public.hr_policy_reads for select to authenticated using (employee_id = public.hr_my_employee_id());
create policy hr_trainings_own on public.hr_trainings for select to authenticated using (employee_id = public.hr_my_employee_id());

-- ---------- التذكير اليومي للـ HR ----------
create function app_private.hr_daily_alerts(p_now timestamptz default now()) returns void
language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_today date := (p_now at time zone 'Africa/Cairo')::date; m uuid; v text[] := '{}'; x text;
begin
  if extract(hour from p_now at time zone 'Africa/Cairo') < 9 then return; end if;
  if exists (select 1 from public.notifications where code = 'hr_daily' and key = 'hr_daily:' || v_today) then return; end if;
  update public.notifications set resolved_at = now() where code = 'hr_daily' and resolved_at is null;
  -- قبلها بشهر وأسبوعين وأسبوع ويوم، ويومها: من غير زن كل يوم
  select string_agg(e.full_name || ' (' || to_char(i.contract_end, 'DD/MM') || ')', '، ' order by i.contract_end) into x
    from public.hr_employee_info i join public.hr_employees e on e.id = i.employee_id where e.active and i.contract_end - v_today in (30, 14, 7, 1, 0);
  if x is not null then v := v || ('عقود بتخلص: ' || x); end if;
  select string_agg(e.full_name || ' — ' || d.name || ' (' || to_char(d.expires_on, 'DD/MM') || ')', '، ' order by d.expires_on) into x
    from public.hr_documents d join public.hr_employees e on e.id = d.employee_id where e.active and d.expires_on - v_today in (30, 14, 7, 1, 0);
  if x is not null then v := v || ('ملفات بتخلص: ' || x); end if;
  select string_agg(full_name || ' (' || to_char(probation_end, 'DD/MM') || ')', '، ') into x
    from public.hr_employees where active and probation_end - v_today in (7, 0) and probation_result is distinct from 'passed';
  if x is not null then v := v || ('فترة اختبار بتخلص: ' || x); end if;
  select count(*)::text into x from (select created_at from public.hr_services where status = 'pending' union all select created_at from public.hr_requests where status = 'pending'
    union all select created_at from public.hr_appeals where status = 'pending') q where created_at < p_now - interval '2 days';
  if x <> '0' then v := v || ('طلبات مستنية من أكتر من يومين: ' || x); end if;
  select string_agg(e.full_name, '، ') into x from public.hr_employee_info i join public.hr_employees e on e.id = i.employee_id
   where e.active and to_char(i.birth_date, 'MM-DD') = to_char(v_today, 'MM-DD');
  if x is not null then v := v || ('🎂 عيد ميلاد النهارده: ' || x); end if;
  if cardinality(v) = 0 then return; end if;
  for m in select * from app_private.hr_managers() loop
    perform app_private.notify_push(m, 'hr_daily', 'hr_daily:' || v_today, 'تذكير شؤون الموظفين النهارده', array_to_string(v, E'\n'), 'hr', '{}');
  end loop;
end $$;
revoke all on function app_private.hr_daily_alerts(timestamptz) from public, anon, authenticated;

create or replace function public.hr_attendance_tick() returns boolean
language plpgsql volatile security definer set search_path = public, app_private as $$
begin
  perform 1 from app_private.hr_tick_state where last_at < now() - interval '4 minutes' for update skip locked;
  if not found then return false; end if;
  update app_private.hr_tick_state set last_at = now();
  perform app_private.hr_attendance_scan(now());
  begin perform app_private.hr_daily_alerts(now()); exception when others then raise warning 'hr_daily_alerts: %', sqlerrm; end;
  return true;
end $$;
