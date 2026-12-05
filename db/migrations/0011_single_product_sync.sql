-- =====================================================================
-- Noon Smart Cost Catalog — 0011: "sync this product only" from the product page
--
-- The web button records a sync request with target_sku; the engine (started on
-- GitHub Actions by the sync-odoo function) claims the newest unclaimed request
-- and refreshes only that SKU. A request without target_sku = whole catalog.
-- =====================================================================

alter table public.sync_requests add column target_sku text;

alter table public.cost_runs
  add column scope_sku       text,                                   -- null = whole catalog
  add column sync_request_id bigint unique references public.sync_requests (id);
create index cost_runs_scope_idx on public.cost_runs (scope_sku, id desc) where scope_sku is not null;

drop function public.start_cost_run(public.run_trigger);
create function public.start_cost_run(
  p_trigger         public.run_trigger,
  p_scope_sku       text   default null,
  p_sync_request_id bigint default null
) returns bigint language plpgsql security definer
set search_path = public, app_private as $$
declare v_id bigint; v_sku text;
begin
  perform app_private.require_system();
  if p_scope_sku is not null then
    select sku into v_sku from public.products where upper(sku) = upper(btrim(p_scope_sku));
    if v_sku is null then
      raise exception 'SKU غير موجود: %', p_scope_sku using errcode = 'P0002';
    end if;
  end if;
  insert into public.cost_runs (trigger, scope_sku, sync_request_id)
  values (p_trigger, v_sku, p_sync_request_id)
  returning id into v_id;
  return v_id;
end $$;

revoke all on function public.start_cost_run(public.run_trigger, text, bigint) from public, anon, authenticated;
grant execute on function public.start_cost_run(public.run_trigger, text, bigint) to service_role;
