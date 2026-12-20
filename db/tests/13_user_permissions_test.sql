-- =====================================================================
-- Tests for 0015: editor permissions, admin user management, access log
-- Runs after 10..12 (reuses their users: admin a1, editor e1, viewer f1 and helpers).
-- =====================================================================
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;

insert into public.products (sku, product_name, barcode, quantity) values ('P100', 'Perm test', '6281000000555', 1);
insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000e2', 'editor2@test');
update public.profiles set role = 'editor', active = true where email = 'editor2@test';

do $$
begin
  -- existing / promoted editors keep every permission they had before
  -- (0043: every permission except «يتابع ويدير كل مهام الفريق», which the admin gives by hand;
  --  0075: and none of the monitor_* ones)
  assert (select permissions = array(select x from unnest(app_private.all_permissions()) x
                                      where x <> 'team_manage' and x not like 'monitor\_%' and x not like 'hr\_%')
            from public.profiles where email = 'editor@test'),
    'existing editor has all permissions';
end $$;

-- ---------- admin limits editor2 to quantity/discount only ----------
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;

do $$
declare p public.profiles;
begin
  p := public.set_user_access('00000000-0000-0000-0000-0000000000e2', 'editor', true,
                              array['edit_quantity_discount', 'edit_quantity_discount']);
  assert p.permissions = array['edit_quantity_discount'], 'permissions saved without duplicates';
  assert (select count(*) from public.user_access_log where user_id = p.id and action = 'changed') = 1, 'change logged';
  assert (select old_value->'permissions' @> '"import"' and new_value->'permissions' = '["edit_quantity_discount"]'
            from public.user_access_log where user_id = p.id), 'log has before/after';

  -- same values again → no new log row
  perform public.set_user_access(p.id, 'editor', true, array['edit_quantity_discount']);
  assert (select count(*) from public.user_access_log where user_id = p.id) = 1, 'no-op not logged';

  perform test.expect_error($q$select public.set_user_access('00000000-0000-0000-0000-0000000000e2', 'editor', true, array['delete_everything'])$q$,
                            'غير معروفة');
  perform test.expect_error($q$select public.set_user_access('00000000-0000-0000-0000-0000000000a1', 'editor', true, null)$q$,
                            'بنفسه');
  -- old call still works and keeps permissions
  p := public.set_user_role('00000000-0000-0000-0000-0000000000e2', 'editor', true);
  assert p.permissions = array['edit_quantity_discount'], 'set_user_role keeps permissions';

  -- user list with invitation state
  assert (select count(*) from public.list_users()) >= 4, 'admin lists users';
  assert (select permissions from public.list_users() where email = 'editor2@test') = array['edit_quantity_discount'];
end $$;

-- ---------- editor2: only quantity/discount ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e2', false);
do $$
declare p public.products;
begin
  p := public.set_product_quantity('P100', 3);
  assert p.quantity = 3, 'allowed permission works';
  p := public.set_product_discount('P100', 5, 'percent');
  assert p.discount_value = 5, 'discount allowed';
  assert public.my_permissions() = array['edit_quantity_discount'], 'own permissions';

  perform test.expect_error($q$select public.set_noon_price('P100', 10)$q$, 'ليس لديك صلاحية: تعديل سعر Noon');
  perform test.expect_error($q$select public.update_product_details('P100', null, 'X', null, null, null)$q$, 'تعديل بيانات المنتج');
  perform test.expect_error($q$select public.set_manual_cost('P100', 5)$q$, 'التكلفة اليدوية');
  perform test.expect_error($q$select public.unlock_manual_cost('P100')$q$, 'التكلفة اليدوية');
  perform test.expect_error($q$select public.import_noon_catalog('excel', 'x.xlsx', null, '{}', '[{"sku":"Z1"}]')$q$, 'استيراد');
  perform test.expect_error($q$insert into public.column_mappings (name, mapping) values ('x', '{}')$q$, 'row-level security');
  perform test.expect_error($q$select public.list_users()$q$, 'صلاحية');
  perform test.expect_error($q$select public.set_user_access('00000000-0000-0000-0000-0000000000e2', 'admin', true, null)$q$, 'صلاحية');
  perform test.expect_error($q$select * from app_private.set_noon_price_core('P100', 10)$q$, 'permission denied');
  assert (select count(*) from public.user_access_log) = 0, 'editor cannot read the access log';
end $$;

-- ---------- editor (all permissions) and viewer unchanged ----------
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e1', false);
do $$
declare p public.products;
begin
  p := public.set_noon_price('P100', 49);
  assert p.noon_price = 49, 'full editor still edits Noon price';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$
begin
  perform test.expect_error($q$select public.set_product_quantity('P100', 2)$q$, 'صلاحية');
  assert public.my_permissions() is null or public.my_permissions() = '{}', 'viewer has no permissions';
end $$;

reset role;
select set_config('request.jwt.claim.role', '', false);

-- the engine (no JWT) is not affected by permissions
do $$
begin
  perform public.set_product_quantity('P100', 1);
  assert (test.p('P100')).quantity = 1, 'engine path allowed';
end $$;

\echo 'USER PERMISSION TESTS PASSED'
