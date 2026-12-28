-- Noon Smart Cost Catalog — 0131: the server's own functions (edge functions with the service key) may use any
-- account's copy; they check the person's account themselves (noon-sync-product, run-job, sync-odoo).
create or replace function public.account_request_check() returns void
language plpgsql stable security definer set search_path = public, app_private as $$
declare h json; sch text;
begin
  h := nullif(current_setting('request.headers', true), '')::json;
  sch := coalesce(h->>'accept-profile', h->>'content-profile');
  if sch is null or sch not like 'acct\_%' then return; end if;
  if coalesce(nullif(current_setting('request.jwt.claim.role', true), ''),
              (nullif(current_setting('request.jwt.claims', true), '')::json)->>'role') = 'service_role' then
    return;
  end if;
  if auth.uid() is null then raise exception 'سجّل دخول الأول' using errcode = '42501'; end if;
  if app_private.has_role(array['admin']::public.app_role[]) then return; end if;
  if not exists (select 1 from public.accounts a join public.account_access x on x.account_code = a.code
                  where a.schema_name = sch and a.active and x.profile_id = auth.uid()) then
    raise exception 'الحساب ده مش متاح ليك' using errcode = '42501';
  end if;
end $$;
revoke all on function public.account_request_check() from public;
grant execute on function public.account_request_check() to anon, authenticated, service_role;

-- may this person use this account? (the edge functions ask before they start anything for it)
create or replace function app_private.account_allowed(p_profile uuid, p_code text) returns text
language sql stable security definer set search_path = public, app_private as $$
  select a.schema_name from public.accounts a join public.profiles p on p.id = p_profile and p.active
   where a.code = lower(coalesce(nullif(p_code, ''), 'shop')) and a.active
     and (a.code = 'shop' or p.role = 'admin'
          or exists (select 1 from public.account_access x where x.profile_id = p_profile and x.account_code = a.code))
$$;
revoke all on function app_private.account_allowed(uuid, text) from public, anon, authenticated;
create or replace function public.account_allowed(p_profile uuid, p_code text) returns text
language sql stable security definer set search_path = public, app_private as $$
  select app_private.account_allowed(p_profile, p_code)
$$;
revoke all on function public.account_allowed(uuid, text) from public, anon, authenticated;
grant execute on function public.account_allowed(uuid, text) to service_role;

-- ستوركو has no contract with Noon (owner, 2026-12-28): its categories are priced on Noon's normal fees.
do $$ begin
  if to_regclass('acct_storeco.pricing_categories') is not null then
    update acct_storeco.pricing_categories set contract = null where contract is not null;
  end if;
end $$;
