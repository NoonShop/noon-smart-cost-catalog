-- Noon Smart Cost Catalog — 0128: the leave year follows the payroll months (owner, 2026-12-28)
--
-- The payroll month starts on the 28th (hr_settings.payroll_start_day), so «January 2027» starts on 28 December
-- 2026. The annual leave balance now starts its year there too (the web engine), and the employee's choice for
-- last year's balance (carry / cash) checks the year the same way.

create or replace function public.hr_leave_year_choose(p_year int, p_choice text) returns void
language plpgsql volatile security definer set search_path = public, app_private as $$
declare e public.hr_employees; m uuid;
begin
  if p_choice not in ('carry', 'cash') then raise exception 'اختيار مش معروف'; end if;
  -- the leave year follows the payroll months: from the 28th of December it is already the new year (0128)
  if p_year <> left(app_private.hr_period_key((now() at time zone 'Africa/Cairo')::date), 4)::int - 1 then
    raise exception 'الاختيار لرصيد السنة اللي فاتت بس';
  end if;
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
