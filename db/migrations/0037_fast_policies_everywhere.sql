-- =====================================================================
-- Noon Smart Cost Catalog — 0037: every read policy checks the user once per query, not once per row
--
-- 0023 did this for the Noon tables. The older tables (products, cost history, imports, runs, requests,
-- profiles…) still called app_private.is_active_member() / has_role() for EVERY row they returned, which slows
-- the catalog, review list, history and exports as the data grows. Wrapping the call in a sub-select makes
-- PostgreSQL run it once per query. Same rule, same result — only faster. Write policies are unchanged.
-- =====================================================================

do $$
declare t text;
begin
  foreach t in array array['products', 'cost_history', 'noon_price_history', 'import_runs', 'import_row_results',
                           'cost_runs', 'cost_run_results', 'noon_buyers', 'column_mappings', 'app_settings',
                           'sync_requests', 'product_edits', 'product_events', 'noon_backfill'] loop
    if to_regclass('public.' || t) is not null then
      execute format('drop policy if exists members_read on public.%I', t);
      execute format('create policy members_read on public.%I for select to authenticated '
                     'using ((select app_private.is_active_member()))', t);
    end if;
  end loop;

  foreach t in array array['user_access_log', 'odoo_discovery_reports', 'noon_discovery_reports'] loop
    if to_regclass('public.' || t) is not null then
      execute format('drop policy if exists admin_read on public.%I', t);
      execute format('create policy admin_read on public.%I for select to authenticated '
                     'using ((select app_private.has_role(array[''admin'']::public.app_role[])))', t);
    end if;
  end loop;
end $$;

drop policy if exists own_or_admin_read on public.profiles;
create policy own_or_admin_read on public.profiles for select to authenticated
  using (id = (select auth.uid()) or (select app_private.has_role(array['admin']::public.app_role[])));

-- a product's movement page and the barcode split (0031) look transfers / products up by barcode
create index if not exists odoo_noon_transfers_btrim_bc_idx on public.odoo_noon_transfers (btrim(barcode));
create index if not exists products_btrim_bc_idx on public.products (btrim(barcode));
