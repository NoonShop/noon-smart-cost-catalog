-- =====================================================================
-- Noon Smart Cost Catalog — 0084: «صافي الربح» from the kept copy too (2026-12-20)
-- net_profit took ~7 s. Same idea as 0083: the copy for the usual periods (last 7 / 30 / 90 days, this month) is
-- computed after each sync; other periods, or after a change, are computed live. Managers only, as before.
-- =====================================================================
create or replace function app_private.data_stamp()
returns timestamptz language sql stable security definer set search_path = public, app_private as $$
  select greatest((select at from app_private.cache_stamp where id = 1),
                  (select max(updated_at) from public.products),
                  (select max(updated_at) from public.app_settings),
                  (select (to_jsonb(ps)->>'updated_at')::timestamptz from public.pricing_settings ps where id = 1),
                  '-infinity'::timestamptz)
$$;

alter function public.net_profit(date, date) set schema app_private;
alter function app_private.net_profit(date, date) rename to net_profit_live;
revoke all on function app_private.net_profit_live(date, date) from public, anon, authenticated;

create or replace function app_private.net_profit_key(p_from date, p_to date)
returns text language sql stable security definer set search_path = public, app_private as $$
  with t as (select least(coalesce(p_to, m, current_date), coalesce(m, current_date)) as t
               from (select max(day) as m from public.noon_daily_sales) x)
  select 'net_profit:' || coalesce(p_from, t.t - 29) || ':' || t.t from t
$$;

create or replace function public.net_profit(p_from date default null, p_to date default null)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v jsonb;
begin
  if app_private.has_role(array['admin']::public.app_role[]) or app_private.team_can(auth.uid(), 'team_manage') then
    v := app_private.cache_get(app_private.net_profit_key(p_from, p_to));
  end if;
  return coalesce(v, app_private.net_profit_live(p_from, p_to));   -- not a manager: the live one refuses, as before
end $$;
revoke all on function public.net_profit(date, date) from public, anon;
grant execute on function public.net_profit(date, date) to authenticated;

create or replace function app_private.warm_net_profit()
returns integer language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_last date; d int; n int := 0; f date;
begin
  select max(day) into v_last from public.noon_daily_sales;
  if v_last is null then return 0; end if;
  foreach d in array array[7, 30, 90] loop
    f := v_last + 1 - d;
    insert into app_private.page_cache (k, v) values (app_private.net_profit_key(f, v_last), app_private.net_profit_live(f, v_last))
    on conflict (k) do update set v = excluded.v, at = now();
    n := n + 1;
  end loop;
  f := date_trunc('month', v_last)::date;
  insert into app_private.page_cache (k, v) values (app_private.net_profit_key(f, v_last), app_private.net_profit_live(f, v_last))
  on conflict (k) do update set v = excluded.v, at = now();
  return n + 1;
end $$;
revoke all on function app_private.warm_net_profit() from public, anon, authenticated;

-- warm_pages (0083) + net profit; same claims (the first active admin) set by warm_pages for this transaction
create or replace function public.refresh_overview_cache()
returns jsonb language plpgsql volatile security definer set search_path = public, app_private as $$
declare n int;
begin
  perform app_private.require_system();
  n := app_private.warm_pages();
  n := n + app_private.warm_net_profit();
  update app_private.page_cache set at = greatest(at, app_private.data_stamp());
  return app_private.overview_restock() || jsonb_build_object('pages', n);
end $$;
revoke all on function public.refresh_overview_cache() from public, anon, authenticated;

do $$ begin perform app_private.warm_pages(); perform app_private.warm_net_profit(); end $$;
update app_private.page_cache set at = greatest(at, app_private.data_stamp());
