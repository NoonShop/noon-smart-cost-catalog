-- =====================================================================
-- Noon Smart Cost Catalog — 0085: «مشاكل نون» from the kept copy too (2026-12-20)
-- noon_problems() took 3–6 s. Same as 0083: computed after each sync and kept; live when something changed since.
-- =====================================================================
alter function public.noon_problems() set schema app_private;
alter function app_private.noon_problems() rename to noon_problems_live;
revoke all on function app_private.noon_problems_live() from public, anon, authenticated;
drop type if exists app_private.noon_problems_row;
create type app_private.noon_problems_row as (id bigint, sku text, product_name text, live boolean, stock integer, problems jsonb);

create or replace function public.noon_problems()
returns setof app_private.noon_problems_row language plpgsql stable security definer set search_path = public, app_private as $$
declare v jsonb;
begin
  v := case when app_private.is_active_member() then app_private.cache_get('noon_problems') end;
  if v is null then
    return query select * from app_private.noon_problems_live();
  else
    return query select * from jsonb_populate_recordset(null::app_private.noon_problems_row, v);
  end if;
end $$;
revoke all on function public.noon_problems() from public, anon;
grant execute on function public.noon_problems() to authenticated;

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
  update app_private.page_cache set at = greatest(at, app_private.data_stamp());
  return app_private.overview_restock() || jsonb_build_object('pages', n + 1);
end $$;
revoke all on function public.refresh_overview_cache() from public, anon, authenticated;

do $$ begin
  perform app_private.warm_pages();
  perform app_private.warm_net_profit();
  insert into app_private.page_cache (k, v)
    select 'noon_problems', coalesce(jsonb_agg(to_jsonb(r)), '[]') from app_private.noon_problems_live() r
  on conflict (k) do update set v = excluded.v, at = now();
end $$;
update app_private.page_cache set at = greatest(at, app_private.data_stamp());
