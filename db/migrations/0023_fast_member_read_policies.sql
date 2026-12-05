-- =====================================================================
-- Noon Smart Cost Catalog — 0023: member read policies checked once per query, not once per row
--
-- The Noon tables hold hundreds of thousands of rows (daily sales, stock, orders, fees). Their read policy
-- called app_private.is_active_member() for every row, so a signed-in member waited seconds and the product
-- page's "على نون" section hit the statement timeout. Wrapping the call in a sub-select makes PostgreSQL run it
-- once per query. Same rule (active members read), same result — only faster.
-- =====================================================================

do $$
declare t text;
begin
  foreach t in array array['noon_sync_runs', 'noon_offers', 'noon_product_changes', 'noon_daily_sales',
                           'noon_daily_stock', 'noon_orders', 'noon_item_fees', 'noon_backfill'] loop
    execute format('drop policy if exists members_read on public.%I', t);
    execute format('create policy members_read on public.%I for select to authenticated using ((select app_private.is_active_member()))', t);
  end loop;
end $$;
