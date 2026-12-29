-- Seed for the server-functions test (functions_test.py).
\set ON_ERROR_STOP 1
insert into auth.users (id, email) values
  ('00000000-0000-0000-0000-0000000000a1', 'admin@test'),
  ('00000000-0000-0000-0000-0000000000e1', 'editor@test'),       -- editor without «مزامنة منتج»
  ('00000000-0000-0000-0000-0000000000e2', 'syncer@test');       -- editor with it
update public.profiles set role = 'admin', active = true, full_name = 'المدير' where email = 'admin@test';
update public.profiles set role = 'editor', active = true, full_name = 'محرر', permissions = '{}' where email = 'editor@test';
update public.profiles set role = 'editor', active = true, full_name = 'محرر بمزامنة', permissions = array['sync_product'] where email = 'syncer@test';
-- 0137: شوب is opened only by those given it (the users here are made after the migrations)
insert into public.account_access (profile_id, account_code) select id, 'shop' from public.profiles where active and role <> 'admin' on conflict do nothing;

insert into public.products (sku, product_name, partner_sku, barcode, quantity) values
  ('E2E-1', 'منتج للاختبار', 'PS-E2E-1', '6281999000011', 5),
  ('E2E-2', 'منتج من غير Partner SKU', null, '6281999000028', 5),
  ('E2E-3', 'منتج تالت', 'PS-E2E-3', '6281999000035', 5);
