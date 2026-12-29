-- Noon Smart Cost Catalog — 0137: شوب is opened like any other Noon account — only by those it is given to
-- (owner, 2026-12-28: «متخليش حساب شوب مفتوح للكل»). The manager (admin) still sees every account.
-- Everyone active today keeps شوب (so nobody is locked out by this change); from here on the manager gives or takes
-- it (settings → المستخدمين). Enforced by the database too: a request to one of شوب's account tables / functions
-- (not HR, notifications, users — those are shared) from someone without شوب is refused.

insert into public.account_access (profile_id, account_code)
select p.id, 'shop' from public.profiles p where p.active and p.role <> 'admin'
on conflict do nothing;

create or replace function public.my_accounts()
returns table (code text, name_ar text, schema_name text, active boolean, ready boolean)
language sql stable security definer set search_path = public, app_private as $$
  select a.code, a.name_ar, a.schema_name, a.active,
         (a.schema_name = 'public' or exists (select 1 from pg_namespace where nspname = a.schema_name))
    from public.accounts a
   where app_private.is_active_member()
     and a.active
     and (app_private.has_role(array['admin']::public.app_role[])
          or exists (select 1 from public.account_access x where x.profile_id = auth.uid() and x.account_code = a.code))
   order by a.sort
$$;

create or replace function app_private.account_allowed(p_profile uuid, p_code text) returns text
language sql stable security definer set search_path = public, app_private as $$
  select a.schema_name from public.accounts a join public.profiles p on p.id = p_profile and p.active
   where a.code = lower(coalesce(nullif(p_code, ''), 'shop')) and a.active
     and (p.role = 'admin'
          or exists (select 1 from public.account_access x where x.profile_id = p_profile and x.account_code = a.code))
$$;

-- is this name one of an account's own objects (a catalog / Noon table or function, not a shared one)?
create or replace function app_private.is_account_object(p_name text) returns boolean
language sql stable security definer set search_path = pg_catalog as $$
  with s as (select a.schema_name from public.accounts a
              where a.schema_name <> 'public' and exists (select 1 from pg_namespace n where n.nspname = a.schema_name)
              order by a.sort limit 1)
  select exists (select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace, s
                  where n.nspname = s.schema_name and c.relname = p_name)
      or exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace, s
                  where n.nspname = s.schema_name and p.proname = p_name)
$$;
revoke all on function app_private.is_account_object(text) from public, anon, authenticated;

create or replace function public.account_request_check() returns void
language plpgsql stable security definer set search_path = public, app_private as $$
declare h json; sch text; obj text;
begin
  if coalesce(nullif(current_setting('request.jwt.claim.role', true), ''),
              (nullif(current_setting('request.jwt.claims', true), '')::json)->>'role') = 'service_role' then
    return;
  end if;
  h := nullif(current_setting('request.headers', true), '')::json;
  sch := coalesce(h->>'accept-profile', h->>'content-profile');
  if sch is not null and sch like 'acct\_%' then
    if auth.uid() is null then raise exception 'سجّل دخول الأول' using errcode = '42501'; end if;
    if app_private.has_role(array['admin']::public.app_role[]) then return; end if;
    if not exists (select 1 from public.accounts a join public.account_access x on x.account_code = a.code
                    where a.schema_name = sch and a.active and x.profile_id = auth.uid()) then
      raise exception 'الحساب ده مش متاح ليك' using errcode = '42501';
    end if;
    return;
  end if;
  -- شوب (public): its account objects only for those who have شوب
  if auth.uid() is null or app_private.has_role(array['admin']::public.app_role[]) then return; end if;
  if exists (select 1 from public.account_access x where x.profile_id = auth.uid() and x.account_code = 'shop') then return; end if;
  obj := regexp_replace(coalesce(current_setting('request.path', true), ''), '^/?(rpc/)?', '');
  obj := split_part(obj, '/', 1);
  if obj <> '' and app_private.is_account_object(obj) then
    raise exception 'حساب شوب مش متاح ليك' using errcode = '42501';
  end if;
end $$;
revoke all on function public.account_request_check() from public;
grant execute on function public.account_request_check() to anon, authenticated, service_role;
