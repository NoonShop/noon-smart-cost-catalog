-- Noon Smart Cost Catalog — 0130: several Noon accounts on one site (owner, 2026-12-28)
--
-- شوب stays exactly where it is (schema public). Every other account gets a schema of its own — acct_<code> for
-- what lives in public, acct_<code>_private for what lives in app_private — holding its OWN copy of everything that
-- belongs to an account: the catalog (products, costs, pieces, discounts, imports, cost review), the Noon data
-- (sales, stock, orders, fees, prices, problems, content), the pricing settings and every rule (app_settings),
-- restock / stock decisions, the team's tasks, the kept page copies. Shared by all accounts and never copied:
-- Odoo (odoo_*), HR (hr_*), device monitoring (monitor*), users (profiles, user_*), notifications and push, backups, the account list itself.
--
-- app_private.account_schema_sync(code) builds / refreshes an account's schemas from public: tables are created and
-- get new columns (their rows are never touched), and every view, type, function, trigger and policy is rebuilt from
-- the current public definition with the account's objects swapped in. So a change made once in public reaches every
-- account the next time app_private.accounts_sync() runs (the migration workflow runs it after each migration).
-- The first build copies the rules and settings as they are on شوب today (owner: same rules to start, then each
-- account its own).
--
-- Who sees an account: admins all; others the accounts given to them (account_access). PostgREST calls
-- public.account_request_check() before every request (set by app_private.pgrst_pre_config): a request to an account's schema
-- from someone without that account is refused.

create table if not exists public.accounts (
  code        text primary key check (code ~ '^[a-z][a-z0-9]{1,20}$'),
  name_ar     text not null,
  schema_name text not null unique,
  platform    text not null default 'noon',
  secret_name text,                        -- the GitHub secret holding the account's Noon key
  active      boolean not null default true,
  sort        integer not null default 100,
  created_at  timestamptz not null default now()
);
create table if not exists public.account_access (
  profile_id   uuid not null references public.profiles(id) on delete cascade,
  account_code text not null references public.accounts(code) on delete cascade,
  primary key (profile_id, account_code)
);
alter table public.accounts enable row level security;
alter table public.account_access enable row level security;
do $$ begin
  if not exists (select 1 from pg_policies where tablename = 'accounts' and policyname = 'members_read') then
    create policy members_read on public.accounts for select to authenticated using ((select app_private.is_active_member()));
  end if;
  if not exists (select 1 from pg_policies where tablename = 'account_access' and policyname = 'own_or_admin') then
    create policy own_or_admin on public.account_access for select to authenticated
      using (profile_id = auth.uid() or app_private.has_role(array['admin']::public.app_role[]));
  end if;
end $$;
revoke all on public.accounts, public.account_access from anon, authenticated;
grant select on public.accounts, public.account_access to authenticated;

insert into public.accounts (code, name_ar, schema_name, secret_name, active, sort) values
  ('shop',    'شوب',    'public',       'NOON_CREDENTIALS_JSON',         true,  1),
  ('storeco', 'ستوركو', 'acct_storeco', 'NOON_CREDENTIALS_JSON_STORECO', true,  2),
  ('mega',    'ميجا',   'acct_mega',    'NOON_CREDENTIALS_JSON_MEGA',    false, 3)   -- on when its key is in
on conflict (code) do nothing;

-- ------------------------------------------------------------------ what belongs to an account
create or replace function app_private.account_shared(p_ns text, p_name text) returns boolean
language sql immutable as $$
  -- device monitoring is shared too (monitor*), in both schemas
  select p_name ~ '^monitor'
      or case when p_ns = 'app_private' then p_name in ('hr_tick_state', 'push_keys')
              else p_name ~ '^(hr_|notif|notify_|push_|user_|odoo_)'
                   or p_name in ('profiles', 'db_backups', 'accounts', 'account_access') end
$$;

-- the account schemas' names (public / app_private for شوب)
create or replace function app_private.account_schemas(p_code text, out pub text, out priv text)
language sql stable as $$
  select a.schema_name, case when a.schema_name = 'public' then 'app_private' else a.schema_name || '_private' end
    from public.accounts a where a.code = p_code
$$;

-- ------------------------------------------------------------------ build / refresh one account's schemas
create or replace function app_private.account_schema_sync(p_code text)
returns jsonb language plpgsql security definer set search_path = pg_catalog as $$
declare
  s record; pub text; priv text; fresh boolean;
  r record; cc record; t text; sql text; cnt int;
  pub_names text[]; priv_names text[]; fn_pub text[]; fn_priv text[];
  re_pub text; re_priv text; re_any text;
  pend text[]; nxt text[]; errs text[]; i int; pass int;
  made jsonb := '{}';
begin
  select * into s from app_private.account_schemas(p_code);
  pub := s.pub; priv := s.priv;
  if pub is null then raise exception 'حساب مش معروف: %', p_code; end if;
  if pub = 'public' then return jsonb_build_object('account', p_code, 'note', 'شوب هو الأصل'); end if;
  perform set_config('check_function_bodies', 'off', true);
  fresh := not exists (select 1 from pg_namespace where nspname = pub);
  execute format('create schema if not exists %I', pub);
  execute format('create schema if not exists %I', priv);
  execute format('grant usage on schema %I to anon, authenticated, service_role', pub);
  execute format('grant usage on schema %I to authenticated, service_role', priv);

  -- 1. the account's tables, views and composite types (by name, in public and app_private)
  create temp table if not exists _acct_obj (ns text, name text, kind text) on commit drop;
  truncate _acct_obj;
  insert into _acct_obj
  select n.nspname, c.relname, case c.relkind when 'v' then 'view' else 'table' end
    from pg_class c join pg_namespace n on n.oid = c.relnamespace
   where n.nspname in ('public', 'app_private') and c.relkind in ('r', 'p', 'v')
     and not app_private.account_shared(n.nspname, c.relname);
  insert into _acct_obj
  select n.nspname, ty.typname, 'type'
    from pg_type ty join pg_namespace n on n.oid = ty.typnamespace join pg_class c on c.oid = ty.typrelid
   where n.nspname in ('public', 'app_private') and ty.typtype = 'c' and c.relkind = 'c';

  -- 2. the functions that touch them (directly or through each other), found by name, qualified or not
  loop
    select array_agg(name order by length(name) desc) into pub_names from _acct_obj where ns = 'public';
    select array_agg(name order by length(name) desc) into priv_names from _acct_obj where ns = 'app_private';
    re_any := '\m(' || array_to_string(array(select distinct name from _acct_obj order by 1), '|') || ')\M';
    insert into _acct_obj
    select distinct n.nspname, p.proname, 'function'
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname in ('public', 'app_private') and p.prokind in ('f', 'p')
       and not app_private.account_shared(n.nspname, p.proname)
       and p.proname not in ('account_shared', 'account_schemas', 'account_schema_sync', 'accounts_sync',
                             'account_request_check', 'my_accounts', 'set_account_access', 'account_objects')
       and not exists (select 1 from _acct_obj o where o.ns = n.nspname and o.name = p.proname)
       and (p.prosrc ~ re_any or pg_get_function_result(p.oid) ~ re_any or pg_get_function_arguments(p.oid) ~ re_any);
    get diagnostics cnt = row_count;
    exit when cnt = 0;
  end loop;
  select array_agg(name order by length(name) desc) into pub_names from _acct_obj where ns = 'public';
  select array_agg(name order by length(name) desc) into priv_names from _acct_obj where ns = 'app_private';
  re_pub := '\mpublic\.(' || array_to_string(pub_names, '|') || ')\M';
  re_priv := '\mapp_private\.(' || array_to_string(priv_names, '|') || ')\M';

  -- 3. clear what is rebuilt every time (functions, views, types; triggers and policies go with them)
  for r in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            where n.nspname in (pub, priv) loop
    execute format('drop function if exists %s cascade', r.sig);
  end loop;
  for r in select n.nspname, c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
            where n.nspname in (pub, priv) and c.relkind = 'v' loop
    execute format('drop view if exists %I.%I cascade', r.nspname, r.relname);
  end loop;
  for r in select n.nspname, ty.typname from pg_type ty join pg_namespace n on n.oid = ty.typnamespace
            join pg_class c on c.oid = ty.typrelid where n.nspname in (pub, priv) and ty.typtype = 'c' and c.relkind = 'c' loop
    execute format('drop type if exists %I.%I cascade', r.nspname, r.typname);
  end loop;
  for r in select schemaname, tablename, policyname from pg_policies where schemaname in (pub, priv) loop
    execute format('drop policy if exists %I on %I.%I', r.policyname, r.schemaname, r.tablename);
  end loop;

  -- 4. tables: made once (with their indexes, checks, defaults), then only new columns are added
  for r in select o.ns, o.name from _acct_obj o where o.kind = 'table' loop
    t := case r.ns when 'public' then pub else priv end;
    if to_regclass(format('%I.%I', t, r.name)) is null then
      execute format('create table %I.%I (like %I.%I including all)', t, r.name, r.ns, r.name);
    else
      for cc in select a.attname, format_type(a.atttypid, a.atttypmod) as typ, pg_get_expr(d.adbin, d.adrelid) as def
                 from pg_attribute a left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum
                where a.attrelid = format('%I.%I', r.ns, r.name)::regclass and a.attnum > 0 and not a.attisdropped
                  and not exists (select 1 from pg_attribute b where b.attrelid = format('%I.%I', t, r.name)::regclass
                                   and b.attname = a.attname and not b.attisdropped) loop
        execute format('alter table %I.%I add column %I %s%s', t, r.name, cc.attname, cc.typ,
                       case when cc.def is not null then ' default ' || cc.def else '' end);
      end loop;
    end if;
  end loop;
  -- foreign keys between the account's own tables (and to shared ones), copied with the names swapped
  for r in select o.ns, o.name, con.conname, pg_get_constraintdef(con.oid) as def
             from _acct_obj o join pg_constraint con on con.conrelid = format('%I.%I', o.ns, o.name)::regclass
            where o.kind = 'table' and con.contype = 'f' loop
    t := case r.ns when 'public' then pub else priv end;
    if not exists (select 1 from pg_constraint where conrelid = format('%I.%I', t, r.name)::regclass and conname = r.conname) then
      sql := regexp_replace(regexp_replace(r.def, re_pub, pub || '.\1', 'g'), re_priv, priv || '.\1', 'g');
      begin
        execute format('alter table %I.%I add constraint %I %s', t, r.name, r.conname, sql);
      exception when others then errs := array_append(errs, format('fk %s.%s: %s', r.name, r.conname, sqlerrm));
      end;
    end if;
  end loop;

  -- 5. types, functions and views, rewritten; created in passes until all stand (they depend on each other)
  pend := array[]::text[];
  for r in select n.nspname, ty.typname, c.oid as rel from pg_type ty join pg_namespace n on n.oid = ty.typnamespace
            join pg_class c on c.oid = ty.typrelid
            join _acct_obj o on o.ns = n.nspname and o.name = ty.typname and o.kind = 'type' loop
    sql := format('create type %I.%I as (%s)', case r.nspname when 'public' then pub else priv end, r.typname,
                  (select string_agg(format('%I %s', a.attname, format_type(a.atttypid, a.atttypmod)), ', ' order by a.attnum)
                     from pg_attribute a where a.attrelid = r.rel and a.attnum > 0 and not a.attisdropped));
    pend := pend || regexp_replace(regexp_replace(sql, re_pub, pub || '.\1', 'g'), re_priv, priv || '.\1', 'g');
  end loop;
  for r in select p.oid from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            join _acct_obj o on o.ns = n.nspname and o.name = p.proname and o.kind = 'function' loop
    sql := pg_get_functiondef(r.oid);
    sql := regexp_replace(regexp_replace(sql, re_pub, pub || '.\1', 'g'), re_priv, priv || '.\1', 'g');
    -- the function's own name, and unqualified names found first in the account's schemas
    sql := regexp_replace(sql, '^CREATE OR REPLACE (FUNCTION|PROCEDURE) (public|app_private)\.',
                          'CREATE OR REPLACE \1 ' || case when sql ~ '^CREATE OR REPLACE (FUNCTION|PROCEDURE) public\.' then pub else priv end || '.');
    sql := regexp_replace(sql, 'SET search_path TO ([^\n]*)', 'SET search_path TO ' || quote_ident(pub) || ', ' || quote_ident(priv) || ', \1');
    pend := pend || sql;
  end loop;
  for r in select o.ns, o.name, pg_get_viewdef(format('%I.%I', o.ns, o.name)::regclass, true) as def
             from _acct_obj o where o.kind = 'view' loop
    sql := format('create view %I.%I as %s', case r.ns when 'public' then pub else priv end, r.name, r.def);
    pend := pend || regexp_replace(regexp_replace(sql, re_pub, pub || '.\1', 'g'), re_priv, priv || '.\1', 'g');
  end loop;
  for pass in 1..6 loop
    nxt := array[]::text[]; errs := array[]::text[];
    for i in 1..coalesce(array_length(pend, 1), 0) loop
      begin
        execute pend[i];
      exception when others then nxt := nxt || pend[i]; errs := errs || left(sqlerrm, 200);
      end;
    end loop;
    exit when coalesce(array_length(nxt, 1), 0) = 0 or coalesce(array_length(nxt, 1), 0) = coalesce(array_length(pend, 1), 0);
    pend := nxt;
  end loop;
  if coalesce(array_length(nxt, 1), 0) > 0 then
    raise exception 'نسخ الحساب %: % تعريف ماتعملش — أولهم: % — %', p_code, array_length(nxt, 1), left(nxt[1], 160), errs[1];
  end if;

  -- 6. same rights as شوب: table and function grants, row security and its policies, triggers
  for r in select o.ns, o.name, o.kind from _acct_obj o where o.kind in ('table', 'view') loop
    t := case r.ns when 'public' then pub else priv end;
    execute format('revoke all on %I.%I from anon, authenticated', t, r.name);
    for cc in select rl.r as rol, pv.p as priv_name from unnest(array['anon', 'authenticated', 'service_role']) rl(r),
                    unnest(array['select', 'insert', 'update', 'delete']) pv(p)
              where has_table_privilege(rl.r, format('%I.%I', r.ns, r.name), pv.p) loop
      execute format('grant %s on %I.%I to %I', cc.priv_name, t, r.name, cc.rol);
    end loop;
    if r.kind = 'table' then
      if (select relrowsecurity from pg_class where oid = format('%I.%I', r.ns, r.name)::regclass) then
        execute format('alter table %I.%I enable row level security', t, r.name);
      end if;
      for cc in select * from pg_policies where schemaname = r.ns and tablename = r.name loop
        sql := format('create policy %I on %I.%I as %s for %s to %s%s%s', cc.policyname, t, r.name, cc.permissive, cc.cmd,
                      array_to_string(cc.roles, ', '),
                      case when cc.qual is not null then ' using (' || cc.qual || ')' else '' end,
                      case when cc.with_check is not null then ' with check (' || cc.with_check || ')' else '' end);
        execute regexp_replace(regexp_replace(sql, re_pub, pub || '.\1', 'g'), re_priv, priv || '.\1', 'g');
      end loop;
      for cc in select tg.tgname, pg_get_triggerdef(tg.oid) as def from pg_trigger tg
                where tg.tgrelid = format('%I.%I', r.ns, r.name)::regclass and not tg.tgisinternal loop
        if not exists (select 1 from pg_trigger where tgrelid = format('%I.%I', t, r.name)::regclass and tgname = cc.tgname) then
          execute regexp_replace(regexp_replace(cc.def, re_pub, pub || '.\1', 'g'), re_priv, priv || '.\1', 'g');
        end if;
      end loop;
    end if;
  end loop;
  for r in select p.oid, p.proname, n.nspname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
            join _acct_obj o on o.ns = n.nspname and o.name = p.proname and o.kind = 'function' loop
    t := case r.nspname when 'public' then pub else priv end;
    for cc in select q.oid::regprocedure as sig from pg_proc q join pg_namespace m on m.oid = q.pronamespace
              where m.nspname = t and q.proname = r.proname
                and pg_get_function_identity_arguments(q.oid) =
                    regexp_replace(regexp_replace(pg_get_function_identity_arguments(r.oid), re_pub, pub || '.\1', 'g'), re_priv, priv || '.\1', 'g') loop
      execute format('revoke all on function %s from public, anon, authenticated', cc.sig);
      if has_function_privilege('anon', r.oid, 'execute') then execute format('grant execute on function %s to anon', cc.sig); end if;
      if has_function_privilege('authenticated', r.oid, 'execute') then execute format('grant execute on function %s to authenticated', cc.sig); end if;
      execute format('grant execute on function %s to service_role', cc.sig);
    end loop;
  end loop;

  -- 7. the first time: the rules and settings exactly as شوب has them today (then each account keeps its own)
  if fresh then
    for r in select unnest(array['app_settings', 'pricing_settings', 'pricing_categories', 'pricing_sizes',
                                 'pricing_family_map', 'column_mappings', 'team_sections']) as name loop
      if to_regclass('public.' || r.name) is not null then
        execute format('insert into %I.%I overriding system value select * from public.%I on conflict do nothing', pub, r.name, r.name);
        -- identity / serial counters continue after the copied rows
        for cc in select a.attname from pg_attribute a
                   where a.attrelid = format('%I.%I', pub, r.name)::regclass and a.attnum > 0 and not a.attisdropped
                     and pg_get_serial_sequence(format('%I.%I', pub, r.name), a.attname) is not null loop
          execute format('select setval(%L, greatest((select coalesce(max(%I), 0) from %I.%I), 1))',
                         pg_get_serial_sequence(format('%I.%I', pub, r.name), cc.attname), cc.attname, pub, r.name);
        end loop;
      end if;
    end loop;
  end if;

  select count(*) into cnt from _acct_obj;
  return jsonb_build_object('account', p_code, 'schema', pub, 'objects', cnt, 'fresh', fresh,
    'functions', (select count(*) from pg_proc p join pg_namespace m on m.oid = p.pronamespace where m.nspname in (pub, priv)),
    'tables', (select count(*) from pg_class c join pg_namespace m on m.oid = c.relnamespace where m.nspname in (pub, priv) and c.relkind = 'r'),
    'fk_skipped', coalesce(array_length(errs, 1), 0));
end $$;
revoke all on function app_private.account_schema_sync(text) from public, anon, authenticated;

-- every active account (the migration workflow calls it after each migration; PostgREST reloads after)
create or replace function app_private.accounts_sync() returns jsonb
language plpgsql security definer set search_path = pg_catalog as $$
declare a record; out jsonb := '[]';
begin
  for a in select code from public.accounts where active and schema_name <> 'public' order by sort loop
    out := out || app_private.account_schema_sync(a.code);
  end loop;
  perform pg_notify('pgrst', 'reload config');
  perform pg_notify('pgrst', 'reload schema');
  return out;
end $$;
revoke all on function app_private.accounts_sync() from public, anon, authenticated;

-- ------------------------------------------------------------------ who sees which account
create or replace function public.my_accounts()
returns table (code text, name_ar text, schema_name text, active boolean, ready boolean)
language sql stable security definer set search_path = public, app_private as $$
  select a.code, a.name_ar, a.schema_name, a.active,
         (a.schema_name = 'public' or exists (select 1 from pg_namespace where nspname = a.schema_name))
    from public.accounts a
   where app_private.is_active_member()
     and a.active
     and (a.code = 'shop'
          or app_private.has_role(array['admin']::public.app_role[])
          or exists (select 1 from public.account_access x where x.profile_id = auth.uid() and x.account_code = a.code))
   order by a.sort
$$;
revoke all on function public.my_accounts() from public, anon;
grant execute on function public.my_accounts() to authenticated;

create or replace function public.set_account_access(p_profile uuid, p_codes text[])
returns void language plpgsql security definer set search_path = public, app_private as $$
begin
  if not app_private.has_role(array['admin']::public.app_role[]) then
    raise exception 'ليس لديك صلاحية' using errcode = '42501';
  end if;
  delete from public.account_access where profile_id = p_profile;
  insert into public.account_access (profile_id, account_code)
  select p_profile, c from unnest(coalesce(p_codes, '{}')) c where exists (select 1 from public.accounts a where a.code = c);
end $$;
revoke all on function public.set_account_access(uuid, text[]) from public, anon;
grant execute on function public.set_account_access(uuid, text[]) to authenticated;

-- the names that live in an account's own schema (the site sends those calls to the chosen account)
create or replace function public.account_objects()
returns jsonb language sql stable security definer set search_path = pg_catalog as $$
  select jsonb_build_object(
    'functions', coalesce((select jsonb_agg(distinct p.proname) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                            where n.nspname = (select schema_name from public.accounts where code = 'storeco')), '[]'),
    'tables', coalesce((select jsonb_agg(distinct c.relname) from pg_class c join pg_namespace n on n.oid = c.relnamespace
                         where n.nspname = (select schema_name from public.accounts where code = 'storeco') and c.relkind in ('r', 'v')), '[]'))
$$;
revoke all on function public.account_objects() from public, anon;
grant execute on function public.account_objects() to authenticated;

-- PostgREST asks this before every request: an account's schema only for those who have the account
create or replace function public.account_request_check() returns void
language plpgsql stable security definer set search_path = public, app_private as $$
declare h json; sch text;
begin
  h := nullif(current_setting('request.headers', true), '')::json;
  sch := coalesce(h->>'accept-profile', h->>'content-profile');
  if sch is null or sch not like 'acct\_%' then return; end if;
  if auth.uid() is null then raise exception 'سجّل دخول الأول' using errcode = '42501'; end if;
  if app_private.has_role(array['admin']::public.app_role[]) then return; end if;
  if not exists (select 1 from public.accounts a join public.account_access x on x.account_code = a.code
                  where a.schema_name = sch and a.active and x.profile_id = auth.uid()) then
    raise exception 'الحساب ده مش متاح ليك' using errcode = '42501';
  end if;
end $$;
revoke all on function public.account_request_check() from public;
grant execute on function public.account_request_check() to anon, authenticated, service_role;

-- PostgREST reads its schema list and the access check from here on every start / 'reload config'
-- (PGRST_DB_PRE_CONFIG in deploy/docker-compose.noon.yml), so a new account needs no server change.
create or replace function app_private.pgrst_pre_config() returns void
language sql stable security definer set search_path = pg_catalog as $$
  select set_config('pgrst.db_schemas',
           'public, storage, graphql_public' || coalesce((select string_agg(', ' || a.schema_name, '' order by a.sort)
              from public.accounts a where a.active and a.schema_name <> 'public'
               and exists (select 1 from pg_namespace n where n.nspname = a.schema_name)), ''), true),
         set_config('pgrst.db_pre_request', 'public.account_request_check', true)
$$;
revoke all on function app_private.pgrst_pre_config() from public, anon, authenticated;
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'authenticator') then
    grant usage on schema app_private to authenticator;
    grant execute on function app_private.pgrst_pre_config() to authenticator;
  end if;
end $$;

select app_private.accounts_sync();
