-- =====================================================================
-- Noon Smart Cost Catalog — 0015: invite users from the website + editor permissions
--
-- Owner decisions (2026-11-29):
--   * Any admin can invite anyone by email from the website; the invitation goes to their email.
--   * Roles stay admin / editor / viewer. The admin chooses which permissions each editor has.
--
-- Editor permissions (an admin always has all of them; a viewer has none):
--   import                  استيراد كتالوج Noon (+ حفظ ربط الأعمدة)
--   sync_catalog            مزامنة الكتالوج كله من Odoo
--   sync_product            مزامنة منتج واحد من صفحته
--   edit_details            تعديل بيانات المنتج (الاسم، Partner SKU، الباركود، التصنيف، الرابط)
--   edit_quantity_discount  تعديل عدد القطع والخصم
--   manual_cost             كتابة التكلفة اليدوية وإلغاء تثبيتها
--   noon_price              تعديل سعر Noon
-- Existing editors keep everything they could do before (all permissions).
-- Every change of role / status / permissions is logged (append-only user_access_log).
-- =====================================================================

create or replace function app_private.all_permissions()
returns text[] language sql immutable set search_path = '' as $$
  select array['import', 'sync_catalog', 'sync_product', 'edit_details',
               'edit_quantity_discount', 'manual_cost', 'noon_price']
$$;

alter table public.profiles
  add column permissions text[] not null
    default array['import', 'sync_catalog', 'sync_product', 'edit_details',
                  'edit_quantity_discount', 'manual_cost', 'noon_price'],
  add column invited_by  uuid references public.profiles (id),
  add column invited_at  timestamptz;
alter table public.profiles add constraint profiles_permissions_known
  check (permissions <@ array['import', 'sync_catalog', 'sync_product', 'edit_details',
                              'edit_quantity_discount', 'manual_cost', 'noon_price']);

-- ---------- access log (append-only) ----------
create table public.user_access_log (
  id          bigint generated always as identity primary key,
  user_id     uuid not null references public.profiles (id),
  email       text,
  action      text not null check (action in ('invited', 're_invited', 'changed')),
  old_value   jsonb,
  new_value   jsonb not null,
  changed_by  uuid references public.profiles (id),
  changed_at  timestamptz not null default now()
);
create index user_access_log_user_idx on public.user_access_log (user_id, changed_at desc);
create trigger user_access_log_append_only before update or delete on public.user_access_log
  for each row execute function app_private.forbid_change();
alter table public.user_access_log enable row level security;
create policy admin_read on public.user_access_log for select to authenticated
  using (app_private.has_role(array['admin']::public.app_role[]));
grant select on public.user_access_log to authenticated;

-- ---------- permission check ----------
-- system (engine / service role) → allowed; admin → allowed; editor → only with the permission.
create or replace function app_private.require_permission(p_permission text)
returns uuid language plpgsql stable security definer
set search_path = public, app_private as $$
declare
  v_uid uuid;
  p     public.profiles;
begin
  v_uid := app_private.require_role(array['admin', 'editor']::public.app_role[]);
  if v_uid is null then
    return null;
  end if;
  select * into p from public.profiles where id = v_uid;
  if p.role = 'editor' and not (p_permission = any (p.permissions)) then
    raise exception 'ليس لديك صلاحية: %', app_private.permission_label(p_permission) using errcode = '42501';
  end if;
  return v_uid;
end $$;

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
    else p_permission
  end
$$;

-- used inside RLS policies (column mappings are saved while importing)
create or replace function app_private.has_permission(p_permission text)
returns boolean language sql stable security definer
set search_path = public as $$
  select exists (select 1 from public.profiles
                  where id = auth.uid() and active
                    and (role = 'admin' or (role = 'editor' and p_permission = any (permissions))))
$$;
grant execute on function app_private.has_permission(text) to authenticated;

drop policy editor_insert on public.column_mappings;
drop policy editor_update on public.column_mappings;
create policy editor_insert on public.column_mappings for insert to authenticated
  with check (app_private.has_permission('import'));
create policy editor_update on public.column_mappings for update to authenticated
  using (app_private.has_permission('import')) with check (app_private.has_permission('import'));

-- ---------- every editor action now checks its permission ----------
-- The existing functions keep all their rules; they move to app_private and a public wrapper
-- with the same name and arguments checks the permission first.
alter function public.set_noon_price(text, numeric) set schema app_private;
alter function app_private.set_noon_price(text, numeric) rename to set_noon_price_core;
alter function public.set_product_quantity(text, integer) set schema app_private;
alter function app_private.set_product_quantity(text, integer) rename to set_product_quantity_core;
alter function public.set_product_discount(text, numeric, public.discount_type) set schema app_private;
alter function app_private.set_product_discount(text, numeric, public.discount_type) rename to set_product_discount_core;
alter function public.import_noon_catalog(public.price_source, text, text, jsonb, jsonb) set schema app_private;
alter function app_private.import_noon_catalog(public.price_source, text, text, jsonb, jsonb) rename to import_noon_catalog_core;
alter function public.update_product_details(text, text, text, text, text, text) set schema app_private;
alter function app_private.update_product_details(text, text, text, text, text, text) rename to update_product_details_core;
alter function public.set_manual_cost(text, numeric, text) set schema app_private;
alter function app_private.set_manual_cost(text, numeric, text) rename to set_manual_cost_core;
alter function public.unlock_manual_cost(text) set schema app_private;
alter function app_private.unlock_manual_cost(text) rename to unlock_manual_cost_core;

revoke all on function app_private.set_noon_price_core(text, numeric) from public, anon, authenticated;
revoke all on function app_private.set_product_quantity_core(text, integer) from public, anon, authenticated;
revoke all on function app_private.set_product_discount_core(text, numeric, public.discount_type) from public, anon, authenticated;
revoke all on function app_private.import_noon_catalog_core(public.price_source, text, text, jsonb, jsonb) from public, anon, authenticated;
revoke all on function app_private.update_product_details_core(text, text, text, text, text, text) from public, anon, authenticated;
revoke all on function app_private.set_manual_cost_core(text, numeric, text) from public, anon, authenticated;
revoke all on function app_private.unlock_manual_cost_core(text) from public, anon, authenticated;

create function public.set_noon_price(p_sku text, p_price numeric)
returns public.products language plpgsql security definer set search_path = public, app_private as $$
begin
  perform app_private.require_permission('noon_price');
  return app_private.set_noon_price_core(p_sku, p_price);
end $$;

create function public.set_product_quantity(p_sku text, p_quantity integer)
returns public.products language plpgsql security definer set search_path = public, app_private as $$
begin
  perform app_private.require_permission('edit_quantity_discount');
  return app_private.set_product_quantity_core(p_sku, p_quantity);
end $$;

create function public.set_product_discount(p_sku text, p_discount_value numeric, p_discount_type public.discount_type)
returns public.products language plpgsql security definer set search_path = public, app_private as $$
begin
  perform app_private.require_permission('edit_quantity_discount');
  return app_private.set_product_discount_core(p_sku, p_discount_value, p_discount_type);
end $$;

create function public.import_noon_catalog(p_source public.price_source, p_file_name text, p_file_path text,
                                           p_column_mapping jsonb, p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
begin
  perform app_private.require_permission('import');
  return app_private.import_noon_catalog_core(p_source, p_file_name, p_file_path, p_column_mapping, p_rows);
end $$;

create function public.update_product_details(p_sku text, p_partner_sku text, p_product_name text, p_barcode text,
                                              p_category text, p_noon_url text)
returns public.products language plpgsql security definer set search_path = public, app_private as $$
begin
  perform app_private.require_permission('edit_details');
  return app_private.update_product_details_core(p_sku, p_partner_sku, p_product_name, p_barcode, p_category, p_noon_url);
end $$;

create function public.set_manual_cost(p_sku text, p_unit_price numeric, p_note text default null)
returns public.products language plpgsql security definer set search_path = public, app_private as $$
begin
  perform app_private.require_permission('manual_cost');
  return app_private.set_manual_cost_core(p_sku, p_unit_price, p_note);
end $$;

create function public.unlock_manual_cost(p_sku text)
returns public.products language plpgsql security definer set search_path = public, app_private as $$
begin
  perform app_private.require_permission('manual_cost');
  return app_private.unlock_manual_cost_core(p_sku);
end $$;

revoke all on function public.set_noon_price(text, numeric) from public, anon;
revoke all on function public.set_product_quantity(text, integer) from public, anon;
revoke all on function public.set_product_discount(text, numeric, public.discount_type) from public, anon;
revoke all on function public.import_noon_catalog(public.price_source, text, text, jsonb, jsonb) from public, anon;
revoke all on function public.update_product_details(text, text, text, text, text, text) from public, anon;
revoke all on function public.set_manual_cost(text, numeric, text) from public, anon;
revoke all on function public.unlock_manual_cost(text) from public, anon;
grant execute on function public.set_noon_price(text, numeric) to authenticated, service_role;
grant execute on function public.set_product_quantity(text, integer) to authenticated, service_role;
grant execute on function public.set_product_discount(text, numeric, public.discount_type) to authenticated, service_role;
grant execute on function public.import_noon_catalog(public.price_source, text, text, jsonb, jsonb) to authenticated, service_role;
grant execute on function public.update_product_details(text, text, text, text, text, text) to authenticated, service_role;
grant execute on function public.set_manual_cost(text, numeric, text) to authenticated, service_role;
grant execute on function public.unlock_manual_cost(text) to authenticated, service_role;

-- ---------- admin: role + status + permissions in one call (logged) ----------
create or replace function public.set_user_access(p_user_id uuid, p_role public.app_role, p_active boolean,
                                                  p_permissions text[] default null)
returns public.profiles language plpgsql security definer
set search_path = public, app_private as $$
declare
  v_uid   uuid;
  v_old   public.profiles;
  v_new   public.profiles;
  v_perms text[];
begin
  v_uid := app_private.require_role(array['admin']::public.app_role[]);
  if v_uid is not null and v_uid = p_user_id and (p_role <> 'admin' or not p_active) then
    raise exception 'لا يمكن للمدير تقليل صلاحيته أو إيقاف حسابه بنفسه' using errcode = '22023';
  end if;
  select * into v_old from public.profiles where id = p_user_id;
  if not found then
    raise exception 'المستخدم غير موجود' using errcode = 'P0002';
  end if;

  v_perms := coalesce(p_permissions, v_old.permissions);
  if not (v_perms <@ app_private.all_permissions()) then
    raise exception 'صلاحية غير معروفة' using errcode = '22023';
  end if;
  -- sorted, no duplicates, so the log shows real changes only
  select coalesce(array_agg(distinct x order by x), '{}') into v_perms from unnest(v_perms) x;

  update public.profiles set role = p_role, active = p_active, permissions = v_perms, updated_at = now()
   where id = p_user_id
  returning * into v_new;

  if (v_old.role, v_old.active, v_old.permissions) is distinct from (v_new.role, v_new.active, v_new.permissions) then
    insert into public.user_access_log (user_id, email, action, old_value, new_value, changed_by)
    values (p_user_id, v_new.email, 'changed',
            jsonb_build_object('role', v_old.role, 'active', v_old.active, 'permissions', to_jsonb(v_old.permissions)),
            jsonb_build_object('role', v_new.role, 'active', v_new.active, 'permissions', to_jsonb(v_new.permissions)),
            v_uid);
  end if;
  return v_new;
end $$;
revoke all on function public.set_user_access(uuid, public.app_role, boolean, text[]) from public, anon;
grant execute on function public.set_user_access(uuid, public.app_role, boolean, text[]) to authenticated;

-- the old call keeps working (same rules, permissions unchanged, now logged too)
create or replace function public.set_user_role(p_user_id uuid, p_role public.app_role, p_active boolean)
returns public.profiles language plpgsql security definer
set search_path = public, app_private as $$
begin
  return public.set_user_access(p_user_id, p_role, p_active, null);
end $$;

-- ---------- admin: users with their invitation / sign-in state ----------
create or replace function public.list_users()
returns table (id uuid, full_name text, email text, role public.app_role, active boolean, permissions text[],
               created_at timestamptz, invited_at timestamptz, invited_by_name text,
               last_sign_in_at timestamptz, accepted boolean)
language plpgsql stable security definer
set search_path = public, app_private as $$
begin
  perform app_private.require_role(array['admin']::public.app_role[]);
  return query
    select p.id, p.full_name, p.email, p.role, p.active, p.permissions, p.created_at,
           coalesce(p.invited_at, u.invited_at), ib.full_name, u.last_sign_in_at,
           (u.last_sign_in_at is not null)
      from public.profiles p
      left join auth.users u on u.id = p.id
      left join public.profiles ib on ib.id = p.invited_by
     order by p.created_at;
end $$;
revoke all on function public.list_users() from public, anon;
grant execute on function public.list_users() to authenticated;

-- the signed-in user's own permissions (to hide buttons they cannot use)
create or replace function public.my_permissions()
returns text[] language sql stable security definer
set search_path = public, app_private as $$
  select case when p.role = 'admin' then app_private.all_permissions()
              when p.role = 'editor' then p.permissions
              else '{}'::text[] end
    from public.profiles p where p.id = auth.uid() and p.active
$$;
revoke all on function public.my_permissions() from public, anon;
grant execute on function public.my_permissions() to authenticated;

revoke all on function app_private.require_permission(text) from public, anon, authenticated;
revoke all on function app_private.permission_label(text) from public, anon, authenticated;
revoke all on function app_private.all_permissions() from public, anon, authenticated;
