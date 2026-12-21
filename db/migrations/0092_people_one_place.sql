-- =====================================================================
-- 0092: الموظف هو أصل كل حاجة.
-- كل حساب على الموقع = موظف في شؤون الموظفين (لو حد عمل حساب لنفسه بيظهر هناك «حساب جديد»)،
-- والموظف ليه فريق (نون، أمازون…)، واسمه في Odoo بيخليه مشتري لفريق نون لوحده،
-- واسمه بيتظبط في الحتتين مع بعض. (المراقبة متربطة بالحساب من 0082، فهي متربطة بالموظف كمان.)
-- =====================================================================

-- ---------- الفرق ----------
create table public.hr_teams (
  id     bigint generated always as identity primary key,
  code   text unique,                                   -- الفرق اللي السيستم بيعتمد عليها (noon)؛ فاضي للي بتضيفها
  name   text not null unique check (length(btrim(name)) between 2 and 60),
  active boolean not null default true,
  sort   int not null default 0
);
insert into public.hr_teams (code, name, sort) values
  ('noon', 'نون', 1), ('amazon', 'أمازون', 2), ('trendyol', 'ترينديول', 3), ('salla', 'سلة', 4);

alter table public.hr_teams enable row level security;
revoke all on public.hr_teams from anon;
grant select, insert, update, delete on public.hr_teams to authenticated;
create policy hr_teams_read on public.hr_teams for select to authenticated using (app_private.is_active_member());
create policy hr_teams_write on public.hr_teams for all to authenticated
  using (app_private.hr_is_manager()) with check (app_private.hr_is_manager());

-- ---------- الموظف ----------
alter table public.hr_employees alter column code drop not null;          -- اللي عمل حساب لنفسه لسه مالوش كود
alter table public.hr_employees add column team_id bigint references public.hr_teams(id) on delete set null;
alter table public.hr_employees add column odoo_name text;               -- اسمه في Odoo زي ما هو بالظبط
create unique index hr_employees_odoo_name on public.hr_employees (lower(btrim(odoo_name))) where odoo_name is not null;
alter table public.hr_employees add column needs_review boolean not null default false;   -- حساب جديد: الـ HR يكمّل بياناته

alter table public.noon_buyers add column employee_id uuid unique references public.hr_employees(id) on delete set null;

-- ---------- الموظف ← الحساب والمشترين ----------
create or replace function app_private.hr_employee_sync() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  b public.noon_buyers;
  is_buyer boolean;
  oname text := nullif(btrim(coalesce(new.odoo_name, '')), '');
begin
  -- الاسم واحد في الحتتين
  if new.profile_id is not null then
    update public.profiles set full_name = new.full_name
     where id = new.profile_id and full_name is distinct from new.full_name;
  end if;

  -- مشتري فريق نون = موظف شغال في فريق نون وليه اسم في Odoo
  is_buyer := new.active and oname is not null
              and exists (select 1 from public.hr_teams t where t.id = new.team_id and t.code = 'noon');
  select * into b from public.noon_buyers where employee_id = new.id;
  if b.id is null and oname is not null then
    select * into b from public.noon_buyers where display_name_ar = oname and employee_id is null;
    if b.id is not null then
      update public.noon_buyers set employee_id = new.id where id = b.id;
    end if;
  end if;

  if b.id is not null then
    update public.noon_buyers
       set display_name_ar   = coalesce(oname, display_name_ar),
           odoo_user_id      = case when oname is not null and oname <> display_name_ar then null else odoo_user_id end,
           odoo_display_name = case when oname is not null and oname <> display_name_ar then null else odoo_display_name end,
           active            = is_buyer
     where id = b.id;
  elsif is_buyer then
    insert into public.noon_buyers (display_name_ar, active, employee_id) values (oname, true, new.id);
  end if;
  return new;
exception when unique_violation then
  raise exception 'الاسم ده في Odoo متسجل لموظف تاني' using errcode = '23505';
end $$;

create trigger hr_employee_sync after insert or update of full_name, profile_id, team_id, odoo_name, active
  on public.hr_employees for each row execute function app_private.hr_employee_sync();

-- ---------- الحساب ← الموظف ----------
-- أي حساب جديد (دعوة أو حد عمل حساب لنفسه) بيبقى موظف. الحسابات اللي الـ HR بيعملها لموظف موجود
-- (إيميل داخلي @staff.hr.local أو نفس إيميل الموظف) بتتربط بيه بدل ما يتعمل موظف تاني.
create or replace function app_private.hr_profile_to_employee() returns trigger
language plpgsql security definer set search_path = '' as $$
declare e uuid;
begin
  if exists (select 1 from public.hr_employees where profile_id = new.id) then return new; end if;
  if lower(coalesce(new.email, '')) like '%@staff.hr.local' then return new; end if;   -- hr-user بيربطه بنفسه
  select id into e from public.hr_employees
   where profile_id is null and email is not null and lower(email) = lower(new.email) limit 1;
  if e is not null then
    update public.hr_employees set profile_id = new.id where id = e;
  else
    insert into public.hr_employees (profile_id, full_name, email, needs_review)
    values (new.id, coalesce(nullif(btrim(new.full_name), ''), new.email, 'موظف جديد'),
            case when exists (select 1 from public.hr_employees x where lower(x.email) = lower(new.email)) then null
                 else lower(new.email) end,
            true);
  end if;
  return new;
end $$;

create trigger hr_profile_to_employee after insert on public.profiles
  for each row execute function app_private.hr_profile_to_employee();

-- الاسم لو اتغير من الإعدادات بيتغير عند الموظف
create or replace function app_private.hr_profile_name_sync() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.full_name is not null and btrim(new.full_name) <> '' then
    update public.hr_employees set full_name = new.full_name
     where profile_id = new.id and full_name is distinct from new.full_name;
  end if;
  return new;
end $$;

create trigger hr_profile_name_sync after update of full_name on public.profiles
  for each row execute function app_private.hr_profile_name_sync();

-- الحسابات الموجودة: كل واحد يبقى موظف
insert into public.hr_employees (profile_id, full_name, email, needs_review)
select p.id, coalesce(nullif(btrim(p.full_name), ''), p.email, 'موظف'),
       case when exists (select 1 from public.hr_employees x where lower(x.email) = lower(p.email)) then null
            else lower(p.email) end,
       true
  from public.profiles p
 where not exists (select 1 from public.hr_employees e where e.profile_id = p.id)
   and lower(coalesce(p.email, '')) not like '%@staff.hr.local';

-- ---------- الموظف يكمّل بياناته بنفسه ----------
create or replace function public.hr_update_my_info(p_full_name text, p_phone text) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if length(btrim(coalesce(p_full_name, ''))) < 2 then raise exception 'اكتب اسمك'; end if;
  update public.hr_employees
     set full_name = btrim(p_full_name), phone = nullif(btrim(coalesce(p_phone, '')), '')
   where profile_id = auth.uid();
  if not found then raise exception 'حسابك مش مربوط بموظف'; end if;
exception when unique_violation then
  raise exception 'رقم الموبايل ده متسجل لموظف تاني';
end $$;
revoke all on function public.hr_update_my_info(text, text) from public, anon;
grant execute on function public.hr_update_my_info(text, text) to authenticated;

-- ---------- كل اللي متربط بالموظف (للـ HR) ----------
create or replace function public.hr_employee_links() returns table(
  employee_id uuid, role text, account_active boolean, permissions text[],
  sections text[], monitored boolean, buyer_linked boolean)
language sql stable security definer set search_path = '' as $$
  select e.id, p.role::text, p.active, p.permissions,
         (select array_agg(s.name || case when m.role = 'supervisor' then ' (مشرف)' else '' end order by s.sort)
            from public.team_section_members m join public.team_sections s on s.id = m.section_id
           where m.user_id = e.profile_id),
         coalesce(me.active, false),
         exists (select 1 from public.noon_buyers b where b.employee_id = e.id and b.odoo_user_id is not null)
    from public.hr_employees e
    left join public.profiles p on p.id = e.profile_id
    left join monitor.employees me on me.profile_id = e.profile_id and e.profile_id is not null
   where app_private.hr_is_manager()
$$;
revoke all on function public.hr_employee_links() from public, anon;
grant execute on function public.hr_employee_links() to authenticated;

-- الـ HR بيفعّل (أو يوقف) حساب موظف عادي (مشاهد) من صفحة الموظف؛ المدير والمحرر من الإعدادات بس
create or replace function public.hr_set_account_active(p_employee uuid, p_active boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare pid uuid; r public.app_role;
begin
  if not app_private.hr_is_manager() then raise exception 'مش مسموح'; end if;
  select e.profile_id, p.role into pid, r from public.hr_employees e join public.profiles p on p.id = e.profile_id where e.id = p_employee;
  if pid is null then raise exception 'الموظف ده مالوش حساب على الموقع'; end if;
  if pid = auth.uid() then raise exception 'مش هتقدر توقف حسابك'; end if;
  if r <> 'viewer' and not app_private.has_role(array['admin']::public.app_role[]) then
    raise exception 'الحساب ده مدير أو محرر: يتفعّل أو يتوقف من الإعدادات';
  end if;
  update public.profiles set active = p_active where id = pid;
end $$;
revoke all on function public.hr_set_account_active(uuid, boolean) from public, anon;
grant execute on function public.hr_set_account_active(uuid, boolean) to authenticated;
