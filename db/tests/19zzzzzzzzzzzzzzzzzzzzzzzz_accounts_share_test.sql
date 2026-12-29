-- Tests for 0132: the showroom and the open orders are counted once across the Noon accounts (شوب first).
-- Uses TR1 of the restock test: showroom 100 pieces (keeps 60 → 40 spare), an open PO of 50; شوب takes both.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
select set_config('request.jwt.claim.role', '', false);
select set_config('request.jwt.claim.sub', '', false);

do $$
begin
  assert app_private.account_here() = 'shop', 'public = شوب';
  assert acct_storeco_private.account_here() = 'storeco', 'the copy knows its account';
  -- the same product on ستوركو, same barcode, same Noon history
  insert into acct_storeco.products (sku, product_name, barcode, unit_price, quantity, gross_cost, final_cost)
  select sku, product_name, barcode, unit_price, quantity, gross_cost, final_cost from public.products where sku = 'TR1';
  insert into acct_storeco.noon_daily_stock (sku, day, qty) select sku, day, qty from public.noon_daily_stock where sku = 'TR1';
  insert into acct_storeco.noon_daily_sales (sku, day, gross_units) select sku, day, gross_units from public.noon_daily_sales where sku = 'TR1';
  insert into acct_storeco.noon_orders (item_nr, sku, item_status, order_placed_at, is_fbn)
  select 'STC-' || item_nr, sku, item_status, order_placed_at, is_fbn from public.noon_orders where sku = 'TR1';
  perform acct_storeco.refresh_movement();

  assert public.restock_claims_save() > 0, 'شوب wrote its share';
  assert (select transfer from public.odoo_showroom_claims where account_code = 'shop' and barcode = '881000001') = 40, 'شوب: 40 from the showroom';
  assert (select po_used from public.odoo_showroom_claims where account_code = 'shop' and barcode = '881000001') = 50, 'شوب: the PO';
end $$;

select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
set role authenticated;
do $$
declare r record;
begin
  select * into r from acct_storeco.restock_list(true) where sku = 'TR1';
  assert r.need_qty = 360 and r.noon_short = 350, format('storeco TR1 speed %s', r);
  assert r.showroom_qty = 60 and r.transfer_qty = 0, format('storeco: only what شوب left in the showroom %s', r);
  assert r.po_qty = 0 and r.po_used = 0 and r.buy_qty = 350, format('storeco: the PO is شوب''s %s', r);
  -- شوب's own list is unchanged
  select * into r from public.restock_list(true) where sku = 'TR1';
  assert r.showroom_qty = 100 and r.transfer_qty = 40 and r.po_used = 50, format('شوب unchanged %s', r);
end $$;
reset role;
select set_config('request.jwt.claim.role', '', false);
select set_config('request.jwt.claim.sub', '', false);
do $$ begin
  assert acct_storeco.restock_claims_save() >= 0;
  assert not exists (select 1 from public.odoo_showroom_claims where account_code = 'storeco' and barcode = '881000001' and transfer > 0), 'storeco took nothing';
end $$;
\echo 'accounts share tests passed'

-- 0133: «الكل مع بعض» for the admin, one entry per account
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$
declare j jsonb;
begin
  if not app_private.has_role(array['admin']::public.app_role[]) then return; end if;
  j := public.accounts_overview();
  assert jsonb_array_length(j) = 2, format('شوب + ستوركو %s', j);
  assert j->0->>'code' = 'shop' and j->1->>'code' = 'storeco', 'in order';
  assert j->1->'overview' ? 'sales' and not (j->1->'overview' ? 'error'), format('storeco figures %s', j->1);
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  if app_private.has_role(array['admin']::public.app_role[]) then return; end if;
  begin perform public.accounts_overview(); assert false, 'admins only';
  exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claim.role', '', false);
select set_config('request.jwt.claim.sub', '', false);

-- 0134: a notification from ستوركو has its own key, its name, a link that opens it; the checks close only their own
do $$
declare c text; u uuid := '00000000-0000-0000-0000-0000000000a1'; r record;
begin
  select code into c from public.notify_types where active order by code limit 1;
  assert c is not null and exists (select 1 from public.profiles where id = u and active), 'a notification type and the admin';
  perform app_private.notify_push(u, c, 'acct-test:1', 'عنوان', 'تفاصيل', 'product/TR1');
  perform acct_storeco_private.notify_push(u, c, 'acct-test:1', 'عنوان', 'تفاصيل', 'product/TR1');
  select * into r from public.notifications where user_id = u and key = 'storeco:acct-test:1' and resolved_at is null;
  assert found and r.account_code = 'storeco' and r.title = '[ستوركو] عنوان' and r.link = '@storeco/product/TR1', format('storeco %s', r);
  select * into r from public.notifications where user_id = u and key = 'acct-test:1' and resolved_at is null;
  assert found and r.account_code = 'shop' and r.title = 'عنوان' and r.link = 'product/TR1', format('شوب %s', r);
  -- شوب's checks (search path public) close شوب's only
  update public.notifications set resolved_at = now() where user_id = u and key like '%acct-test:1' and resolved_at is null;
  assert (select resolved_at from public.notifications where key = 'storeco:acct-test:1') is null, 'storeco''s stays open';
  assert (select resolved_at from public.notifications where key = 'acct-test:1') is not null, 'شوب''s closed';
  -- ستوركو's code closes its own
  set local search_path = acct_storeco, acct_storeco_private, public, app_private;
  update public.notifications set resolved_at = now() where key = 'storeco:acct-test:1';
  reset search_path;
  assert (select resolved_at from public.notifications where key = 'storeco:acct-test:1') is not null, 'storeco closes its own';
  delete from public.notifications where key like '%acct-test:1';
end $$;
\echo 'accounts notify tests passed'

-- 0136: the contract switch, per account
do $$
declare before jsonb;
begin
  select jsonb_object_agg(code, contract) into before from public.pricing_categories where contract is not null;
  assert app_private.pricing_contract_set(false) > 0, 'off';
  assert not exists (select 1 from public.pricing_categories where contract is not null), 'no contract on شوب';
  assert app_private.pricing_contract_set(false) = 0, 'already off';
  assert app_private.pricing_contract_set(true) > 0, 'on again';
  assert (select jsonb_object_agg(code, contract) from public.pricing_categories where contract is not null) = before, 'as it was';
  -- ستوركو never had one here: nothing to bring back
  begin perform acct_storeco_private.pricing_contract_set(true); assert false, 'nothing saved';
  exception when sqlstate 'P0001' then null; end;
  assert (select count(*) from public.pricing_change_log where field = 'contract') = 2;
end $$;

-- 0138: Excel errors and placeholders are no barcode
do $$ begin
  assert app_private.clean_barcode('#N/A') is null and app_private.clean_barcode(' #VALUE! ') is null;
  assert app_private.clean_barcode('N/A') is null and app_private.clean_barcode('-') is null and app_private.clean_barcode('0') is null;
  assert app_private.clean_barcode('6281000000011') = '6281000000011' and app_private.clean_barcode('6281000000011.0') = '6281000000011';
  assert app_private.clean_barcode('00123') = '00123', 'a real barcode starting with zeros stays';
end $$;
