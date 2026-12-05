-- =====================================================================
-- Tests for 0024: live on Noon or not + Noon's reasons, for every product (not only the live ones).
-- Runs after 16 (adds its own products L500 / L600).
-- =====================================================================
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
select set_config('request.jwt.claim.role', '', false);

do $$
declare v_run bigint; res jsonb; r record;
begin
  -- a site product that is not in Noon's live catalog
  perform public.import_noon_catalog('excel', 'own.xlsx', null, '{}',
    '[{"row_no":2,"sku":"L500","partner_sku":"PL-500","product_name":"Gauze swabs"},
      {"row_no":3,"sku":"L600","partner_sku":"PL-600","product_name":"Hair dryer"},
      {"row_no":4,"sku":"L404","partner_sku":"PL-404","product_name":"Wrong partner SKU"}]');
  v_run := public.start_noon_sync('manual');

  -- day 1: L500 not live (brand + QC), L600 live, one partner SKU Noon doesn't know
  res := public.apply_noon_listing(v_run, '2026-11-30', '[
    {"partner_sku":"PL-500","sku":"L500","noon_sku":"Z500","live":false,"is_active":true,"net_stock":0,
     "issues":[{"reason":"Brand restricted","subreason":"Brand approval needed","description":"x"}],
     "content":{"overall":"inactive","qc":"rejected","problems":["QC: صور غير واضحة","INVALID_BRAND: brand not approved"]}},
    {"partner_sku":"PL-600","sku":"L600","live":true,"is_active":true,"net_stock":12,"price":"249","issues":[]},
    {"partner_sku":"PL-404","sku":"L404","error":"مش موجود على نون (404)"}]');
  assert res->>'rows' = '3' and res->>'not_live' = '1' and res->>'live' = '1' and res->>'errors' = '1' and res->>'new' = '3', format('day 1 %s', res);
  assert not exists (select 1 from public.noon_product_changes where field in ('live', 'noon_issues')), 'first check: no history';
  select * into r from public.noon_listing_status where partner_sku = 'PL-500';
  assert r.live = false and r.net_stock = 0 and app_private.noon_issue_text(r.issues, r.content) like 'Brand restricted — Brand approval needed | %INVALID_BRAND%', format('L500 %s', r);

  -- day 2: L500 fixed and live; L600 stock issue; PL-404 still unknown (error keeps old values, no lines)
  res := public.apply_noon_listing(v_run, '2026-12-01', '[
    {"partner_sku":"PL-500","sku":"L500","live":true,"is_active":true,"net_stock":5,"issues":[]},
    {"partner_sku":"PL-600","sku":"L600","live":false,"is_active":true,"net_stock":0,
     "issues":[{"reason":"Out of stock","subreason":"No stock","description":"y"}]},
    {"partner_sku":"PL-404","sku":"L404","error":"مش موجود على نون (404)"}]');
  assert exists (select 1 from public.noon_product_changes where sku = 'L500' and field = 'live' and old_value = 'false' and new_value = 'true' and day = '2026-12-01'), 'L500 live';
  assert exists (select 1 from public.noon_product_changes where sku = 'L500' and field = 'noon_issues' and new_value is null and old_value like 'Brand restricted%'), 'L500 reasons cleared';
  assert exists (select 1 from public.noon_product_changes where sku = 'L600' and field = 'noon_issues' and new_value = 'Out of stock — No stock'), 'L600 reason';
  assert not exists (select 1 from public.noon_product_changes where sku in ('L404', 'PL-404')), 'unknown SKU: no lines';
  perform public.finish_noon_sync(v_run, 'completed', '{}');
end $$;

select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);   -- viewer
set role authenticated;
do $$
declare r record; j jsonb;
begin
  select * into r from public.search_products('{"noon_listing":"not_live"}') where sku = 'L600';
  assert found and r.noon_live = false and r.noon_issues = 'Out of stock — No stock' and r.noon_checked_at is not null, format('L600 row %s', r);
  assert not exists (select 1 from public.search_products('{"noon_listing":"not_live"}') where sku = 'L500'), 'L500 is live now';
  select * into r from public.search_products('{"noon_listing":"not_live"}') where sku = 'L404';
  assert found and r.noon_live = false and r.noon_issues like 'مش موجود على نون%', format('Noon cannot find it = a problem with its reason %s', r);
  assert not exists (select 1 from public.search_products('{"noon_listing":"not_on_noon"}') where sku = 'L500'), 'live by the offer check = on Noon';
  assert exists (select 1 from public.search_products('{"noon_listing":"not_checked"}') where sku = 'H100'), 'never checked';
  j := public.noon_product('L600');
  assert j->'listing'->>'live' = 'false' and j->'listing'->'issues'->0->>'reason' = 'Out of stock', format('page %s', j->'listing');
  assert (select count(*) from public.noon_listing_status) = 3, 'viewer reads';
  perform test.expect_error($q$select public.apply_noon_listing(1, current_date, '[]')$q$, 'permission denied');
end $$;
reset role;
select set_config('request.jwt.claim.role', '', false);

\echo 'NOON LISTING TESTS PASSED'
