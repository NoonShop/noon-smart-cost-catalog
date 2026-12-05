-- =====================================================================
-- Noon Smart Cost Catalog — 0003: security (roles, RLS, grants)
--   admin  : everything + settings, buyers list, users
--   editor : import, quantity / discount / Noon price, review, export
--   viewer : read + export
-- All data changes go through SECURITY DEFINER functions in 0002;
-- clients get SELECT only (plus admin-managed settings tables).
-- =====================================================================

-- ---------- Membership helpers (used inside RLS policies) ----------
create or replace function app_private.is_active_member()
returns boolean language sql stable security definer
set search_path = public as $$
  select exists (select 1 from public.profiles where id = auth.uid() and active)
$$;

create or replace function app_private.has_role(p_roles public.app_role[])
returns boolean language sql stable security definer
set search_path = public as $$
  select exists (select 1 from public.profiles where id = auth.uid() and active and role = any (p_roles))
$$;

-- ---------- New sign-ups get an inactive viewer profile ----------
create or replace function app_private.handle_new_user()
returns trigger language plpgsql security definer
set search_path = public as $$
begin
  insert into public.profiles (id, email, full_name)
  values (new.id, new.email, coalesce(new.raw_user_meta_data->>'full_name', new.email))
  on conflict (id) do nothing;
  return new;
end $$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function app_private.handle_new_user();

-- Admin manages users (role + active). An admin cannot deactivate or demote themselves.
create or replace function public.set_user_role(p_user_id uuid, p_role public.app_role, p_active boolean)
returns public.profiles language plpgsql security definer
set search_path = public, app_private as $$
declare v_uid uuid; v_profile public.profiles;
begin
  v_uid := app_private.require_role(array['admin']::public.app_role[]);
  if v_uid is not null and v_uid = p_user_id and (p_role <> 'admin' or not p_active) then
    raise exception 'لا يمكن للمدير تقليل صلاحيته أو إيقاف حسابه بنفسه' using errcode = '22023';
  end if;
  update public.profiles set role = p_role, active = p_active where id = p_user_id
  returning * into v_profile;
  if not found then
    raise exception 'المستخدم غير موجود' using errcode = 'P0002';
  end if;
  return v_profile;
end $$;

-- ---------- Row Level Security ----------
alter table public.profiles            enable row level security;
alter table public.products            enable row level security;
alter table public.cost_history        enable row level security;
alter table public.noon_price_history  enable row level security;
alter table public.import_runs         enable row level security;
alter table public.import_row_results  enable row level security;
alter table public.cost_runs           enable row level security;
alter table public.cost_run_results    enable row level security;
alter table public.noon_buyers         enable row level security;
alter table public.column_mappings     enable row level security;
alter table public.app_settings        enable row level security;

-- Read access for every active member
create policy members_read on public.products           for select to authenticated using (app_private.is_active_member());
create policy members_read on public.cost_history       for select to authenticated using (app_private.is_active_member());
create policy members_read on public.noon_price_history for select to authenticated using (app_private.is_active_member());
create policy members_read on public.import_runs        for select to authenticated using (app_private.is_active_member());
create policy members_read on public.import_row_results for select to authenticated using (app_private.is_active_member());
create policy members_read on public.cost_runs          for select to authenticated using (app_private.is_active_member());
create policy members_read on public.cost_run_results   for select to authenticated using (app_private.is_active_member());
create policy members_read on public.noon_buyers        for select to authenticated using (app_private.is_active_member());
create policy members_read on public.column_mappings    for select to authenticated using (app_private.is_active_member());
create policy members_read on public.app_settings       for select to authenticated using (app_private.is_active_member());

-- Profiles: you see yourself; admins see everyone
create policy own_or_admin_read on public.profiles for select to authenticated
  using (id = auth.uid() or app_private.has_role(array['admin']::public.app_role[]));

-- Admin-managed settings
create policy admin_insert on public.noon_buyers  for insert to authenticated with check (app_private.has_role(array['admin']::public.app_role[]));
create policy admin_update on public.noon_buyers  for update to authenticated using (app_private.has_role(array['admin']::public.app_role[]))
                                                                             with check (app_private.has_role(array['admin']::public.app_role[]));
create policy admin_insert on public.app_settings for insert to authenticated with check (app_private.has_role(array['admin']::public.app_role[]));
create policy admin_update on public.app_settings for update to authenticated using (app_private.has_role(array['admin']::public.app_role[]))
                                                                             with check (app_private.has_role(array['admin']::public.app_role[]));
-- Saved Excel column mappings: editors and admins
create policy editor_insert on public.column_mappings for insert to authenticated with check (app_private.has_role(array['admin','editor']::public.app_role[]));
create policy editor_update on public.column_mappings for update to authenticated using (app_private.has_role(array['admin','editor']::public.app_role[]))
                                                                                   with check (app_private.has_role(array['admin','editor']::public.app_role[]));

-- ---------- Grants ----------
revoke all on all tables    in schema public from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;
revoke all on all functions in schema public from anon, authenticated, public;
revoke all on all functions in schema app_private from anon, authenticated, public;

grant usage on schema app_private to authenticated;
grant execute on function app_private.is_active_member()                to authenticated;
grant execute on function app_private.has_role(public.app_role[])        to authenticated;

grant select on all tables in schema public to authenticated;
grant insert, update on public.noon_buyers, public.app_settings, public.column_mappings to authenticated;

-- Functions callable from the app (each checks the caller's role inside)
grant execute on function public.calc_final_cost(numeric, integer, numeric, public.discount_type)               to authenticated;
grant execute on function public.is_review_status(public.match_status)                                          to authenticated;
grant execute on function public.dashboard_stats()                                                              to authenticated;
grant execute on function public.set_product_quantity(text, integer)                                            to authenticated;
grant execute on function public.set_product_discount(text, numeric, public.discount_type)                      to authenticated;
grant execute on function public.set_noon_price(text, numeric)                                                  to authenticated;
grant execute on function public.import_noon_catalog(public.price_source, text, text, jsonb, jsonb)             to authenticated;
grant execute on function public.set_user_role(uuid, public.app_role, boolean)                                  to authenticated;

-- System-only functions (engine / scheduled jobs): service_role only.
-- They also verify the caller inside (require_system), so a leaked grant is not enough.
grant execute on function public.start_cost_run(public.run_trigger)                                             to service_role;
grant execute on function public.apply_cost_result(bigint, text, public.match_status, text, numeric, text, text,
                                                    integer, integer, text, integer, timestamptz, integer, text, jsonb) to service_role;
grant execute on function public.finish_cost_run(bigint, public.run_status, text)                              to service_role;
grant execute on function public.apply_noon_api_price(text, numeric)                                           to service_role;
grant execute on function public.import_noon_catalog(public.price_source, text, text, jsonb, jsonb)            to service_role;
