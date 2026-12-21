-- =====================================================================
-- 0093: المشترين الموجودين يتربطوا بأي موظف، وصفحة المشترين بتعرض موظفين كل فريق.
-- ربط مشتري بموظف = اسم Odoo بتاع المشتري بيبقى «اسمه في Odoo» عند الموظف (والربط برقم Odoo بيفضل زي ما هو)،
-- ولو الموظف من غير فريق بيبقى في فريق نون.
-- =====================================================================

-- موظفين الشركة (الاسم والفريق واسمه في Odoo) لأي حد شغال على الموقع: عشان صفحة المشترين
create or replace function public.team_people() returns table(
  id uuid, full_name text, code text, team_id bigint, team_name text, team_code text, odoo_name text, active boolean)
language sql stable security definer set search_path = '' as $$
  select e.id, e.full_name, e.code, e.team_id, t.name, t.code, e.odoo_name, e.active
    from public.hr_employees e left join public.hr_teams t on t.id = e.team_id
   where app_private.is_active_member()
   order by e.full_name
$$;
revoke all on function public.team_people() from public, anon;
grant execute on function public.team_people() to authenticated;

create or replace function app_private.can_link_buyers() returns boolean
language sql stable security definer set search_path = '' as $$
  select app_private.has_role(array['admin']::public.app_role[]) or app_private.hr_is_manager()
$$;

-- اربط مشتري (اسم Odoo) بموظف، أو فكّه لو p_employee فاضي
create or replace function public.link_buyer(p_buyer bigint, p_employee uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare b public.noon_buyers; e public.hr_employees; noon bigint;
begin
  if not app_private.can_link_buyers() then raise exception 'ربط المشترين للمدير أو مسؤول شؤون الموظفين بس'; end if;
  select * into b from public.noon_buyers where id = p_buyer;
  if b.id is null then raise exception 'المشتري مش موجود'; end if;

  -- فك الربط القديم
  if b.employee_id is not null and b.employee_id is distinct from p_employee then
    update public.noon_buyers set employee_id = null where id = b.id;
    update public.hr_employees set odoo_name = null where id = b.employee_id and odoo_name = b.display_name_ar;
  end if;
  if p_employee is null then return; end if;

  select * into e from public.hr_employees where id = p_employee;
  if e.id is null then raise exception 'الموظف مش موجود'; end if;
  if exists (select 1 from public.noon_buyers where employee_id = e.id and id <> b.id) then
    raise exception 'الموظف ده متربط بمشتري تاني: فكّه الأول';
  end if;

  select id into noon from public.hr_teams where code = 'noon';
  update public.noon_buyers set employee_id = e.id where id = b.id;
  update public.hr_employees
     set odoo_name = b.display_name_ar,
         team_id = coalesce(team_id, noon)
   where id = e.id;
exception when unique_violation then
  raise exception 'الاسم ده في Odoo متسجل لموظف تاني';
end $$;
revoke all on function public.link_buyer(bigint, uuid) from public, anon;
grant execute on function public.link_buyer(bigint, uuid) to authenticated;
