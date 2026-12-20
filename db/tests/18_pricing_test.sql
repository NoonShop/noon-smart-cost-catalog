-- =====================================================================
-- Tests for 0025: pricing = the manager's calculator, number for number.
-- Runs after 17 (uses its products L500 / L600 and adds its own).
-- =====================================================================
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
select set_config('request.jwt.claim.role', '', false);

-- the calculator's solve(), literally: every cent from 0.01 up
create function pg_temp.brute(p app_private.price_params) returns float8 language plpgsql as $$
declare c int; m float8 := greatest(200, p.cost * 20 + 200) * 100; r app_private.price_result;
begin
  c := 1;
  while c <= m loop
    r := app_private.price_eval(c / 100.0, p);
    if r.ok then return c / 100.0; end if;
    c := c + 1;
  end loop;
  return null;
end $$;

create function pg_temp.pp(cost float8, k float8, cat text, contract text, size text, target float8 default 0.15,
                           v float8 default 1) returns app_private.price_params language sql as $$
  select row(cost, k, c.rate_low, c.rate_limit, c.rate_high, c.portion, pp.contract, z.fee_under, z.fee_over,
             target, 0.043, 0.012, 0.005, 0.01, 0, 0.05, 25, 25, 3.5, v)::app_private.price_params
    from public.pricing_categories c, public.pricing_sizes z where c.code = cat and z.code = size
$$;

do $$
declare p app_private.price_params; s float8; b float8; r app_private.price_result; i int;
  cats text[] := array['health', 'hair_skin_brand', 'personal_generic', 'baby', 'home_cleaning', 'home_furniture',
                       'mobile_accessories', 'other', 'food'];
  sizes text[] := array['small_envelope', 'std_parcel_250', 'std_parcel_2000', 'oversize_5000'];
  contracts text[] := array[null, 'health', 'home'];
begin
  -- the examples checked with the owner
  p := pg_temp.pp(8.6, 1, 'health', 'health', 'std_parcel_250');
  s := app_private.price_solve(p);
  assert s = 15.01, format('8.6 health exempt → %s', s);
  assert app_private.price_display(s, p) = 15.45, format('display %s', app_private.price_display(s, p));
  r := app_private.price_eval(15.01, p);
  assert round(r.profit::numeric, 2) = 2.25, format('profit at 15.01 %s', r.profit);
  assert app_private.price_solve(pg_temp.pp(30, 1.15, 'health', 'health', 'std_parcel_250')) = 64.43, 'cost 30 health taxable';
  assert app_private.price_solve(pg_temp.pp(30, 1.15, 'health', null, 'std_parcel_250')) = 68.99, 'cost 30 normal fees';

  -- the fast solver = the calculator's cent-by-cent loop, on many combinations
  for i in 1 .. 160 loop
    p := pg_temp.pp(round((random() * 120 + 0.3)::numeric, 2)::float8,
                    case when random() < 0.5 then 1 else 1.15 end,
                    cats[1 + floor(random() * array_length(cats, 1))::int],
                    contracts[1 + floor(random() * 3)::int],
                    sizes[1 + floor(random() * 4)::int],
                    (array[0, 0.05, 0.15, 0.3])[1 + floor(random() * 4)::int],
                    case when random() < 0.2 then 1.15 else 1 end);
    s := app_private.price_solve(p); b := pg_temp.brute(p);
    assert s is not distinct from b, format('solver %s vs calculator %s for %s', s, b, p);
  end loop;
  -- around the turning points (25 SAR delivery, 50 / 750 limits, minimum 1 SAR commission)
  foreach s in array array[0.5, 1, 3, 5.5, 6, 7, 8, 9, 10, 11, 12, 13, 18, 20, 22, 300, 320] loop
    foreach i in array array[1, 2, 3, 4, 5, 6, 7, 8, 9] loop
      p := pg_temp.pp(s, 1.15, cats[i], null, 'std_parcel_250');
      assert app_private.price_solve(p) is not distinct from pg_temp.brute(p), format('turning point cost %s %s', s, cats[i]);
    end loop;
  end loop;

  -- shipment size from Noon's FBN report
  assert app_private.size_from_noon('standard_envelope', 0.08) = 'std_env_100';
  assert app_private.size_from_noon('large_envelope', 0.4) = 'large_envelope';
  assert app_private.size_from_noon('standard_parcel', 0.4) = 'std_parcel_500';
  assert app_private.size_from_noon('standard_parcel', null) is null;
  assert app_private.size_from_noon(null, 1) is null;
end $$;

-- products: category from Noon's family, Generic → without brand, health exempt, overrides, cache
do $$
declare j jsonb; r record;
begin
  perform public.import_noon_catalog('excel', 'price.xlsx', null, '{}',
    '[{"row_no":2,"sku":"P100","partner_sku":"PP-100","product_name":"Vitamin C"},
      {"row_no":3,"sku":"P200","partner_sku":"PP-200","product_name":"Shampoo no brand"},
      {"row_no":4,"sku":"P300","partner_sku":"PP-300","product_name":"Watch"}]');
  update public.products set final_cost = 8.6, noon_price = 14.95 where sku = 'P100';
  update public.products set final_cost = 20 where sku = 'P200';
  update public.products set final_cost = 30, noon_price = 45 where sku = 'P300';
  insert into public.noon_offers (sku, brand, family, active_price) values
    ('P100', 'Nature Made', 'health_nutrition', 16.45), ('P200', 'Generic', 'hair_personal_care', null);
  perform public.apply_noon_product_info('[{"sku":"P200","size_class":"standard_parcel","volumetric_weight":"0.7"},
                                           {"sku":"P300","family":"watches","brand":"X"}]');

  j := app_private.product_pricing_inputs((select id from public.products where sku = 'P100'));
  assert j->>'category_code' = 'health' and (j->>'vat_exempt')::boolean and j->>'contract' = 'health'
     and (j->>'noon_price')::numeric = 14.95, format('P100 %s', j);   -- the product's own «سعر Noon» first (0071), not the report's 16.45
  j := app_private.product_pricing_inputs((select id from public.products where sku = 'P200'));
  assert j->>'category_code' = 'personal_generic' and not (j->>'vat_exempt')::boolean and j->>'size_code' = 'std_parcel_1000'
     and j->>'size_source' = 'noon', format('P200 %s', j);
  j := app_private.product_pricing_inputs((select id from public.products where sku = 'P300'));
  assert j->>'category_code' = 'other' and j->>'size_code' = 'std_parcel_250' and j->>'size_source' = 'default', format('P300 %s', j);

  select * into r from public.product_prices where product_id = (select id from public.products where sku = 'P100');
  assert r.base_price = 15.01 and r.display_price = 15.45 and r.current_price = 14.95 and r.margin_now < 0.15, format('cache P100 %s', r);
  select * into r from public.product_prices where product_id = (select id from public.products where sku = 'P200');
  assert r.base_price is not null and r.current_price is null and r.margin_now is null, format('cache P200 %s', r);

  -- cost change → refreshed at once
  update public.products set final_cost = 30 where sku = 'P100';
  assert (select base_price from public.product_prices where product_id = (select id from public.products where sku = 'P100'))
       = app_private.price_solve(pg_temp.pp(30, 1, 'health', 'health', 'std_parcel_250')), 'refresh after cost change';
  update public.products set final_cost = 8.6 where sku = 'P100';
end $$;

-- viewer: reads only
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
set role authenticated;
do $$
declare j jsonb; r record;
begin
  j := public.product_pricing('P100');
  assert (j->>'base_price')::numeric = 15.01 and (j->'at_current'->>'s')::numeric = 14.95, format('page %s', j);
  -- 0088: a product under 1 % is «losing», not «below target»
  assert not exists (select 1 from public.search_products('{"pricing":"below_target"}') where sku = 'P300'), 'P300 losing, not below target';
  assert exists (select 1 from public.search_products('{"pricing":"loss"}') where sku = 'P300'), 'P300 at a loss';
  assert exists (select 1 from public.search_products('{"pricing":"below_target"}') where sku = 'P100'), 'P100 at 14.95 is under its 15.01 target';
  assert exists (select 1 from public.search_products('{"pricing":"no_price"}') where sku = 'P200'), 'no current price';
  begin
    perform public.update_pricing_settings('{"target_pct": 20}');
    assert false, 'viewer changed settings';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.set_product_pricing('P300', 'fragrance', null, null, null);
    assert false, 'viewer changed a product';
  exception when insufficient_privilege then null;
  end;
end $$;

-- editor: corrects one product, cannot touch the settings
reset role;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e1', false);
set role authenticated;
do $$
declare j jsonb;
begin
  j := public.set_product_pricing('P300', 'fragrance', 'std_parcel_2000', null, null);
  assert j->>'category_code' = 'fragrance' and j->>'category_source' = 'manual' and j->>'size_code' = 'std_parcel_2000', format('override %s', j);
  assert jsonb_array_length(j->'history') = 2, format('history %s', j->'history');
  assert (select category_code from public.product_prices where product_id = (select id from public.products where sku = 'P300')) = 'fragrance';
  -- home contract (owner 2026-12-01): everything household except devices with a plug — set per product
  j := public.set_product_pricing('P300', 'home_kitchen', null, null, null);
  assert (j->>'home_contract')::boolean and j->>'home_contract_source' = 'auto', format('home by category %s', j);
  assert j->>'contract' is not distinct from (case when (now() at time zone 'Asia/Riyadh')::date
                                                     between '2026-11-01' and '2026-12-31' then 'home' end), j->>'contract';
  j := public.set_product_pricing('P300', 'home_kitchen', null, null, false);  -- has a plug
  assert not (j->>'home_contract')::boolean and j->>'home_contract_source' = 'manual' and j->>'contract' is null,
         format('plug → outside the home contract %s', j);
  j := public.set_product_pricing('P300', 'fragrance', null, null, true);  -- a household item in another category
  assert (j->>'home_contract')::boolean and j->>'contract' is not distinct from (case when (now() at time zone 'Asia/Riyadh')::date
                                                     between '2026-11-01' and '2026-12-31' then 'home' end), j;
  assert exists (select 1 from public.pricing_change_log where field = 'home_contract' and new_value = 'true'), 'logged';
  j := public.set_product_pricing('P300', null, null, null, null);
  assert j->>'category_code' = 'other' and j->>'category_source' = 'auto' and j->>'home_contract_source' = 'auto', 'back to automatic';
  begin
    perform public.update_pricing_settings('{"target_pct": 20}');
    assert false, 'editor changed settings';
  exception when insufficient_privilege then null;
  end;
end $$;

-- admin: settings change → every product recomputed, logged
reset role;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare j jsonb;
begin
  j := public.update_pricing_settings('{"target_pct": 20}');
  assert (j->>'target_pct')::numeric = 20;
  assert (select base_price from public.product_prices where product_id = (select id from public.products where sku = 'P100')) > 15.01, 'recomputed';
  begin
    perform public.update_pricing_settings('{"nope": 1}');
    assert false, 'unknown key';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.update_pricing_settings('{"ads_pct": "x"}');
    assert false, 'bad value';
  exception when invalid_parameter_value then null;
  end;
  j := public.update_pricing_settings('{"target_pct": 15}');
  assert (select count(*) from public.pricing_change_log where product_id is null and field = 'target_pct') = 2, 'settings log';
  assert (select base_price from public.product_prices where product_id = (select id from public.products where sku = 'P100')) = 15.01, 'back';
end $$;

reset role;
select set_config('request.jwt.claim.role', '', false);
do $$
declare v_deleted boolean := false;
begin
  begin
    delete from public.pricing_change_log;
    v_deleted := true;
  exception when others then null;
  end;
  assert not v_deleted and (select count(*) from public.pricing_change_log) > 0, 'the pricing log cannot be deleted';
end $$;
select 'PRICING TESTS PASSED';
