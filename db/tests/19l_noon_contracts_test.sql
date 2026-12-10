-- Tests for 0059: Noon contracts and the lean of new products' categories.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare j jsonb := public.noon_contracts_info(); v_id bigint;
        v_health bigint := (j->'contracts'->0->>'id')::bigint; v_home bigint := (j->'contracts'->1->>'id')::bigint;
begin
  assert j->>'lean' = 'contracts', 'leans to contracts by default';
  assert j->'contracts'->0->>'code' = 'health' and j->'contracts'->1->>'code' = 'home', 'medical first, then home';
  assert (j->'contracts'->0->>'commission_pct')::numeric = 25 and (j->'contracts'->0->>'rate_from_pricing')::boolean, 'rate from pricing';
  assert j->'classes'->'Health & Nutrition' ? 'Medical Supplies & Equipment', 'classes for the picker';
  -- add a contract (+), check its categories, order, switch off, delete
  j := public.noon_contract_save('{"name": "عقد الأطفال", "commission_pct": 12, "scope": [{"family": "Baby Product", "product_type": null}]}');
  select (c->>'id')::bigint into v_id from jsonb_array_elements(j->'contracts') c where c->>'name' = 'عقد الأطفال';
  assert v_id is not null and (select (c->>'commission_pct')::numeric from jsonb_array_elements(j->'contracts') c where (c->>'id')::bigint = v_id) = 12, 'added';
  begin perform public.noon_contract_save('{"name": "x", "scope": [{"family": "Nope", "product_type": null}]}'); assert false, 'unknown family';
  exception when sqlstate '22023' then null; end;
  begin perform public.noon_contract_save('{"name": "x", "scope": []}'); assert false, 'needs a category';
  exception when sqlstate '22023' then null; end;
  j := public.noon_contracts_order(array[v_id, v_health, v_home]);
  assert j->'contracts'->0->>'name' = 'عقد الأطفال', 'reordered';
  begin perform public.noon_contract_delete(v_health); assert false, 'calculator contract kept';
  exception when sqlstate '22023' then null; end;
  j := public.noon_contract_delete(v_id);
  assert jsonb_array_length(j->'contracts') = 2, 'deleted';
  j := public.listing_rules_save('nearest'); assert j->>'lean' = 'nearest', 'lean saved';
  j := public.listing_rules_save('contracts');
end $$;
select set_config('request.jwt.claim.role', '', false);
reset role;
\echo 'noon contracts tests passed'
