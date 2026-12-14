-- =====================================================================
-- Noon Smart Cost Catalog — 0071: pricing reads the product's «سعر Noon» first (2026-12-14)
--   The pricing card («سعر نون الحالي», profit now, «بيخسر», products check) took the catalog report's active price
--   before the product's own price, so after 0070 it still showed an ended campaign's price (96.03 / 32.95).
--   Now it takes the product's «سعر Noon» (Noon's final price since 0070), and the report only when that is empty.
--   Same function as 0027 otherwise; every product's pricing is redone.
-- =====================================================================

create or replace function app_private.product_pricing_inputs(p_product_id bigint)
returns jsonb language sql stable set search_path = public, app_private as $$
  with p as (select * from public.products where id = p_product_id),
  s as (select * from public.pricing_settings where id = 1),
  o as (select * from public.product_pricing_overrides where product_id = p_product_id),
  i as (select n.* from public.noon_product_info n, p where upper(n.sku) = upper(p.sku)),
  off as (select n.* from public.noon_offers n, p where upper(n.sku) = upper(p.sku)),
  fam as (select coalesce((select family from i), (select family from off), (select category from p)) as family,
                 coalesce((select product_type from i), '') as product_type,
                 coalesce(nullif((select brand from i), ''), (select brand from off)) as brand),
  auto as (
    select coalesce((select m.category_code from public.pricing_family_map m, fam
                      where m.family = fam.family and m.product_type = fam.product_type and fam.product_type <> ''),
                    (select m.category_code from public.pricing_family_map m, fam
                      where m.family = fam.family and m.product_type = ''),
                    'other') as base_code),
  auto2 as (
    select case when lower(btrim(fam.brand)) in ('generic', 'generics') and c.generic_code is not null
                then c.generic_code else c.code end as code
      from auto join public.pricing_categories c on c.code = auto.base_code cross join fam),
  cat as (select c.* from public.pricing_categories c
           where c.code = coalesce((select category_code from o), (select code from auto2))),
  sz_auto as (select app_private.size_from_noon((select size_class from i), (select volumetric_weight from i)) as code),
  sz as (select z.* from public.pricing_sizes z
          where z.code = coalesce((select size_code from o), (select code from sz_auto), 'std_parcel_250'))
  select jsonb_build_object(
    'product_id', p.id, 'sku', p.sku, 'cost', p.final_cost, 'quantity', p.quantity, 'noon_price', coalesce(p.noon_price, (select active_price from off)),
    'family', fam.family, 'product_type', nullif(fam.product_type, ''), 'brand', fam.brand,
    'category_code', cat.code, 'category_name', cat.name_ar, 'category_auto', (select code from auto2),
    'category_source', case when (select category_code from o) is not null then 'manual' else 'auto' end,
    'r1', cat.rate_low, 'lim', cat.rate_limit, 'r2', cat.rate_high, 'portion', cat.portion,
    'contract', case when cat.contract = 'health' then 'health'
                     when coalesce((select home_contract from o), cat.contract = 'home')
                      and (now() at time zone 'Asia/Riyadh')::date >= s.home_from
                      and (now() at time zone 'Asia/Riyadh')::date < s.home_to then 'home' end,
    'home_contract', cat.contract is distinct from 'health' and coalesce((select home_contract from o), cat.contract = 'home'),
    'home_contract_source', case when (select home_contract from o) is not null then 'manual' else 'auto' end,
    'size_code', sz.code, 'size_name', sz.name_ar, 'u25', sz.fee_under, 'o25', sz.fee_over,
    'size_auto', (select code from sz_auto), 'size_class', (select size_class from i),
    'volumetric_weight', (select volumetric_weight from i),
    'size_source', case when (select size_code from o) is not null then 'manual'
                        when (select code from sz_auto) is not null then 'noon' else 'default' end,
    'vat_exempt', coalesce((select vat_exempt from o), cat.code = 'health'),
    'vat_source', case when (select vat_exempt from o) is not null then 'manual' else 'auto' end,
    'settings', to_jsonb(s))
  from p cross join s cross join fam cross join cat cross join sz
$$;

select public.refresh_pricing();
