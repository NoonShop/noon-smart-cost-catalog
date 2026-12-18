-- Tests for 0078: every Noon problem by name, with what to do
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
select set_config('request.jwt.claim.role', 'service_role', false);
insert into public.products (sku, partner_sku, product_name, unit_price, gross_cost, final_cost, noon_price) values
  ('ZPR1', 'ZPR-1', 'problem product', 10, 10, 10, 30), ('ZPR2', 'ZPR-2', 'clean product', 10, 10, 10, 30);
insert into public.noon_listing_status (partner_sku, sku, live, issues, content, checked_at) values
  ('ZPR-1', 'ZPR1', false, '[{"reason":"Stock Issues","subreason":"No Stock","description":"no sellable stock"},{"reason":"Brand Catalog Gated"}]',
   '{"problems":["QC مرفوض: BRAND_MISMATCH","صورة 1: BLURRY"]}', now()),
  ('ZPR-2', 'ZPR2', true, '[]', null, now());
insert into public.noon_daily_stock (sku, day, qty, types) values
  ('ZPR1', current_date - 1, 9, '{"saleable": 0, "Customer Returns": 4, "ASN Inbound QC Fail": 5}'),
  ('ZPR2', current_date - 1, 6, '{"saleable": 6}');
do $$ begin
  assert public.apply_noon_content_checks('[{"partner_sku":"ZPR-2","sku":"ZPR2","summary":{"problems":["خانة ناقصة: size"]}}]') = 1;
end $$;
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare j jsonb; ks text[];
begin
  j := public.product_noon_problems('zpr1');
  select array_agg(x->>'k' order by ord) into ks from jsonb_array_elements(j->'problems') with ordinality t(x, ord);
  assert ks = array['stock_issue', 'brand_gated', 'content_brand', 'image', 'returns', 'inbound_qc'], ks::text;
  assert (select (x->>'qty')::int from jsonb_array_elements(j->'problems') x where x->>'k' = 'returns') = 4;
  assert (j->'problems'->0->>'fix') is not null and (j->'problems'->0->>'noon') like 'Stock Issues%', j::text;
  assert (j->>'saleable')::int = 0;
  -- a live product: its content check from noon_content_checks
  assert (public.product_noon_problems('ZPR2')->'problems'->0->>'k') = 'fields';
  assert (select count(*) from public.noon_problems() where sku in ('ZPR1', 'ZPR2')) = 2;
  assert (public.product_noon_prices('ZPR2')->>'kind') is null;
end $$;
select set_config('request.jwt.claim.role', '', false);
reset role;
\echo 'noon problems tests passed'
