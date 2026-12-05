-- =====================================================================
-- Noon Smart Cost Catalog — 0005: pin search_path on helper functions
-- (Supabase security advisor 0011_function_search_path_mutable)
-- Every object these functions use is schema-qualified, so an empty
-- search_path is safe (pg_catalog is always searched).
--
-- Note: advisor 0029 also lists set_product_quantity / set_product_discount /
-- set_noon_price / import_noon_catalog / set_user_role as SECURITY DEFINER
-- functions callable by signed-in users. That is intentional: each one checks
-- the caller's active role (admin / editor) before doing anything.
-- =====================================================================

alter function public.calc_final_cost(numeric, integer, numeric, public.discount_type)              set search_path = '';
alter function public.is_review_status(public.match_status)                                         set search_path = '';
alter function app_private.clean_text(text)                                                         set search_path = '';
alter function app_private.clean_barcode(text)                                                      set search_path = '';
alter function app_private.parse_price(text)                                                        set search_path = '';
alter function app_private.touch_updated_at()                                                       set search_path = '';
alter function app_private.forbid_change()                                                          set search_path = '';
alter function app_private.status_reason(public.match_status)                                       set search_path = '';
alter function app_private.require_system()                                                         set search_path = '';
alter function app_private.find_product(text)                                                       set search_path = '';
alter function app_private.record_noon_price(bigint, numeric, public.price_source, bigint, uuid)    set search_path = '';
alter function app_private.apply_manual_change(public.products, integer, numeric, public.discount_type,
                                               public.cost_change_type, uuid)                       set search_path = '';
