-- Noon Smart Cost Catalog — 0133: «الكل مع بعض» — the manager's dashboard figures of every Noon account side by side.
-- Each account's own manager_overview (its kept copy), one after the other. Admins only.
-- (The function's name is built from two strings on purpose: the account copier (0130) copies every function that
--  names an account function, and this one must stay single, in public.)
create or replace function public.accounts_overview()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare a record; out jsonb := '[]'; v jsonb; fn text := 'manager_' || 'overview';
begin
  if not app_private.has_role(array['admin']::public.app_role[]) then
    raise exception 'ليس لديك صلاحية' using errcode = '42501';
  end if;
  for a in select x.code, x.name_ar, x.schema_name from public.accounts x
            where x.active and (x.schema_name = 'public' or exists (select 1 from pg_namespace n where n.nspname = x.schema_name))
            order by x.sort loop
    begin
      execute format('select %I.%I()', a.schema_name, fn) into v;
    exception when others then
      v := jsonb_build_object('error', left(sqlerrm, 200));
    end;
    out := out || jsonb_build_array(jsonb_build_object('code', a.code, 'name_ar', a.name_ar, 'overview', v));
  end loop;
  return out;
end $$;
revoke all on function public.accounts_overview() from public, anon;
grant execute on function public.accounts_overview() to authenticated;
