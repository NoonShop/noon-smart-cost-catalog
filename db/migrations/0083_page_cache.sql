-- =====================================================================
-- Noon Smart Cost Catalog — 0083: no more «statement timeout», and the heavy pages from a nightly copy (2026-12-20)
-- 1. A signed-in page may now run 30 s (was 8 s): a slow page shows late instead of failing.
-- 2. The heavy lists (restock, liquidation, real profit, returns, shortage, Noon stock) are computed after each Noon
--    sync and the morning Odoo job, and kept. A page reads the kept copy while nothing it depends on changed since
--    (Noon sync, Odoo, a product, the settings); otherwise it computes live, as before. Same rows, same columns.
-- =====================================================================
alter role authenticated set statement_timeout = '30s';
notify pgrst, 'reload config';

create table if not exists app_private.page_cache (k text primary key, v jsonb not null, at timestamptz not null default now());
create table if not exists app_private.cache_stamp (id int primary key default 1 check (id = 1), at timestamptz not null default now());
insert into app_private.cache_stamp (id, at) values (1, now()) on conflict (id) do nothing;

-- when anything a kept page depends on last changed (the syncs bump cache_stamp when they finish)
create or replace function app_private.data_stamp()
returns timestamptz language sql stable security definer set search_path = public, app_private as $$
  select greatest((select at from app_private.cache_stamp where id = 1),
                  (select max(updated_at) from public.products),
                  (select max(updated_at) from public.app_settings),
                  '-infinity'::timestamptz)
$$;
create or replace function app_private.cache_get(p_k text)
returns jsonb language sql stable security definer set search_path = public, app_private as $$
  select v from app_private.page_cache where k = p_k and at >= app_private.data_stamp()
$$;

-- restock_list
alter function public.restock_list(boolean) set schema app_private;
alter function app_private.restock_list(boolean) rename to restock_list_live;
revoke all on function app_private.restock_list_live(boolean) from public, anon, authenticated;
drop type if exists app_private.restock_list_row;
create type app_private.restock_list_row as (product_id bigint, sku text, product_name text, barcode text, category text, live boolean,
  quantity integer, final_cost numeric, noon_price numeric,
  stock integer, in_transit integer, units_30 integer, units_90 integer, units_730 integer, last_order_at timestamptz,
  daily_rate numeric, rate_basis text, cover_days numeric, status text,
  need_min integer, need_max integer, showroom_packs integer, shared_barcode boolean,
  po_packs integer, po_next_date timestamptz, po_names text,
  transfer_qty integer, buy_qty integer, need_value numeric, buy_value numeric,
  growth_status text, stag_status text);
create or replace function public.restock_list(p_all boolean default false)
returns setof app_private.restock_list_row language plpgsql stable security definer set search_path = public, app_private as $$
declare v jsonb;
begin
  v := case when app_private.is_active_member() then app_private.cache_get('restock_list:' || p_all) end;   -- not a member: the live list says so
  if v is null then
    return query select * from app_private.restock_list_live(p_all);
  else
    return query select * from jsonb_populate_recordset(null::app_private.restock_list_row, v);
  end if;
end $$;
revoke all on function public.restock_list(boolean) from public, anon;
grant execute on function public.restock_list(boolean) to authenticated;

-- liquidation_list
alter function public.liquidation_list() set schema app_private;
alter function app_private.liquidation_list() rename to liquidation_list_live;
revoke all on function app_private.liquidation_list_live() from public, anon, authenticated;
drop type if exists app_private.liquidation_list_row;
create type app_private.liquidation_list_row as (product_id bigint, sku text, product_name text, category text, live boolean, stag_status text, stag_label text,
               stock integer, final_cost numeric, locked_value numeric, units_30 integer, days_no_sale integer, days_since_in integer,
               current_price numeric, margin_now numeric, profit_now numeric, breakeven numeric, clearance_price numeric,
               clearance_margin numeric, action text, action_code text);
create or replace function public.liquidation_list()
returns setof app_private.liquidation_list_row language plpgsql stable security definer set search_path = public, app_private as $$
declare v jsonb;
begin
  v := case when app_private.is_active_member() then app_private.cache_get('liquidation_list') end;   -- not a member: the live list says so
  if v is null then
    return query select * from app_private.liquidation_list_live();
  else
    return query select * from jsonb_populate_recordset(null::app_private.liquidation_list_row, v);
  end if;
end $$;
revoke all on function public.liquidation_list() from public, anon;
grant execute on function public.liquidation_list() to authenticated;

-- product_profit
alter function public.product_profit(int) set schema app_private;
alter function app_private.product_profit(int) rename to product_profit_live;
revoke all on function app_private.product_profit_live(int) from public, anon, authenticated;
drop type if exists app_private.product_profit_row;
create type app_private.product_profit_row as (product_id bigint, sku text, product_name text, category text, units integer, cancelled integer, revenue numeric,
               avg_price numeric, final_cost numeric, profit_per_unit numeric, profit numeric, margin numeric, current_price numeric,
               margin_now numeric);
create or replace function public.product_profit(p_days int default 30)
returns setof app_private.product_profit_row language plpgsql stable security definer set search_path = public, app_private as $$
declare v jsonb;
begin
  v := case when app_private.is_active_member() then app_private.cache_get('product_profit:' || p_days) end;   -- not a member: the live list says so
  if v is null then
    return query select * from app_private.product_profit_live(p_days);
  else
    return query select * from jsonb_populate_recordset(null::app_private.product_profit_row, v);
  end if;
end $$;
revoke all on function public.product_profit(int) from public, anon;
grant execute on function public.product_profit(int) to authenticated;

-- returns_report
alter function public.returns_report(int) set schema app_private;
alter function app_private.returns_report(int) rename to returns_report_live;
revoke all on function app_private.returns_report_live(int) from public, anon, authenticated;
drop type if exists app_private.returns_report_row;
create type app_private.returns_report_row as (product_id bigint, sku text, product_name text, category text, delivered integer, undeliverable integer,
               cancelled integer, return_rate numeric, cancel_rate numeric, unusual boolean, store_rate numeric);
create or replace function public.returns_report(p_days int default 90)
returns setof app_private.returns_report_row language plpgsql stable security definer set search_path = public, app_private as $$
declare v jsonb;
begin
  v := case when app_private.is_active_member() then app_private.cache_get('returns_report:' || p_days) end;   -- not a member: the live list says so
  if v is null then
    return query select * from app_private.returns_report_live(p_days);
  else
    return query select * from jsonb_populate_recordset(null::app_private.returns_report_row, v);
  end if;
end $$;
revoke all on function public.returns_report(int) from public, anon;
grant execute on function public.returns_report(int) to authenticated;

-- noon_shortage
alter function public.noon_shortage() set schema app_private;
alter function app_private.noon_shortage() rename to noon_shortage_live;
revoke all on function app_private.noon_shortage_live() from public, anon, authenticated;
drop type if exists app_private.noon_shortage_row;
create type app_private.noon_shortage_row as (barcode text, skus text, product_name text, from_day date, to_day date,
  stock_start numeric, sent numeric, returned numeric, sold numeric, expected numeric, stock_now numeric,
  gap numeric, gap_pct numeric, cost_per_piece numeric, gap_value numeric);
create or replace function public.noon_shortage()
returns setof app_private.noon_shortage_row language plpgsql stable security definer set search_path = public, app_private as $$
declare v jsonb;
begin
  v := case when app_private.is_active_member() then app_private.cache_get('noon_shortage') end;   -- not a member: the live list says so
  if v is null then
    return query select * from app_private.noon_shortage_live();
  else
    return query select * from jsonb_populate_recordset(null::app_private.noon_shortage_row, v);
  end if;
end $$;
revoke all on function public.noon_shortage() from public, anon;
grant execute on function public.noon_shortage() to authenticated;

-- noon_inventory (jsonb)
alter function public.noon_inventory(integer) set schema app_private;
alter function app_private.noon_inventory(integer) rename to noon_inventory_live;
revoke all on function app_private.noon_inventory_live(integer) from public, anon, authenticated;
create or replace function public.noon_inventory(p_days integer default 90)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
begin
  if not app_private.is_active_member() then return app_private.noon_inventory_live(p_days); end if;
  return coalesce(app_private.cache_get('noon_inventory:' || p_days), app_private.noon_inventory_live(p_days));
end $$;
revoke all on function public.noon_inventory(integer) from public, anon;
grant execute on function public.noon_inventory(integer) to authenticated;

-- compute and keep the common views of the heavy pages, as the first active admin (the lists show members' data only)
create or replace function app_private.warm_pages()
returns integer language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_admin uuid; n int := 0; d int; b boolean;
begin
  select id into v_admin from public.profiles where role = 'admin' and active order by created_at limit 1;
  if v_admin is null then return 0; end if;
  perform set_config('request.jwt.claim.sub', v_admin::text, true);
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claims', json_build_object('sub', v_admin, 'role', 'authenticated')::text, true);
  update app_private.cache_stamp set at = now() where id = 1;
  delete from app_private.page_cache;
  foreach b in array array[false, true] loop
    insert into app_private.page_cache (k, v) select 'restock_list:' || b, coalesce(jsonb_agg(to_jsonb(r)), '[]') from app_private.restock_list_live(b) r; n := n + 1;
  end loop;
  insert into app_private.page_cache (k, v) select 'liquidation_list', coalesce(jsonb_agg(to_jsonb(r)), '[]') from app_private.liquidation_list_live() r; n := n + 1;
  insert into app_private.page_cache (k, v) select 'noon_shortage', coalesce(jsonb_agg(to_jsonb(r)), '[]') from app_private.noon_shortage_live() r; n := n + 1;
  foreach d in array array[7, 30, 90] loop
    insert into app_private.page_cache (k, v) select 'product_profit:' || d, coalesce(jsonb_agg(to_jsonb(r)), '[]') from app_private.product_profit_live(d) r;
    insert into app_private.page_cache (k, v) select 'returns_report:' || d, coalesce(jsonb_agg(to_jsonb(r)), '[]') from app_private.returns_report_live(d) r;
    insert into app_private.page_cache (k, v) values ('noon_inventory:' || d, app_private.noon_inventory_live(d));
    n := n + 3;
  end loop;
  -- the kept copies are as new as the data they were computed from
  update app_private.page_cache set at = greatest(at, app_private.data_stamp());
  return n;
end $$;
revoke all on function app_private.warm_pages() from public, anon, authenticated;

-- run by the nightly jobs and at the end of every Noon sync (service role)
create or replace function public.refresh_overview_cache()
returns jsonb language plpgsql volatile security definer set search_path = public, app_private as $$
declare n int;
begin
  perform app_private.require_system();
  n := app_private.warm_pages();
  return app_private.overview_restock() || jsonb_build_object('pages', n);
end $$;
revoke all on function public.refresh_overview_cache() from public, anon, authenticated;

select app_private.warm_pages();
select app_private.overview_restock();
