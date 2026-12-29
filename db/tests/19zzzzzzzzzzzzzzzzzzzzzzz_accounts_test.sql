-- Tests for 0130: each Noon account in its own schema; شوب untouched; who sees which account.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
select set_config('request.jwt.claim.role', '', false);

-- the account list, and storeco built by the migration
do $$
begin
  assert (select count(*) from public.accounts) >= 3, 'three accounts';
  assert (select schema_name from public.accounts where code = 'shop') = 'public', 'shop stays in public';
  assert to_regclass('acct_storeco.products') is not null, 'storeco has its own products';
  assert to_regclass('acct_storeco.app_settings') is not null, 'storeco has its own rules';
  assert to_regclass('acct_storeco_private.page_cache') is not null, 'storeco keeps its own page copies';
  assert to_regclass('acct_storeco.odoo_products') is null and to_regclass('acct_storeco.hr_employees') is null
     and to_regclass('acct_storeco.profiles') is null, 'Odoo, HR, users are shared';
  assert not exists (select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
                      where n.nspname like 'acct_storeco%' and c.relname ~ '^monitor'), 'device monitoring is shared';
  assert to_regclass('acct_mega.products') is null, 'mega waits until it is switched on';
end $$;

-- rules copied once as they are on شوب, then each account keeps its own
do $$
begin
  -- (other tests change شوب after the copy was made, so only "copied, not empty" is checked here)
  assert (select count(*) from acct_storeco.app_settings) > 0, 'rules copied';
  assert (select count(*) from acct_storeco.pricing_categories) > 0, 'pricing copied';
  assert not exists (select 1 from acct_storeco.products), 'catalog starts empty';
end $$;

-- the copied functions use the account's tables, and nothing names a شوب table
do $$
declare leak text;
begin
  select p.proname into leak from pg_proc p join pg_namespace n on n.oid = p.pronamespace
   where n.nspname in ('acct_storeco', 'acct_storeco_private')
     and p.prosrc ~ '\mpublic\.(products|noon_[a-z_]+|app_settings|pricing_[a-z_]+|team_[a-z_]+|product_[a-z_]+|cost_[a-z_]+|import_[a-z_]+)\M'
   limit 1;
  assert leak is null, format('%s still reads شوب', leak);
  assert exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                  where n.nspname = 'acct_storeco' and p.proname = 'catalog_skus'), 'catalog functions copied';
end $$;

-- data stays apart both ways
insert into acct_storeco.products (sku, product_name, barcode, unit_price, quantity, gross_cost, final_cost)
values ('ACCT-T1', 'storeco test', '777000111', 10, 1, 10, 10);
do $$
begin
  assert not exists (select 1 from public.products where sku = 'ACCT-T1'), 'storeco product not in شوب';
  update acct_storeco.app_settings set value = value where false;   -- touchable
end $$;

-- a change on شوب reaches the account on the next sync; rows are kept
alter table public.products add column acct_test_col integer;
select app_private.account_schema_sync('storeco');
do $$
begin
  assert exists (select 1 from information_schema.columns where table_schema = 'acct_storeco' and table_name = 'products'
                  and column_name = 'acct_test_col'), 'new column reached storeco';
  assert exists (select 1 from acct_storeco.products where sku = 'ACCT-T1'), 'storeco rows kept on re-sync';
end $$;
alter table public.products drop column acct_test_col;

-- who sees which account
do $$
declare admin uuid; emp uuid;
begin
  select id into admin from public.profiles where role = 'admin' and active order by created_at limit 1;
  select id into emp from public.profiles where role <> 'admin' and active order by created_at limit 1;
  if admin is null or emp is null then return; end if;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', admin::text, true);
  assert (select count(*) from public.my_accounts()) = (select count(*) from public.accounts where active), 'admin sees all';
  perform public.set_account_access(emp, array['storeco']);
  perform set_config('request.jwt.claim.sub', emp::text, true);
  -- 0137: شوب too only when given (everyone active at the change kept it)
  assert (select array_agg(code order by code) from public.my_accounts()) = array['storeco'], 'employee: only the accounts given (شوب too)';
  perform set_config('request.headers', '{"accept-profile":"acct_storeco"}', true);
  perform public.account_request_check();
  perform set_config('request.headers', '{"accept-profile":"acct_mega"}', true);
  begin
    perform public.account_request_check();
    assert false, 'mega must be refused';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.set_account_access(emp, array['mega']);
    assert false, 'only admins give accounts';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.headers', '', true);
end $$;
delete from public.account_access;
select set_config('request.jwt.claim.role', '', false);
select set_config('request.jwt.claim.sub', '', false);

-- 0131: the server's functions (service key) use any account; account_allowed answers for a person
do $$
declare emp uuid; adm uuid;
begin
  perform set_config('request.headers', '{"accept-profile":"acct_storeco"}', true);
  perform set_config('request.jwt.claim.role', 'service_role', true);
  perform set_config('request.jwt.claim.sub', '', true);
  perform public.account_request_check();
  perform set_config('request.headers', '', true);
  perform set_config('request.jwt.claim.role', '', true);
  select id into emp from public.profiles where role <> 'admin' and active order by created_at limit 1;
  select id into adm from public.profiles where role = 'admin' and active order by created_at limit 1;
  if emp is not null then
    assert public.account_allowed(emp, 'storeco') is null, 'storeco not given';
    -- 0137: شوب only when given
    delete from public.account_access where profile_id = emp;
    assert public.account_allowed(emp, 'shop') is null and public.account_allowed(emp, '') is null, 'شوب not given';
    insert into public.account_access values (emp, 'shop');
    assert public.account_allowed(emp, 'shop') = 'public' and public.account_allowed(emp, '') = 'public', 'شوب given';
  end if;
  if adm is not null then assert public.account_allowed(adm, 'storeco') = 'acct_storeco', 'admin: all'; end if;
  assert public.account_allowed(coalesce(adm, emp), 'mega') is null, 'mega is off';
end $$;
do $$ begin
  assert not exists (select 1 from acct_storeco.pricing_categories where contract is not null), 'storeco: no contract';
  assert exists (select 1 from public.pricing_categories where contract is not null), 'شوب keeps its contract';
end $$;

-- 0137: شوب's catalog objects refused to someone without شوب; shared ones (HR…) still open
do $$
declare emp uuid;
begin
  select id into emp from public.profiles where role <> 'admin' and active order by created_at limit 1;
  if emp is null then return; end if;
  delete from public.account_access where profile_id = emp;
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub', emp::text, true);
  perform set_config('request.headers', '{}', true);
  assert not exists (select 1 from public.my_accounts()), 'no account at all';
  perform set_config('request.path', '/rpc/catalog_skus', true);
  begin perform public.account_request_check(); assert false, 'catalog refused';
  exception when insufficient_privilege then null; end;
  perform set_config('request.path', '/products', true);
  begin perform public.account_request_check(); assert false, 'products refused';
  exception when insufficient_privilege then null; end;
  perform set_config('request.path', '/rpc/my_accounts', true);
  perform public.account_request_check();
  perform set_config('request.path', '/hr_employees', true);
  perform public.account_request_check();
  insert into public.account_access values (emp, 'shop');
  perform set_config('request.path', '/rpc/catalog_skus', true);
  perform public.account_request_check();
  perform set_config('request.path', '', true);
  perform set_config('request.jwt.claim.role', '', true);
  perform set_config('request.jwt.claim.sub', '', true);
end $$;
