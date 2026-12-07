-- =====================================================================
-- Noon Smart Cost Catalog — 0035: Noon numbers per product kept in a table (fix "statement timeout")
--
-- v_noon_product_stats added up ALL of Noon's daily sales every time the catalog, a product page or an export
-- asked for it. With months of sales (old data read since 2026-12) that passed Supabase's 8-second limit for
-- signed-in users ("canceling statement due to statement timeout"). Now the same numbers are computed once
-- after every sync into public.noon_product_stats_cache, and v_noon_product_stats reads that table — same
-- columns, so every screen keeps working unchanged, only fast.
-- Refreshed by public.refresh_movement() (daily sync, Odoo transfers, one-product update, old-data reading).
-- =====================================================================

-- the original computation, now private: only the refresh uses it
create or replace view app_private.v_noon_product_stats_live as
with d as (select max(day) as last_day from public.noon_daily_sales),
sd as (select max(day) as stock_day from public.noon_daily_stock),
s as (
  select upper(x.sku) as k,
         sum(x.gross_units) filter (where x.day > d.last_day - 30) as units_30,
         sum(x.gross_units) filter (where x.day <= d.last_day - 30 and x.day > d.last_day - 60) as units_prev_30,
         sum(x.revenue_shipped) filter (where x.day > d.last_day - 30) as revenue_30,
         sum(x.your_visitors) filter (where x.day > d.last_day - 30) as visitors_30,
         max(x.day) filter (where x.gross_units > 0) as last_sale_day
    from public.noon_daily_sales x cross join d
   group by 1
),
bb as (
  select distinct on (upper(x.sku)) upper(x.sku) as k, x.buy_box_pct, x.day
    from public.noon_daily_sales x cross join d
   where x.day > d.last_day - 7 and x.buy_box_pct is not null
   order by upper(x.sku), x.day desc
),
st as (
  select upper(x.sku) as k, sum(x.qty)::int as qty
    from public.noon_daily_stock x cross join sd
   where x.day = sd.stock_day
   group by 1
),
keys as (
  select upper(sku) as k from public.noon_offers
  union select k from s
  union select k from st
)
select keys.k,
       o.sku as noon_sku, o.listed, o.is_active, o.noon_status, o.price, o.sale_price, o.sale_start, o.sale_end,
       o.active_price, o.first_seen_at,
       coalesce(s.units_30, 0)::int as units_30, coalesce(s.units_prev_30, 0)::int as units_prev_30,
       coalesce(s.revenue_30, 0) as revenue_30, coalesce(s.visitors_30, 0)::int as visitors_30, s.last_sale_day,
       bb.buy_box_pct, bb.day as buy_box_day,
       case when bb.buy_box_pct is null then 'none' when bb.buy_box_pct >= 100 then 'winning' else 'partial' end as buy_box_state,
       case when sd.stock_day is null then null else coalesce(st.qty, 0) end as stock_qty, sd.stock_day,
       (select last_day from d) as sales_last_day
  from keys
  cross join sd
  left join public.noon_offers o on upper(o.sku) = keys.k
  left join s on s.k = keys.k
  left join bb on bb.k = keys.k
  left join st on st.k = keys.k;

create table if not exists public.noon_product_stats_cache as
  select * from app_private.v_noon_product_stats_live with no data;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'noon_product_stats_cache_pkey') then
    alter table public.noon_product_stats_cache add constraint noon_product_stats_cache_pkey primary key (k);
  end if;
end $$;
alter table public.noon_product_stats_cache enable row level security;
do $$ begin
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'noon_product_stats_cache'
                 and policyname = 'members_read') then
    create policy members_read on public.noon_product_stats_cache for select to authenticated
      using ((select app_private.is_active_member()));
  end if;
end $$;
revoke all on public.noon_product_stats_cache from anon, authenticated;
grant select on public.noon_product_stats_cache to authenticated;

-- delete + insert (not truncate): readers keep seeing the old numbers until the new ones are committed
create or replace function app_private.refresh_noon_stats()
returns integer language plpgsql security definer set search_path = public, app_private as $$
declare n int;
begin
  delete from public.noon_product_stats_cache;
  insert into public.noon_product_stats_cache select * from app_private.v_noon_product_stats_live;
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function app_private.refresh_noon_stats() from public, anon, authenticated;

-- same name and columns as before → catalog, product page and exports unchanged
create or replace view public.v_noon_product_stats with (security_invoker = true) as
  select * from public.noon_product_stats_cache;
revoke all on public.v_noon_product_stats from anon;
grant select on public.v_noon_product_stats to authenticated;

create or replace function public.refresh_movement()
returns integer language plpgsql security definer set search_path = public, app_private as $$
begin
  perform app_private.require_system();
  perform app_private.refresh_noon_stats();
  return app_private.refresh_movement();
end $$;
revoke all on function public.refresh_movement() from public, anon, authenticated;

select app_private.refresh_noon_stats();
