-- =====================================================================
-- Noon Smart Cost Catalog — 0082: «فحص المنتجات» over the whole catalog in parts (2026-12-20)
-- products_check_all() checked all ~2,400 products in one call (~9 s), over the 8 s a signed-in page may take. The page
-- now asks for the list of SKUs and checks them in parts of 500, several at a time.
-- =====================================================================
create or replace function public.catalog_skus()
returns text[] language sql stable security definer set search_path = public, app_private as $$
  select coalesce(array_agg(sku order by sku), '{}') from public.products where (select app_private.is_active_member())
$$;
revoke all on function public.catalog_skus() from public, anon;
grant execute on function public.catalog_skus() to authenticated;
