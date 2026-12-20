-- =====================================================================
-- Noon Smart Cost Catalog — 0089: «فحص المنتجات» opens at once (2026-12-20)
-- Checking the whole catalog took 5–10 s every time the page opened. Same as 0083: the whole-catalog check is computed
-- after each sync (and within 15 minutes of a change) and kept; the page reads the copy. Checking pasted codes stays live.
-- =====================================================================
alter function public.products_check_all() set schema app_private;
alter function app_private.products_check_all() rename to products_check_all_live;
revoke all on function app_private.products_check_all_live() from public, anon, authenticated;

create or replace function public.products_check_all()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
begin
  if not app_private.is_active_member() then return app_private.products_check_all_live(); end if;
  return coalesce(app_private.cache_get('products_check_all'), app_private.products_check_all_live());
end $$;
revoke all on function public.products_check_all() from public, anon;
grant execute on function public.products_check_all() to authenticated;

create or replace function public.refresh_overview_cache()
returns jsonb language plpgsql volatile security definer set search_path = public, app_private as $$
declare n int;
begin
  perform app_private.require_system();
  n := app_private.warm_pages();
  n := n + app_private.warm_net_profit();
  insert into app_private.page_cache (k, v)
    select 'noon_problems', coalesce(jsonb_agg(to_jsonb(r)), '[]') from app_private.noon_problems_live() r
  on conflict (k) do update set v = excluded.v, at = now();
  if n > 0 then   -- warm_pages ran as the first active admin (none: nothing kept, the page checks live)
    insert into app_private.page_cache (k, v) values ('products_check_all', app_private.products_check_all_live())
    on conflict (k) do update set v = excluded.v, at = now();
  end if;
  update app_private.page_cache set at = greatest(at, app_private.data_stamp());
  return app_private.overview_restock() || jsonb_build_object('pages', n + 2);
end $$;
revoke all on function public.refresh_overview_cache() from public, anon, authenticated;

do $$ begin
  if app_private.warm_pages() = 0 then return; end if;   -- sets the admin's claims for this transaction
  insert into app_private.page_cache (k, v) values ('products_check_all', app_private.products_check_all_live())
  on conflict (k) do update set v = excluded.v, at = now();
  perform app_private.warm_net_profit();
  insert into app_private.page_cache (k, v)
    select 'noon_problems', coalesce(jsonb_agg(to_jsonb(r)), '[]') from app_private.noon_problems_live() r
  on conflict (k) do update set v = excluded.v, at = now();
end $$;
update app_private.page_cache set at = greatest(at, app_private.data_stamp());
