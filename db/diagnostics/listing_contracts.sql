-- Read-only: which categories new products lean to (contract names, order, categories — no rates)
\pset footer off
begin read only;
select coalesce((select value->>'lean' from public.app_settings where key = 'listing_rules'), 'contracts') lean;
select priority, name, active, jsonb_path_query_array(scope, '$[*] ? (@.product_type == null).family') whole_families,
       jsonb_path_query_array(scope, '$[*] ? (@.product_type != null)') family_types
  from public.noon_contracts order by priority, id;
rollback;
