-- =====================================================================
-- Noon Smart Cost Catalog — 0060: take out «عقود نون» (2026-12-10)
-- 0059 added Noon contracts and the lean of new products' categories as a site setting. Osama decided the
-- new-products work moves to its own tool outside the site, so the setting and its data go. The pricing
-- calculator's own health / home contract rates (pricing_settings) are untouched.
-- =====================================================================
drop function if exists public.noon_contracts_info();
drop function if exists public.noon_contract_save(jsonb);
drop function if exists public.noon_contract_delete(bigint);
drop function if exists public.noon_contracts_order(bigint[]);
drop function if exists public.listing_rules_save(text);
drop table if exists public.noon_contracts;
drop table if exists public.noon_classes;
delete from public.app_settings where key = 'listing_rules';
