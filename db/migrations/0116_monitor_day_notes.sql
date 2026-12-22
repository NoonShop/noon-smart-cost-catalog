-- =====================================================================
-- Noon Smart Cost Catalog — 0116: «رقيب» notes on an employee's day (2026-12-22)
--
--   A manager writes what happened on a day («اتكلمت معاه عن التأخير», «كان في مشوار للشركة»…):
--   monitor.day_notes, read and written only through:
--     public.monitor_day_notes(employee, from, to)        anyone who follows the employee
--     public.monitor_day_note_add(employee, day, body)    anyone who follows the employee (audited)
--     public.monitor_day_note_delete(id)                  the writer, or monitor_manage (audited)
--   The employee report's days get a 'notes' count.
-- =====================================================================

create table monitor.day_notes (
  id          bigserial primary key,
  employee_id bigint not null references monitor.employees(id) on delete cascade,
  day         date not null,
  body        text not null check (length(btrim(body)) between 1 and 1000),
  created_by  uuid references public.profiles(id) on delete set null,
  created_at  timestamptz not null default now()
);
create index day_notes_emp_day on monitor.day_notes (employee_id, day);
alter table monitor.day_notes enable row level security;

create function public.monitor_day_notes(p_employee bigint, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_viewer();
begin
  perform app_private.monitor_check_employee(v_me, p_employee);
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 400 then
    raise exception 'اختار فترة لحد 400 يوم' using errcode = '22023';
  end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', n.id, 'day', n.day, 'body', n.body, 'by', coalesce(nullif(btrim(p.full_name), ''), p.email),
                                                       'at', n.created_at,
                                                       'mine', n.created_by = v_me, 'can_delete', v_me is null or n.created_by = v_me or app_private.team_can(v_me, 'monitor_manage'))
                                    order by n.day desc, n.created_at desc)
                     from monitor.day_notes n left join public.profiles p on p.id = n.created_by
                    where n.employee_id = p_employee and n.day between p_from and p_to), '[]');
end $$;
revoke all on function public.monitor_day_notes(bigint, date, date) from public, anon;
grant execute on function public.monitor_day_notes(bigint, date, date) to authenticated, service_role;

create function public.monitor_day_note_add(p_employee bigint, p_day date, p_body text)
returns bigint language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_viewer(); v_id bigint;
begin
  perform app_private.monitor_check_employee(v_me, p_employee);
  if p_day is null or p_day > (now() at time zone 'Africa/Cairo')::date then raise exception 'اختار يوم لحد النهارده' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_body, ''))) not between 1 and 1000 then raise exception 'الملاحظة من حرف لـ 1000 حرف' using errcode = '22023'; end if;
  insert into monitor.day_notes (employee_id, day, body, created_by) values (p_employee, p_day, btrim(p_body), v_me) returning id into v_id;
  perform app_private.monitor_audit(v_me, 'day_note_add', p_employee::text, jsonb_build_object('day', p_day, 'id', v_id));
  return v_id;
end $$;
revoke all on function public.monitor_day_note_add(bigint, date, text) from public, anon;
grant execute on function public.monitor_day_note_add(bigint, date, text) to authenticated, service_role;

create function public.monitor_day_note_delete(p_id bigint)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_viewer(); n monitor.day_notes;
begin
  select * into n from monitor.day_notes where id = p_id;
  if not found then raise exception 'الملاحظة مش موجودة' using errcode = 'P0002'; end if;
  perform app_private.monitor_check_employee(v_me, n.employee_id);
  if v_me is not null and n.created_by is distinct from v_me and not app_private.team_can(v_me, 'monitor_manage') then
    raise exception 'تقدر تمسح ملاحظاتك بس' using errcode = '42501';
  end if;
  delete from monitor.day_notes where id = p_id;
  perform app_private.monitor_audit(v_me, 'day_note_delete', n.employee_id::text, jsonb_build_object('day', n.day, 'body', n.body));
end $$;
revoke all on function public.monitor_day_note_delete(bigint) from public, anon;
grant execute on function public.monitor_day_note_delete(bigint) to authenticated, service_role;
