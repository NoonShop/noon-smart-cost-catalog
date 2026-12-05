-- =====================================================================
-- Noon Smart Cost Catalog — 0025: pricing (the manager's "حاسبة تسعير نون شوب", exactly)
--
-- Owner decisions (2026-11-30):
--   * The manager's calculator is the reference, number for number (health contract 25 % incl. delivery,
--     home contract 25 % + 3.5 SAR/piece Nov–Dec 2026 only, Noon's commission table, FBN size tiers, ads 4.3 %,
--     storage 1.2 %, off-platform 0.5 %, returns 1 %, ad credit 5 % on contracts, fee VAT not a cost).
--   * Every product is on Noon Shop Store.
--   * Brand: Noon says "Generic" → the "without brand" category; any other brand → "brand".
--   * Every health product is VAT-exempt; everything else 15 %.
--   * Cost = the product's final cost after discount (Odoo price without VAT × pieces − discount).
--   * Base price = lowest customer price (incl. VAT) giving the target profit (15 %) on net sales; the product
--     page also tries other % / prices without saving them. Settings: only the admin changes them.
--   * Each product's category / delivery tier / VAT is chosen automatically; editors can correct one product.
-- The price is found the same way as the calculator: the first price, cent by cent, that reaches the target
-- (solved per straight piece of the formula, then checked cent by cent around the answer → same result).
-- =====================================================================

-- ---------------------------------------------------------------------------- settings (one row)
create table public.pricing_settings (
  id              integer primary key default 1 check (id = 1),
  target_pct      numeric(6,2) not null default 15,     -- profit on net sales without VAT
  ads_pct         numeric(6,2) not null default 4.3,
  other_pct       numeric(6,2) not null default 1.2,    -- Noon storage and other fees
  offplatform_pct numeric(6,2) not null default 0.5,
  returns_pct     numeric(6,2) not null default 1,
  extra_storage   numeric(10,2) not null default 0,     -- SAR per listing
  ad_credit_pct   numeric(6,2) not null default 5,      -- health / home contracts
  health_rate     numeric(6,2) not null default 25,     -- Shop health contract, delivery included
  home_rate       numeric(6,2) not null default 25,
  home_fixed      numeric(10,2) not null default 3.5,   -- SAR per piece instead of delivery
  home_from       date not null default '2026-11-01',
  home_to         date not null default '2027-01-01',   -- first day it no longer applies
  fee_vat         boolean not null default false,       -- 15 % VAT on Noon fees counted as a cost
  updated_at      timestamptz not null default now(),
  updated_by      uuid
);
insert into public.pricing_settings default values;

-- Noon commission table (Saudi, from 2026-09-10) as in the calculator; the limit is on the customer price
create table public.pricing_categories (
  code         text primary key,
  name_ar      text not null,
  rate_low     numeric(6,2) not null,
  rate_limit   numeric(10,2),
  rate_high    numeric(6,2) not null,
  contract     text check (contract in ('health', 'home')),
  portion      boolean not null default false,   -- furniture: low rate up to the limit, high rate on the part above
  generic_code text,                             -- the "without brand" category of a "brand" category
  sort         integer not null
);
insert into public.pricing_categories (code, name_ar, rate_low, rate_limit, rate_high, contract, portion, generic_code, sort) values
  ('health',             'الصحة: مستلزمات وأجهزة طبية وتغذية صحية',              8.5,  50,   11,   'health', false, null, 1),
  ('hair_skin_brand',    'العناية بالشعر والبشرة والعناية الشخصية — ماركات',      9,    50,   12.5, null, false, 'personal_generic', 2),
  ('personal_generic',   'العناية الشخصية — منتج بدون ماركة (Generic)',          15,   null, 15,   null, false, null, 3),
  ('electric_brand',     'أجهزة العناية الشخصية الكهربائية — ماركات',            13,   null, 13,   null, false, 'electric_generic', 4),
  ('electric_generic',   'أجهزة العناية الشخصية الكهربائية — بدون ماركة',        15,   null, 15,   null, false, null, 5),
  ('fragrance',          'العطور',                                               15,   null, 15,   null, false, null, 6),
  ('cosmetics_brand',    'مستحضرات التجميل — ماركات',                            10,   null, 10,   null, false, 'cosmetics_generic', 7),
  ('cosmetics_generic',  'مستحضرات التجميل — بدون ماركة',                        15,   null, 15,   null, false, null, 8),
  ('baby',               'منتجات الأطفال',                                        8,    50,   15,   null, false, null, 9),
  ('home_cleaning',      'المنزل: التنظيف والنظافة وأدواتها',                     8,    50,   10,   'home', false, null, 10),
  ('home_decor',         'المنزل: معطرات وبخور وديكور',                           14,   null, 14,   'home', false, null, 11),
  ('home_bath',          'المنزل: مناشف ومستلزمات الحمام والمفروشات',             14,   null, 14,   'home', false, null, 12),
  ('home_improvement',   'المنزل: البطاريات والأدوات الكهربائية والتحسينات',      14,   null, 14,   'home', false, null, 13),
  ('home_kitchen',       'المنزل: القهوة والشاي وأدوات المطبخ والتخزين',          14,   null, 14,   'home', false, null, 14),
  ('home_furniture',     'المنزل: الأثاث (furniture)',                            15,   750,  10,   'home', true,  null, 15),
  ('food',               'الأغذية والمشروبات',                                    9,    null, 9,    null, false, null, 16),
  ('sports',             'الرياضة',                                               14,   null, 14,   null, false, null, 17),
  ('appliances_known',   'الأجهزة المنزلية الصغيرة — ماركات معروفة',             10,   null, 10,   null, false, 'appliances_other', 18),
  ('appliances_other',   'الأجهزة المنزلية الصغيرة — باقي الماركات',             15,   null, 15,   null, false, null, 19),
  ('mobile_accessories', 'إكسسوارات الجوال',                                      20,   50,   15,   null, false, null, 20),
  ('pets',               'الحيوانات الأليفة',                                     15,   null, 15,   null, false, null, 21),
  ('other',              'كل الفئات الأخرى',                                      14,   null, 14,   null, false, null, 22);

-- FBN delivery fee (SAR without VAT): customer price under 25 / 25 and above
create table public.pricing_sizes (
  code       text primary key,
  name_ar    text not null,
  fee_under  numeric(10,2) not null,
  fee_over   numeric(10,2) not null,
  sort       integer not null
);
insert into public.pricing_sizes (code, name_ar, fee_under, fee_over, sort) values
  ('small_envelope',   'ظرف صغير', 5.5, 7.5, 1),
  ('std_env_100',      'ظرف قياسي حتى 100 جم', 6, 8, 2),
  ('std_env_250',      'ظرف قياسي حتى 250 جم', 6.2, 8.2, 3),
  ('std_env_500',      'ظرف قياسي حتى 500 جم', 6.5, 8.5, 4),
  ('large_envelope',   'ظرف كبير', 7, 9, 5),
  ('std_parcel_250',   'طرد قياسي حتى 250 جم', 7.2, 9.2, 6),
  ('std_parcel_500',   'طرد قياسي 250–500 جم', 7.5, 9.5, 7),
  ('std_parcel_1000',  'طرد قياسي 500 جم – 1 كجم', 8, 10, 8),
  ('std_parcel_1500',  'طرد قياسي 1–1.5 كجم', 8.5, 11.5, 9),
  ('std_parcel_2000',  'طرد قياسي 1.5–2 كجم', 9, 12, 10),
  ('std_parcel_3000',  'طرد قياسي 2–3 كجم', 10, 13, 11),
  ('std_parcel_4000',  'طرد قياسي 3–4 كجم', 11, 14, 12),
  ('std_parcel_5000',  'طرد قياسي 4–5 كجم', 12, 15, 13),
  ('oversize_1000',    'طرد كبير الحجم حتى 1 كجم', 10, 14, 14),
  ('oversize_2000',    'طرد كبير الحجم 1–2 كجم', 11, 15, 15),
  ('oversize_3000',    'طرد كبير الحجم 2–3 كجم', 12, 16, 16),
  ('oversize_4000',    'طرد كبير الحجم 3–4 كجم', 13, 17, 17),
  ('oversize_5000',    'طرد كبير الحجم 4–5 كجم', 14, 18, 18);

-- Noon family (+ product type when it decides) → calculator category. product_type '' = the whole family.
create table public.pricing_family_map (
  family        text not null,
  product_type  text not null default '',
  category_code text not null references public.pricing_categories (code),
  primary key (family, product_type)
);
insert into public.pricing_family_map (family, category_code) values
  ('health_nutrition', 'health'), ('hair_personal_care', 'hair_skin_brand'), ('baby_product', 'baby'),
  ('home_decor', 'home_decor'), ('home_improvement', 'home_improvement'), ('fragrance', 'fragrance'),
  ('colour_cosmetics', 'cosmetics_brand'), ('kitchen_dining', 'home_kitchen'), ('bath', 'home_bath'),
  ('cleaning_hygiene', 'home_cleaning'), ('home_appliances', 'appliances_known'), ('sports_outdoor', 'sports'),
  ('electronic_accessories', 'mobile_accessories'), ('furniture', 'home_furniture'), ('grocery', 'food'),
  ('pet_supplies', 'pets');

-- What Noon says about each product (family, type, brand, shipment size) — filled by the daily sync
create table public.noon_product_info (
  sku               text primary key,
  family            text,
  product_type      text,
  product_subtype   text,
  brand             text,
  size_class        text,          -- FBN report: standard_envelope, large_envelope, …
  volumetric_weight numeric(10,3), -- kg (FBN report)
  longest_side      numeric(10,2),
  median_side       numeric(10,2),
  shortest_side     numeric(10,2),
  updated_at        timestamptz not null default now()
);
create index noon_product_info_usku_idx on public.noon_product_info (upper(sku));

-- one product's corrections by the team (null = automatic)
create table public.product_pricing_overrides (
  product_id    bigint primary key references public.products (id),
  category_code text references public.pricing_categories (code),
  size_code     text references public.pricing_sizes (code),
  vat_exempt    boolean,
  updated_by    uuid,
  updated_at    timestamptz not null default now()
);

do $$
declare t text;
begin
  foreach t in array array['pricing_settings', 'pricing_categories', 'pricing_sizes', 'pricing_family_map',
                           'noon_product_info', 'product_pricing_overrides'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('create policy members_read on public.%I for select to authenticated using ((select app_private.is_active_member()))', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------------- the calculator's formula
create type app_private.price_params as (
  cost float8, k float8,                                  -- k = 1.15 (VAT) or 1 (exempt)
  r1 float8, lim float8, r2 float8, portion boolean,      -- commission
  contract text, u25 float8, o25 float8,                  -- 'health' | 'home' | null; FBN fee under / from 25
  target float8, ads float8, oth float8, off float8, ret float8, stor float8, credit float8,
  flat float8, home_rate float8, home_fixed float8, v float8
);
create type app_private.price_result as (
  s float8, r float8, vat float8, rate float8, referral float8, fbn float8, stor float8, fee_vat float8,
  ads float8, credit float8, oth float8, off float8, ret float8, profit float8, margin float8, ok boolean
);

-- everything on the customer price S, as in the calculator's calc()
create or replace function app_private.price_eval(p_s float8, p app_private.price_params)
returns app_private.price_result language plpgsql immutable as $$
declare o app_private.price_result; v_rate float8; v_portion boolean; v_fees float8;
begin
  o.s := p_s;
  o.r := p_s / p.k;
  o.vat := p_s - o.r;
  v_rate := case when p.contract = 'health' then p.flat when p.contract = 'home' then p.home_rate
                 when p.lim is not null and p_s > p.lim then p.r2 else p.r1 end;
  v_portion := p.contract is null and p.portion;
  o.referral := case when v_portion
                     then greatest(least(p_s, p.lim) * p.r1 / 100 + greatest(p_s - p.lim, 0) * p.r2 / 100, 1)
                     else greatest(p_s * v_rate / 100, 1) end;
  o.rate := case when v_portion then round((o.referral / p_s * 1000)::numeric) / 10 else v_rate end;
  o.fbn := case when p.contract = 'health' then 0 when p.contract = 'home' then p.home_fixed
                when p_s < 25 then p.u25 else p.o25 end;
  o.stor := p.stor;
  v_fees := o.referral + o.fbn + p.stor;
  o.fee_vat := v_fees * (p.v - 1);
  o.ads := o.r * p.ads * p.v;
  o.credit := case when p.contract is not null then least(o.ads, p_s * p.credit * p.v) else 0 end;
  o.oth := o.r * p.oth * p.v;
  o.off := o.r * p.off;
  o.ret := o.r * p.ret;
  o.profit := o.r - (p.cost + v_fees + o.fee_vat + o.ads - o.credit + o.oth + o.off + o.ret);
  o.margin := case when o.r > 0 then o.profit / o.r else -1 end;
  o.ok := o.r > 0 and o.profit >= p.target * o.r - 1e-9;
  return o;
end $$;

-- lowest customer price (cent) reaching the target: the calculator's solve() gives the first cent from 0.01 up.
-- The formula is a straight line between its turning points (25 SAR delivery step, commission limit, minimum
-- commission 1 SAR), so each piece is solved directly and the answer is checked cent by cent → same result.
create or replace function app_private.price_solve(p app_private.price_params)
returns float8 language plpgsql immutable as $$
declare
  v_max int := floor(greatest(200, p.cost * 20 + 200) * 100)::int;
  v_bps int[] := array[1, 2500];
  v_rate float8; v_i int; v_lo int; v_hi int; v_c int; g_lo float8; g_hi float8; r app_private.price_result;
begin
  if p.cost is null then return null; end if;
  if p.lim is not null then v_bps := v_bps || (floor(p.lim * 100)::int + 1); end if;
  foreach v_rate in array array[p.r1, p.r2, p.flat, p.home_rate] loop
    if v_rate > 0 then v_bps := v_bps || ceil(10000 / v_rate)::int || floor(10000 / v_rate)::int; end if;
  end loop;
  select array_agg(distinct b order by b) into v_bps from unnest(v_bps) b where b between 1 and v_max;
  for v_i in 1 .. array_length(v_bps, 1) loop
    v_lo := v_bps[v_i];
    v_hi := case when v_i < array_length(v_bps, 1) then v_bps[v_i + 1] - 1 else v_max end;
    r := app_private.price_eval(v_lo / 100.0, p);
    if r.ok then return v_lo / 100.0; end if;
    g_lo := r.profit - p.target * r.r;
    r := app_private.price_eval(v_hi / 100.0, p);
    continue when not r.ok;
    g_hi := r.profit - p.target * r.r;
    v_c := case when v_hi > v_lo and g_hi > g_lo
                then least(v_hi, greatest(v_lo, v_lo + ceil(-g_lo / ((g_hi - g_lo) / (v_hi - v_lo)))::int))
                else v_hi end;
    while v_c > v_lo and (app_private.price_eval((v_c - 1) / 100.0, p)).ok loop v_c := v_c - 1; end loop;
    while v_c < v_hi and not (app_private.price_eval(v_c / 100.0, p)).ok loop v_c := v_c + 1; end loop;
    return v_c / 100.0;
  end loop;
  return null;
end $$;

-- the calculator's displayPrice(): nearest price ending in .45 or .95 that still reaches the target
create or replace function app_private.price_display(p_s float8, p app_private.price_params)
returns float8 language plpgsql immutable as $$
declare v_base int := floor(p_s); v_k int; v_f float8; v_c float8;
begin
  if p_s is null then return null; end if;
  for v_k in 0 .. 399 loop
    foreach v_f in array array[0.45, 0.95] loop
      v_c := round(((v_base + v_f) * 100)::numeric) / 100;
      if v_c >= p_s - 1e-9 and (app_private.price_eval(v_c, p)).ok then return v_c; end if;
    end loop;
    v_base := v_base + 1;
  end loop;
  return p_s;
end $$;

-- FBN size tier from what Noon's FBN report says (envelope / parcel / oversize + volumetric weight in kg)
create or replace function app_private.size_from_noon(p_class text, p_weight numeric)
returns text language sql immutable as $$
  select case
    when p_class is null or p_class = '' then null
    when p_class ilike 'small%envelope' then 'small_envelope'
    when p_class ilike 'large%envelope' then 'large_envelope'
    when p_class ilike '%envelope%' then
      case when p_weight is null then null when p_weight <= 0.1 then 'std_env_100' when p_weight <= 0.25 then 'std_env_250'
           else 'std_env_500' end
    when p_class ilike any (array['%oversize%', '%bulky%', '%large%parcel%', '%large%box%']) then
      case when p_weight is null then null when p_weight <= 1 then 'oversize_1000' when p_weight <= 2 then 'oversize_2000'
           when p_weight <= 3 then 'oversize_3000' when p_weight <= 4 then 'oversize_4000' else 'oversize_5000' end
    when p_class ilike any (array['%parcel%', '%box%']) then
      case when p_weight is null then null when p_weight <= 0.25 then 'std_parcel_250' when p_weight <= 0.5 then 'std_parcel_500'
           when p_weight <= 1 then 'std_parcel_1000' when p_weight <= 1.5 then 'std_parcel_1500'
           when p_weight <= 2 then 'std_parcel_2000' when p_weight <= 3 then 'std_parcel_3000'
           when p_weight <= 4 then 'std_parcel_4000' else 'std_parcel_5000' end
    else null end
$$;

-- one product's inputs: category / size / VAT (automatic unless corrected), cost, settings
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
    'contract', case when cat.contract = 'home'
                       and not ((now() at time zone 'Asia/Riyadh')::date >= s.home_from
                                and (now() at time zone 'Asia/Riyadh')::date < s.home_to) then null
                     else cat.contract end,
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

create or replace function app_private.price_params_of(j jsonb, p_target float8 default null)
returns app_private.price_params language sql immutable as $$
  select row(
    (j->>'cost')::float8, case when (j->>'vat_exempt')::boolean then 1 else 1.15 end,
    (j->>'r1')::float8, (j->>'lim')::float8, (j->>'r2')::float8, (j->>'portion')::boolean,
    j->>'contract', (j->>'u25')::float8, (j->>'o25')::float8,
    coalesce(p_target, (j->'settings'->>'target_pct')::float8) / 100,
    (j->'settings'->>'ads_pct')::float8 / 100, (j->'settings'->>'other_pct')::float8 / 100,
    (j->'settings'->>'offplatform_pct')::float8 / 100, (j->'settings'->>'returns_pct')::float8 / 100,
    (j->'settings'->>'extra_storage')::float8, (j->'settings'->>'ad_credit_pct')::float8 / 100,
    (j->'settings'->>'health_rate')::float8, (j->'settings'->>'home_rate')::float8,
    (j->'settings'->>'home_fixed')::float8, case when (j->'settings'->>'fee_vat')::boolean then 1.15 else 1 end
  )::app_private.price_params
$$;

-- base price, display price and the margin at the current Noon price, for one product
-- ---------------------------------------------------------------------------- each product's result (kept up to date)
-- Recomputed whenever the cost, pieces, price, Noon data, a correction or the settings change, so the catalog
-- can filter and sort on it without solving 2,000 prices on every page.
create table public.product_prices (
  product_id    bigint primary key references public.products (id),
  category_code text,
  size_code     text,
  vat_exempt    boolean,
  cost          numeric(14,4),
  current_price numeric(14,2),     -- Noon's live price (daily sync), else the price saved on the product
  base_price    numeric(14,2),     -- lowest customer price reaching the target
  display_price numeric(14,2),     -- the same, ending in .45 / .95
  margin_now    numeric(10,6),     -- profit ÷ net sales at the current price
  profit_now    numeric(14,4),     -- SAR per sale at the current price
  computed_at   timestamptz not null default now()
);
alter table public.product_prices enable row level security;
create policy members_read on public.product_prices for select to authenticated
  using ((select app_private.is_active_member()));
revoke all on public.product_prices from anon, authenticated;
grant select on public.product_prices to authenticated;

create or replace function app_private.refresh_product_price(p_product_id bigint)
returns void language plpgsql security definer set search_path = public, app_private as $$
declare j jsonb; p app_private.price_params; v_base float8; v_now app_private.price_result;
begin
  j := app_private.product_pricing_inputs(p_product_id);
  if j is null then delete from public.product_prices where product_id = p_product_id; return; end if;
  if j->>'cost' is not null then
    p := app_private.price_params_of(j);
    v_base := app_private.price_solve(p);
    if (j->>'noon_price')::float8 > 0 then v_now := app_private.price_eval((j->>'noon_price')::float8, p); end if;
  end if;
  insert into public.product_prices as t (product_id, category_code, size_code, vat_exempt, cost, current_price,
                                          base_price, display_price, margin_now, profit_now, computed_at)
  values (p_product_id, j->>'category_code', j->>'size_code', (j->>'vat_exempt')::boolean, (j->>'cost')::numeric,
          (j->>'noon_price')::numeric, v_base, app_private.price_display(v_base, p),
          v_now.margin, v_now.profit, now())
  on conflict (product_id) do update set
    category_code = excluded.category_code, size_code = excluded.size_code, vat_exempt = excluded.vat_exempt,
    cost = excluded.cost, current_price = excluded.current_price, base_price = excluded.base_price,
    display_price = excluded.display_price, margin_now = excluded.margin_now, profit_now = excluded.profit_now,
    computed_at = excluded.computed_at;
end $$;

create or replace function app_private.refresh_all_prices()
returns integer language plpgsql security definer set search_path = public, app_private as $$
declare v_id bigint; n int := 0;
begin
  for v_id in select id from public.products order by id loop
    perform app_private.refresh_product_price(v_id); n := n + 1;
  end loop;
  return n;
end $$;

-- the engine calls this after the daily Noon sync and after the Odoo cost sync
create or replace function public.refresh_pricing()
returns integer language plpgsql security definer set search_path = public, app_private as $$
begin
  perform app_private.require_system();
  return app_private.refresh_all_prices();
end $$;
revoke all on function public.refresh_pricing() from public, anon, authenticated;

create or replace function app_private.tg_product_price()
returns trigger language plpgsql security definer set search_path = public, app_private as $$
begin
  perform app_private.refresh_product_price(new.id);
  return null;
end $$;
create trigger products_price_refresh after insert or update of final_cost, quantity, noon_price, sku, category
  on public.products for each row execute function app_private.tg_product_price();

create or replace function app_private.tg_product_price_by_sku()
returns trigger language plpgsql security definer set search_path = public, app_private as $$
declare v_id bigint;
begin
  for v_id in select id from public.products where upper(sku) = upper(new.sku) loop
    perform app_private.refresh_product_price(v_id);
  end loop;
  return null;
end $$;
create trigger noon_offers_price_refresh after insert or update of active_price, brand, family
  on public.noon_offers for each row execute function app_private.tg_product_price_by_sku();
create trigger noon_product_info_price_refresh after insert or update
  on public.noon_product_info for each row execute function app_private.tg_product_price_by_sku();

-- ---------------------------------------------------------------------------- changes (append-only log)
create table public.pricing_change_log (
  id          bigint generated always as identity primary key,
  product_id  bigint references public.products (id),   -- null = the settings
  field       text not null,
  old_value   text,
  new_value   text,
  changed_by  uuid,
  changed_at  timestamptz not null default now()
);
create index pricing_change_log_product_idx on public.pricing_change_log (product_id, changed_at desc);
create trigger pricing_change_log_append_only before update or delete on public.pricing_change_log
  for each row execute function app_private.forbid_change();
create trigger pricing_change_log_no_truncate before truncate on public.pricing_change_log
  for each statement execute function app_private.forbid_change();
alter table public.pricing_change_log enable row level security;
create policy members_read on public.pricing_change_log for select to authenticated
  using ((select app_private.is_active_member()));
revoke all on public.pricing_change_log from anon, authenticated;
grant select on public.pricing_change_log to authenticated;

-- settings: the admin only. p_values = only the keys being changed.
create or replace function public.update_pricing_settings(p_values jsonb)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare
  v_uid uuid := app_private.require_role(array['admin']::public.app_role[]);
  v_old jsonb; v_new jsonb; k text;
  v_num text[] := array['target_pct', 'ads_pct', 'other_pct', 'offplatform_pct', 'returns_pct', 'extra_storage',
                        'ad_credit_pct', 'health_rate', 'home_rate', 'home_fixed'];
begin
  select to_jsonb(s) into v_old from public.pricing_settings s where id = 1;
  for k in select jsonb_object_keys(coalesce(p_values, '{}')) loop
    if k = any (v_num) then
      if jsonb_typeof(p_values->k) <> 'number' or (p_values->>k)::numeric < 0 or (p_values->>k)::numeric > 1000 then
        raise exception 'قيمة غير صحيحة: %', k using errcode = '22023';
      end if;
    elsif k in ('home_from', 'home_to') then
      perform (p_values->>k)::date;
    elsif k = 'fee_vat' then
      if jsonb_typeof(p_values->k) <> 'boolean' then raise exception 'قيمة غير صحيحة: %', k using errcode = '22023'; end if;
    else
      raise exception 'إعداد غير معروف: %', k using errcode = '22023';
    end if;
  end loop;
  update public.pricing_settings s set
    target_pct = coalesce((p_values->>'target_pct')::numeric, s.target_pct),
    ads_pct = coalesce((p_values->>'ads_pct')::numeric, s.ads_pct),
    other_pct = coalesce((p_values->>'other_pct')::numeric, s.other_pct),
    offplatform_pct = coalesce((p_values->>'offplatform_pct')::numeric, s.offplatform_pct),
    returns_pct = coalesce((p_values->>'returns_pct')::numeric, s.returns_pct),
    extra_storage = coalesce((p_values->>'extra_storage')::numeric, s.extra_storage),
    ad_credit_pct = coalesce((p_values->>'ad_credit_pct')::numeric, s.ad_credit_pct),
    health_rate = coalesce((p_values->>'health_rate')::numeric, s.health_rate),
    home_rate = coalesce((p_values->>'home_rate')::numeric, s.home_rate),
    home_fixed = coalesce((p_values->>'home_fixed')::numeric, s.home_fixed),
    home_from = coalesce((p_values->>'home_from')::date, s.home_from),
    home_to = coalesce((p_values->>'home_to')::date, s.home_to),
    fee_vat = coalesce((p_values->>'fee_vat')::boolean, s.fee_vat),
    updated_at = now(), updated_by = v_uid
   where id = 1;
  select to_jsonb(s) into v_new from public.pricing_settings s where id = 1;
  insert into public.pricing_change_log (product_id, field, old_value, new_value, changed_by)
  select null, e.key, v_old->>e.key, e.value #>> '{}', v_uid
    from jsonb_each(v_new) e
   where e.key not in ('updated_at', 'updated_by', 'id') and (v_old->e.key) is distinct from e.value;
  perform app_private.refresh_all_prices();
  return v_new;
end $$;
revoke all on function public.update_pricing_settings(jsonb) from public, anon;
grant execute on function public.update_pricing_settings(jsonb) to authenticated;

-- one product's category / delivery size / VAT: "edit product details" permission. null = back to automatic.
create or replace function public.set_product_pricing(p_sku text, p_category text, p_size text, p_vat_exempt boolean)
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
      ('vat_exempt', o.vat_exempt::text, p_vat_exempt::text)) x(f, a, b)
   where a is distinct from b;
  insert into public.product_pricing_overrides as t (product_id, category_code, size_code, vat_exempt, updated_by, updated_at)
  values (v_id, p_category, p_size, p_vat_exempt, v_uid, now())
  on conflict (product_id) do update set category_code = excluded.category_code, size_code = excluded.size_code,
    vat_exempt = excluded.vat_exempt, updated_by = excluded.updated_by, updated_at = excluded.updated_at;
  perform app_private.refresh_product_price(v_id);
  return public.product_pricing(p_sku);
end $$;

-- everything the product page needs: inputs (with where each came from), settings, the result
create or replace function public.product_pricing(p_sku text)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_id bigint; j jsonb; p app_private.price_params; v_base float8; v_disp float8;
begin
  if not app_private.is_active_member() then raise exception 'غير مصرح' using errcode = '42501'; end if;
  select id into v_id from public.products where sku = p_sku;
  if v_id is null then return null; end if;
  j := app_private.product_pricing_inputs(v_id);
  if j->>'cost' is not null then
    p := app_private.price_params_of(j);
    v_base := app_private.price_solve(p);
    v_disp := app_private.price_display(v_base, p);
  end if;
  return j || jsonb_build_object(
    'base_price', v_base, 'display_price', v_disp,
    'at_base', case when v_base is not null then to_jsonb(app_private.price_eval(v_base, p)) end,
    'at_current', case when (j->>'noon_price')::float8 > 0 and p.cost is not null
                       then to_jsonb(app_private.price_eval((j->>'noon_price')::float8, p)) end,
    'history', coalesce((select jsonb_agg(jsonb_build_object('field', l.field, 'old', l.old_value, 'new', l.new_value,
                                                              'at', l.changed_at, 'by', pr.full_name)
                                          order by l.changed_at desc)
                           from public.pricing_change_log l left join public.profiles pr on pr.id = l.changed_by
                          where l.product_id = v_id), '[]'));
end $$;
revoke all on function public.product_pricing(text) from public, anon;
grant execute on function public.product_pricing(text) to authenticated;
revoke all on function public.set_product_pricing(text, text, text, boolean) from public, anon;
grant execute on function public.set_product_pricing(text, text, text, boolean) to authenticated;

-- the daily sync stores what Noon says about each product (family / type / brand / shipment size)
create or replace function public.apply_noon_product_info(p_rows jsonb)
returns integer language plpgsql security definer set search_path = public, app_private as $$
declare n int;
begin
  perform app_private.require_system();
  insert into public.noon_product_info as t (sku, family, product_type, product_subtype, brand, size_class,
                                             volumetric_weight, longest_side, median_side, shortest_side, updated_at)
  select r->>'sku', nullif(r->>'family', ''), nullif(r->>'product_type', ''), nullif(r->>'product_subtype', ''),
         nullif(r->>'brand', ''), nullif(r->>'size_class', ''), app_private.noon_num(r->'volumetric_weight'),
         app_private.noon_num(r->'longest_side'), app_private.noon_num(r->'median_side'),
         app_private.noon_num(r->'shortest_side'), now()
    from jsonb_array_elements(coalesce(p_rows, '[]')) r
   where coalesce(r->>'sku', '') <> ''
  on conflict (sku) do update set
    family = coalesce(excluded.family, t.family), product_type = coalesce(excluded.product_type, t.product_type),
    product_subtype = coalesce(excluded.product_subtype, t.product_subtype), brand = coalesce(excluded.brand, t.brand),
    size_class = coalesce(excluded.size_class, t.size_class),
    volumetric_weight = coalesce(excluded.volumetric_weight, t.volumetric_weight),
    longest_side = coalesce(excluded.longest_side, t.longest_side),
    median_side = coalesce(excluded.median_side, t.median_side),
    shortest_side = coalesce(excluded.shortest_side, t.shortest_side), updated_at = now()
  where (t.family, t.product_type, t.product_subtype, t.brand, t.size_class, t.volumetric_weight)
        is distinct from (coalesce(excluded.family, t.family), coalesce(excluded.product_type, t.product_type),
                          coalesce(excluded.product_subtype, t.product_subtype), coalesce(excluded.brand, t.brand),
                          coalesce(excluded.size_class, t.size_class),
                          coalesce(excluded.volumetric_weight, t.volumetric_weight));
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.apply_noon_product_info(jsonb) from public, anon, authenticated;

revoke all on function app_private.price_eval(float8, app_private.price_params) from public, anon, authenticated;
revoke all on function app_private.price_solve(app_private.price_params) from public, anon, authenticated;
revoke all on function app_private.price_display(float8, app_private.price_params) from public, anon, authenticated;
revoke all on function app_private.product_pricing_inputs(bigint) from public, anon, authenticated;
revoke all on function app_private.refresh_product_price(bigint) from public, anon, authenticated;
revoke all on function app_private.refresh_all_prices() from public, anon, authenticated;

-- ---------------------------------------------------------------------------- catalog search: + pricing
drop function if exists public.search_products(jsonb, integer, integer, text);

-- p_filters keys (all optional, combinable):
--   q, categories[], statuses[], problems[] (any of them), has_problem (bool), cost ('with'|'without'),
--   cost_source ('team'|'outside'|'manual'|'none'), added_from, added_to, cost_updated_from, cost_updated_to,
--   noon_listing ('listed'|'unlisted'|'not_on_noon'|'not_live' = not live on Noon or Noon can't find it (with the reason)|'not_checked'), noon_sales ('none'|'selling'|'up'|'down'),
--   buy_box ('winning'|'partial'|'none'|'not_winning' = partial or none), fbn_stock ('out'|'in'),
--   pricing ('below_target' | 'loss' = selling at a loss | 'at_target' | 'no_price')
-- p_sort: sku | cost_updated | added | final_cost | units_30 | units_change | buy_box | stock | margin
create function public.search_products(p_filters jsonb default '{}', p_limit integer default 50,
                                       p_offset integer default 0, p_sort text default 'sku')
returns table (
  id bigint, sku text, partner_sku text, product_name text, barcode text, category text, noon_url text,
  noon_price numeric, noon_price_source public.price_source, quantity integer, discount_value numeric, discount_type public.discount_type,
  unit_price numeric, uom_name text, gross_cost numeric, final_cost numeric,
  match_status public.match_status, review_reason text, cost_locked boolean,
  cost_source_po text, cost_vendor_name text, cost_buyer_name text, cost_po_qty numeric, cost_order_date timestamptz,
  odoo_product_ref text, cost_updated_at timestamptz, created_at timestamptz, problems text[],
  noon_listed boolean, noon_active_price numeric, noon_sale_price numeric, noon_status text,
  units_30 integer, units_prev_30 integer, revenue_30 numeric, visitors_30 integer, last_sale_day date,
  buy_box_pct numeric, buy_box_state text, stock_qty integer,
  noon_live boolean, noon_issues text, noon_checked_at timestamptz,
  price_category text, price_base numeric, price_display numeric, price_current numeric,
  price_margin_now numeric, price_profit_now numeric,
  total_count bigint)
language sql stable security invoker set search_path = public, app_private as $$
  with f as (select coalesce(p_filters, '{}'::jsonb) as j),
  base as (
    select p.*, public.product_problems(p) as probs
      from public.products p
      cross join f
     where (f.j->>'q' is null or f.j->>'q' = '' or
            p.sku ilike '%' || (f.j->>'q') || '%' or p.product_name ilike '%' || (f.j->>'q') || '%' or
            p.barcode ilike '%' || (f.j->>'q') || '%' or p.partner_sku ilike '%' || (f.j->>'q') || '%')
       and (jsonb_array_length(coalesce(f.j->'categories', '[]')) = 0
            or p.category in (select jsonb_array_elements_text(f.j->'categories')))
       and (jsonb_array_length(coalesce(f.j->'statuses', '[]')) = 0
            or p.match_status::text in (select jsonb_array_elements_text(f.j->'statuses')))
       and (f.j->>'cost' is null or (f.j->>'cost' = 'with' and p.final_cost is not null)
            or (f.j->>'cost' = 'without' and p.final_cost is null))
       and (f.j->>'cost_source' is null
            or (f.j->>'cost_source' = 'manual' and p.cost_locked)
            or (f.j->>'cost_source' = 'outside' and not p.cost_locked and p.match_status = 'matched_outside_team')
            or (f.j->>'cost_source' = 'team' and not p.cost_locked and p.cost_source_po is not null
                and p.match_status <> 'matched_outside_team')
            or (f.j->>'cost_source' = 'none' and p.unit_price is null))
       and (f.j->>'added_from' is null or p.created_at >= (f.j->>'added_from')::date)
       and (f.j->>'added_to' is null or p.created_at < (f.j->>'added_to')::date + 1)
       and (f.j->>'cost_updated_from' is null or p.cost_updated_at >= (f.j->>'cost_updated_from')::date)
       and (f.j->>'cost_updated_to' is null or p.cost_updated_at < (f.j->>'cost_updated_to')::date + 1)
  ),
  filtered as (
    select b.*, n.noon_sku, n.listed as n_listed, n.active_price as n_active_price, n.sale_price as n_sale_price,
           n.noon_status as n_status, n.units_30 as n_units_30, n.units_prev_30 as n_units_prev_30,
           n.revenue_30 as n_revenue_30, n.visitors_30 as n_visitors_30, n.last_sale_day as n_last_sale_day,
           n.buy_box_pct as n_bb_pct, n.buy_box_state as n_bb_state, n.stock_qty as n_stock,
           case when l.error is not null then false else l.live end as l_live,
           coalesce(l.error, app_private.noon_issue_text(l.issues, l.content)) as l_issues, l.checked_at as l_checked,
           pp.category_code as pp_cat, pp.base_price as pp_base, pp.display_price as pp_disp,
           pp.current_price as pp_now, pp.margin_now as pp_margin, pp.profit_now as pp_profit
      from base b
      cross join f
      cross join (select target_pct / 100 as t from public.pricing_settings where id = 1) st
      left join public.product_prices pp on pp.product_id = b.id
      left join public.v_noon_product_stats n on n.k = upper(b.sku)
      left join lateral (select * from public.noon_listing_status s
                          where upper(s.sku) = upper(b.sku) order by s.checked_at desc nulls last limit 1) l on true
     where (coalesce((f.j->>'has_problem')::boolean, false) = false or cardinality(b.probs) > 0)
       and (jsonb_array_length(coalesce(f.j->'problems', '[]')) = 0
            or b.probs && array(select jsonb_array_elements_text(f.j->'problems')))
       and (f.j->>'noon_listing' is null
            or (f.j->>'noon_listing' = 'listed' and n.listed)
            or (f.j->>'noon_listing' = 'not_live' and (l.live = false or l.error is not null))
            or (f.j->>'noon_listing' = 'not_checked' and l.checked_at is null)
            or (f.j->>'noon_listing' = 'unlisted' and n.listed = false)
            or (f.j->>'noon_listing' = 'not_on_noon' and n.noon_sku is null and coalesce(l.live, false) = false))
       and (f.j->>'noon_sales' is null
            or (f.j->>'noon_sales' = 'none' and n.listed and coalesce(n.units_30, 0) = 0)
            or (f.j->>'noon_sales' = 'selling' and n.units_30 > 0)
            or (f.j->>'noon_sales' = 'up' and n.units_30 > n.units_prev_30)
            or (f.j->>'noon_sales' = 'down' and n.units_30 < n.units_prev_30))
       and (f.j->>'buy_box' is null
            or (f.j->>'buy_box' = 'none' and n.listed and n.buy_box_state = 'none')
            or (f.j->>'buy_box' = 'not_winning' and n.listed and n.buy_box_state <> 'winning')
            or (f.j->>'buy_box' in ('winning', 'partial') and n.buy_box_state = f.j->>'buy_box'))
       and (f.j->>'fbn_stock' is null
            or (f.j->>'fbn_stock' = 'out' and n.listed and coalesce(n.stock_qty, 0) = 0)
            or (f.j->>'fbn_stock' = 'in' and n.stock_qty > 0))
       and (f.j->>'pricing' is null
            or (f.j->>'pricing' = 'below_target' and pp.margin_now < st.t - 0.00005)
            or (f.j->>'pricing' = 'loss' and pp.profit_now < 0)
            or (f.j->>'pricing' = 'at_target' and pp.margin_now >= st.t - 0.00005)
            or (f.j->>'pricing' = 'no_price' and (pp.base_price is null or pp.current_price is null)))
  )
  select x.id, x.sku, x.partner_sku, x.product_name, x.barcode, x.category, x.noon_url, x.noon_price, x.noon_price_source, x.quantity,
         x.discount_value, x.discount_type, x.unit_price, x.uom_name, x.gross_cost, x.final_cost, x.match_status,
         x.review_reason, x.cost_locked, x.cost_source_po, x.cost_vendor_name, x.cost_buyer_name, x.cost_po_qty,
         x.cost_order_date, x.odoo_product_ref, x.cost_updated_at, x.created_at, x.probs,
         x.n_listed, x.n_active_price, x.n_sale_price, x.n_status, x.n_units_30, x.n_units_prev_30, x.n_revenue_30,
         x.n_visitors_30, x.n_last_sale_day, x.n_bb_pct, x.n_bb_state, x.n_stock,
         x.l_live, x.l_issues, x.l_checked,
         x.pp_cat, x.pp_base, x.pp_disp, x.pp_now, x.pp_margin, x.pp_profit,
         count(*) over () as total_count
    from filtered x
   order by
     case when p_sort = 'cost_updated' then x.cost_updated_at end desc nulls last,
     case when p_sort = 'added' then x.created_at end desc,
     case when p_sort = 'final_cost' then x.final_cost end desc nulls last,
     case when p_sort = 'units_30' then x.n_units_30 end desc nulls last,
     case when p_sort = 'units_change' then x.n_units_30 - x.n_units_prev_30 end desc nulls last,
     case when p_sort = 'buy_box' then x.n_bb_pct end asc nulls first,
     case when p_sort = 'stock' then x.n_stock end asc nulls last,
     case when p_sort = 'margin' then x.pp_margin end asc nulls last,
     x.sku
   limit greatest(coalesce(p_limit, 50), 1) offset greatest(coalesce(p_offset, 0), 0)
$$;
revoke all on function public.search_products(jsonb, integer, integer, text) from public, anon;
grant execute on function public.search_products(jsonb, integer, integer, text) to authenticated;

-- first fill
select app_private.refresh_all_prices();
