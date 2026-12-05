-- =====================================================================
-- Noon Smart Cost Catalog — 0027: the Shop home contract leaves out anything with a plug
--
-- Owner (2026-12-01): the home contract covers everything household EXCEPT devices with a plug, which are
-- priced normally (Noon's commission + FBN fee). Small home appliances are already outside it (their own
-- category). A product can now be put inside / outside the home contract by hand (null = by its category),
-- with the "edit product details" permission, logged like the other corrections. Nothing is deleted.
-- First use: the Duracell battery charger (plugs in) is taken out of the home contract.
-- =====================================================================

alter table public.product_pricing_overrides add column home_contract boolean;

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
    'product_id', p.id, 'sku', p.sku, 'cost', p.final_cost, 'quantity', p.quantity, 'noon_price', coalesce((select active_price from off), p.noon_price),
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

drop function public.set_product_pricing(text, text, text, boolean);
create or replace function public.set_product_pricing(p_sku text, p_category text, p_size text, p_vat_exempt boolean,
                                                    p_home_contract boolean)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare v_uid uuid := app_private.require_permission('edit_details'); v_id bigint; o public.product_pricing_overrides;
begin
  select id into v_id from public.products where sku = p_sku;
  if v_id is null then raise exception 'المنتج غير موجود' using errcode = 'P0002'; end if;
  if p_category is not null and not exists (select 1 from public.pricing_categories where code = p_category) then
    raise exception 'فئة غير معروفة' using errcode = '22023';
  end if;
  if p_size is not null and not exists (select 1 from public.pricing_sizes where code = p_size) then
    raise exception 'حجم غير معروف' using errcode = '22023';
  end if;
  select * into o from public.product_pricing_overrides where product_id = v_id;
  insert into public.pricing_change_log (product_id, field, old_value, new_value, changed_by)
  select v_id, f, a, b, v_uid from (values
      ('category', o.category_code, p_category),
      ('size', o.size_code, p_size),
      ('vat_exempt', o.vat_exempt::text, p_vat_exempt::text),
      ('home_contract', o.home_contract::text, p_home_contract::text)) x(f, a, b)
   where a is distinct from b;
  insert into public.product_pricing_overrides as t (product_id, category_code, size_code, vat_exempt, home_contract,
                                                         updated_by, updated_at)
  values (v_id, p_category, p_size, p_vat_exempt, p_home_contract, v_uid, now())
  on conflict (product_id) do update set category_code = excluded.category_code, size_code = excluded.size_code,
    vat_exempt = excluded.vat_exempt, home_contract = excluded.home_contract, updated_by = excluded.updated_by, updated_at = excluded.updated_at;
  perform app_private.refresh_product_price(v_id);
  return public.product_pricing(p_sku);
end $$;

revoke all on function public.set_product_pricing(text, text, text, boolean, boolean) from public, anon;
grant execute on function public.set_product_pricing(text, text, text, boolean, boolean) to authenticated;

-- the battery charger plugs in → outside the home contract (by the system, logged)
with p as (select id from public.products where upper(sku) = 'Z6505D3FFFE8E080C182CZ-1'),
ins as (
  insert into public.product_pricing_overrides as t (product_id, home_contract, updated_at)
  select id, false, now() from p
  on conflict (product_id) do update set home_contract = false, updated_at = now()
  returning product_id)
insert into public.pricing_change_log (product_id, field, old_value, new_value, changed_by)
select product_id, 'home_contract', null, 'false', null from ins;

select app_private.refresh_product_price(id) from public.products where upper(sku) = 'Z6505D3FFFE8E080C182CZ-1';
