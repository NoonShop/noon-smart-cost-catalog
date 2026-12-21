-- =====================================================================
-- 0098: شؤون الموظفين — إشعارات بدل جروب الواتس، الخطابات المكتوبة، وسجل التعديلات
--   * إشعارات (الجرس + الموبايل): طلب جديد ← المديرين ومسؤولين الـ HR؛ الرد على الطلب ← الموظف (ومين اللي رد)؛
--     اعتماد المرتب ← كل موظف في الشهر ده. مفيش إيميل (الإشعارات على الموقع والموبايل بس).
--   * push_subscriptions: الموبايلات والكمبيوترات اللي وافقت على الإشعارات، وapp_private.push_keys مفتاح الإرسال.
--   * hr_letters: سجل الخطابات (إنذار، لفت نظر، جزاء، إقرار مديونية…) لكل موظف.
--   * سجل التعديلات: أي إضافة أو تعديل أو مسح في جداول شؤون الموظفين بيتسجل لوحده (مين، إمتى، إيه اللي اتغير).
-- =====================================================================

-- ---------- مين وافق ----------
alter table public.hr_requests add column decided_by_name text;

-- ---------- الإشعارات ----------
alter table public.notifications add column pushed_at timestamptz;
create index notifications_push_idx on public.notifications (created_at) where pushed_at is null and resolved_at is null;

insert into public.notify_types (code, label, audience, timing, email, locked, params, sort) values
  ('hr_request_new',      'طلب إجازة أو إذن جديد',        'manager',  'instant', false, false, '{}', 50),
  ('hr_request_decided',  'الرد على طلبك',                 'employee', 'instant', false, false, '{}', 51),
  ('hr_payroll_approved', 'مرتب الشهر اتعتمد',             'employee', 'instant', false, false, '{}', 52),
  ('hr_letter',           'خطاب اتسجل في ملفك',            'employee', 'instant', false, false, '{}', 53)
on conflict (code) do nothing;

-- اللي بيوافقوا على الطلبات: المديرين ومسؤولين شؤون الموظفين
create or replace function app_private.hr_managers() returns setof uuid
language sql stable security definer set search_path = '' as $$
  select id from public.profiles where active and (role = 'admin' or 'hr_manage' = any(coalesce(permissions, '{}')))
$$;
revoke all on function app_private.hr_managers() from public, anon, authenticated;

create or replace function app_private.hr_request_label(r public.hr_requests) returns text
language sql immutable set search_path = '' as $$
  select (case r.type when 'annual' then 'إجازة اعتيادية' when 'casual' then 'إجازة عارضة' when 'sick' then 'إجازة مرضية'
                      when 'unpaid' then 'إجازة بدون مرتب' when 'late' then 'إذن تأخير' when 'early' then 'إذن انصراف بدري'
                      when 'mission' then 'مأمورية' else r.type end)
      || case when r.type in ('late', 'early') then ' يوم ' || to_char(r.start_date, 'DD/MM')
              when r.end_date > r.start_date then ' من ' || to_char(r.start_date, 'DD/MM') || ' لـ ' || to_char(r.end_date, 'DD/MM')
              else ' يوم ' || to_char(r.start_date, 'DD/MM') end
$$;

-- قبل الحفظ: اسم اللي رد
create or replace function app_private.hr_request_stamp() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.status in ('approved', 'rejected') and new.status is distinct from old.status then
    new.decided_by := coalesce(new.decided_by, auth.uid());
    new.decided_at := coalesce(new.decided_at, now());
    new.decided_by_name := coalesce(
      (select e.full_name from public.hr_employees e where e.profile_id = new.decided_by),
      (select p.full_name from public.profiles p where p.id = new.decided_by));
  end if;
  return new;
end $$;
create trigger hr_request_stamp before update of status on public.hr_requests
  for each row execute function app_private.hr_request_stamp();

-- بعد الحفظ: الإشعارات
create or replace function app_private.hr_request_notify() returns trigger
language plpgsql security definer set search_path = public, app_private as $$
declare e public.hr_employees; m uuid; k text := 'hr_req:' || new.id;
begin
  select * into e from public.hr_employees where id = new.employee_id;
  if tg_op = 'INSERT' and new.status = 'pending' then
    for m in select * from app_private.hr_managers() loop
      if m is distinct from e.profile_id then
        perform app_private.notify_push(m, 'hr_request_new', k, 'طلب جديد من ' || e.full_name,
          app_private.hr_request_label(new) || coalesce(' — ' || nullif(btrim(new.reason), ''), ''), 'hr/requests',
          jsonb_build_object('request', new.id));
      end if;
    end loop;
  elsif tg_op = 'UPDATE' and new.status is distinct from old.status then
    perform app_private.notify_resolve(k);                    -- الطلب اتقفل عند المديرين
    if new.status in ('approved', 'rejected') and e.profile_id is not null and e.profile_id is distinct from new.decided_by then
      perform app_private.notify_push(e.profile_id, 'hr_request_decided', k || ':' || new.status,
        case new.status when 'approved' then '✅ اتوافق على طلبك' else '❌ اترفض طلبك' end,
        app_private.hr_request_label(new) || coalesce(' — ' || new.decided_by_name, '') || coalesce(': ' || nullif(btrim(new.decision_note), ''), ''),
        'hr/me', jsonb_build_object('request', new.id));
    end if;
  end if;
  return null;
end $$;
create trigger hr_request_notify after insert or update of status on public.hr_requests
  for each row execute function app_private.hr_request_notify();

-- اعتماد المرتب: كل موظف في الشهر ده
create or replace function app_private.hr_payroll_notify() returns trigger
language plpgsql security definer set search_path = public, app_private as $$
declare l jsonb; p uuid;
begin
  if new.status <> 'approved' or (tg_op = 'UPDATE' and old.status = 'approved') then return null; end if;
  for l in select * from jsonb_array_elements(coalesce(new.data->'lines', '[]')) loop
    select profile_id into p from public.hr_employees where id = (l->>'employee_id')::uuid;
    if p is not null then
      perform app_private.notify_push(p, 'hr_payroll_approved', 'hr_pay:' || new.period_key, 'مرتب الشهر اتعتمد',
        'الصافي ' || to_char(coalesce((l->>'net')::numeric, 0), 'FM999,999,990') || ' ج.م', 'hr/my-pay', '{}');
    end if;
  end loop;
  return null;
end $$;
create trigger hr_payroll_notify after insert or update of status on public.hr_payroll_runs
  for each row execute function app_private.hr_payroll_notify();

-- ---------- إشعارات الموبايل (Web Push) ----------
create table public.push_subscriptions (
  id         bigint generated always as identity primary key,
  user_id    uuid not null references public.profiles(id) on delete cascade,
  endpoint   text not null unique,
  p256dh     text not null,
  auth       text not null,
  agent      text,
  created_at timestamptz not null default now(),
  last_ok_at timestamptz
);
alter table public.push_subscriptions enable row level security;
revoke all on public.push_subscriptions from anon, authenticated;
grant select, insert, update, delete on public.push_subscriptions to authenticated;
grant usage on sequence public.push_subscriptions_id_seq to authenticated;
create policy own_all on public.push_subscriptions for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- مفتاح الإرسال (VAPID): بيتعمل لوحده أول مرة، ومحدش يقراه غير السيرفر
create table app_private.push_keys (id int primary key default 1 check (id = 1), keys jsonb not null, created_at timestamptz not null default now());
revoke all on app_private.push_keys from public, anon, authenticated;

-- ---------- الخطابات المكتوبة ----------
create table public.hr_letters (
  id uuid primary key default gen_random_uuid(),
  employee_id uuid not null references public.hr_employees(id) on delete cascade,
  kind text not null,                       -- warning, notice, penalty, investigation, debt, custody, ...
  title text not null,
  body text,
  letter_date date not null default ((now() at time zone 'Africa/Cairo')::date),
  data jsonb not null default '{}',
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now()
);
alter table public.hr_letters enable row level security;
revoke all on public.hr_letters from anon;
grant select, insert, update, delete on public.hr_letters to authenticated;
create policy hr_letters_hr on public.hr_letters for all to authenticated using (app_private.hr_is_manager()) with check (app_private.hr_is_manager());
create policy hr_letters_own on public.hr_letters for select to authenticated using (employee_id = public.hr_my_employee_id());

create or replace function app_private.hr_letter_notify() returns trigger
language plpgsql security definer set search_path = public, app_private as $$
declare p uuid;
begin
  select profile_id into p from public.hr_employees where id = new.employee_id;
  if p is not null and new.kind in ('warning', 'notice', 'penalty', 'investigation') then
    perform app_private.notify_push(p, 'hr_letter', 'hr_letter:' || new.id, new.title, to_char(new.letter_date, 'DD/MM/YYYY'), 'hr/me', '{}');
  end if;
  return null;
end $$;
create trigger hr_letter_notify after insert on public.hr_letters for each row execute function app_private.hr_letter_notify();

-- ---------- سجل التعديلات ----------
alter table public.hr_audit_log add column employee_id uuid, add column tbl text, add column op text, add column row_id text;
create index hr_audit_log_emp_idx on public.hr_audit_log (employee_id, id desc);
create index hr_audit_log_id_idx on public.hr_audit_log (id desc);

create or replace function app_private.hr_audit_row() returns trigger
language plpgsql security definer set search_path = '' as $$
declare o jsonb; n jsonb; ch jsonb := '{}'; k text; emp uuid; rid text;
  skip text[] := array['updated_at', 'created_at', 'device_last_seen'];
begin
  o := case when tg_op <> 'INSERT' then to_jsonb(old) end;
  n := case when tg_op <> 'DELETE' then to_jsonb(new) end;
  if tg_table_name = 'hr_punches' and coalesce(n, o)->>'source' <> 'manual' then return null; end if;   -- بصمات الجهاز والشيت كتير ومش تعديل
  if tg_op = 'UPDATE' then
    for k in select jsonb_object_keys(n) loop
      if not (k = any(skip)) and (o->k) is distinct from (n->k) then ch := ch || jsonb_build_object(k, jsonb_build_array(o->k, n->k)); end if;
    end loop;
    if ch = '{}' then return null; end if;
  else
    ch := coalesce(n, o);
  end if;
  rid := coalesce(n, o)->>'id';
  emp := case when tg_table_name = 'hr_employees' then (coalesce(n, o)->>'id')::uuid
              else nullif(coalesce(n, o)->>'employee_id', '')::uuid end;
  insert into public.hr_audit_log (actor, action, details, employee_id, tbl, op, row_id)
  values (auth.uid(), tg_table_name || ':' || lower(tg_op), ch, emp, tg_table_name, lower(tg_op), coalesce(rid, coalesce(n, o)->>'period_key'));
  return null;
end $$;

do $$
declare t text;
begin
  foreach t in array array['hr_employees', 'hr_requests', 'hr_exceptions', 'hr_adjustments', 'hr_holidays', 'hr_shifts', 'hr_settings',
                           'hr_payroll_runs', 'hr_punches', 'hr_loans', 'hr_salary_changes', 'hr_documents', 'hr_settlements', 'hr_letters',
                           'hr_teams'] loop
    if to_regclass('public.' || t) is not null then
      execute format('create trigger hr_audit_row after insert or update or delete on public.%I for each row execute function app_private.hr_audit_row()', t);
    end if;
  end loop;
end $$;

-- السجل للمديرين: مع اسم اللي عمل التعديل واسم الموظف
create or replace function public.hr_audit(p_employee uuid default null, p_before bigint default null, p_limit int default 100)
returns table(id bigint, created_at timestamptz, actor_name text, action text, tbl text, op text, employee_id uuid, employee_name text, details jsonb)
language sql stable security definer set search_path = '' as $$
  select a.id, a.created_at,
         coalesce((select e.full_name from public.hr_employees e where e.profile_id = a.actor), (select p.full_name from public.profiles p where p.id = a.actor), 'السيستم'),
         a.action, a.tbl, a.op, a.employee_id, (select e.full_name from public.hr_employees e where e.id = a.employee_id), a.details
    from public.hr_audit_log a
   where app_private.hr_is_manager()
     and (p_employee is null or a.employee_id = p_employee)
     and (p_before is null or a.id < p_before)
   order by a.id desc
   limit least(greatest(coalesce(p_limit, 100), 1), 500)
$$;
revoke all on function public.hr_audit(uuid, bigint, int) from public, anon;
grant execute on function public.hr_audit(uuid, bigint, int) to authenticated;

-- ---------- شغل الموظف المفتوح (لصفحتي) ----------
create or replace function public.hr_my_work() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'tasks', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'type', t.type, 'status', t.status, 'urgent', t.urgent, 'due_at', t.due_at) order by t.urgent desc, t.due_at nulls last)
                         from public.team_tasks t where t.to_user = auth.uid() and t.status <> 'done'), '[]'),
    'items', coalesce((select jsonb_agg(jsonb_build_object('section', s.name, 'n', x.n, 'late', x.late) order by x.n desc)
                         from (select i.section_id, count(*) n, 0 late from public.team_work_items i
                                where i.assignee = auth.uid() and i.status in ('todo', 'doing', 'hold') group by 1) x
                         join public.team_sections s on s.id = x.section_id), '[]'))
$$;
revoke all on function public.hr_my_work() from public, anon;
grant execute on function public.hr_my_work() to authenticated;

-- السيرفر (push-send) بس اللي بيقرا ويحفظ المفتاح
create or replace function public.push_keys_get() returns jsonb
language sql stable security definer set search_path = '' as $$ select keys from app_private.push_keys where id = 1 $$;
create or replace function public.push_keys_init(p jsonb) returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
begin
  insert into app_private.push_keys (id, keys) values (1, p) on conflict (id) do nothing;
  return (select keys from app_private.push_keys where id = 1);
end $$;
revoke all on function public.push_keys_get() from public, anon, authenticated;
revoke all on function public.push_keys_init(jsonb) from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'service_role') then
    grant execute on function public.push_keys_get() to service_role;
    grant execute on function public.push_keys_init(jsonb) to service_role;
  end if;
end $$;
