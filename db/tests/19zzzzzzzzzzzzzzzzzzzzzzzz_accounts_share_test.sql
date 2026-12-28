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
