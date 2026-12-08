-- =====================================================================
-- Noon Smart Cost Catalog — 0049: «نظرة المدير» keeps the restock counts (2026-12-08)
-- The restock list takes ~4 s on live data; the overview reuses its last counts until the daily refresh
-- (product_movement.computed_at) or a restock setting changes, so the dashboard opens fast.
-- =====================================================================

create table app_private.overview_cache (k text primary key, v jsonb not null, at timestamptz not null default now());

-- settings changes stamp updated_at (the upsert in set_noon_tool_settings leaves it as it was)
create or replace function app_private.tg_settings_touch()
returns trigger language plpgsql as $$ begin new.updated_at := now(); return new; end $$;
create trigger app_settings_touch before update on public.app_settings for each row execute function app_private.tg_settings_touch();

create or replace function public.manager_overview()
returns jsonb language plpgsql volatile security definer set search_path = public, app_private as $$
declare
  v_day date; v_stock_day date; j jsonb := '{}'; v_target numeric; v_restock jsonb; v_data_at timestamptz;
begin
  if not app_private.is_active_member() then raise exception 'غير مصرح' using errcode = '42501'; end if;
  select max(day) into v_day from public.noon_daily_sales;
  select max(day) into v_stock_day from public.noon_daily_stock;
  select target_pct into v_target from public.pricing_settings where id = 1;

  -- sales: the last day in Noon's report vs the 7 days before it
  j := j || jsonb_build_object('sales', (
    select jsonb_build_object('day', v_day,
             'units', coalesce(sum(gross_units) filter (where day = v_day), 0),
             'revenue', round(coalesce(sum(revenue_shipped) filter (where day = v_day), 0)),
             'avg_units_7', round(coalesce(sum(gross_units) filter (where day < v_day and day >= v_day - 7), 0) / 7.0, 1),
             'avg_revenue_7', round(coalesce(sum(revenue_shipped) filter (where day < v_day and day >= v_day - 7), 0) / 7.0),
             'units_30', coalesce(sum(gross_units) filter (where day > v_day - 30), 0),
             'revenue_30', round(coalesce(sum(revenue_shipped) filter (where day > v_day - 30), 0)))
      from public.noon_daily_sales where day > v_day - 30));

  -- Noon stock and its value at cost
  j := j || jsonb_build_object('stock', (
    select jsonb_build_object('day', v_stock_day, 'units', coalesce(sum(s.qty), 0),
             'value', round(coalesce(sum(s.qty * p.final_cost), 0)), 'no_cost', count(*) filter (where p.final_cost is null and s.qty > 0))
      from (select upper(sku) as k, sum(qty) as qty from public.noon_daily_stock where day = v_stock_day group by 1) s
      left join public.products p on upper(p.sku) = s.k));

  -- restock (the list takes a few seconds, so its counts are kept until the next daily refresh / settings change)
  select greatest((select max(computed_at) from public.product_movement), (select max(updated_at) from public.app_settings where key = 'restock'))
    into v_data_at;
  select c.v into v_restock from app_private.overview_cache c where c.k = 'restock' and c.at >= coalesce(v_data_at, '-infinity');
  if v_restock is null then
    select jsonb_build_object('out', count(*) filter (where status = 'out'), 'soon', count(*) filter (where status = 'soon'),
                              'value', round(coalesce(sum(need_value), 0)))
      into v_restock from public.restock_list(false) where status in ('out', 'soon');
    insert into app_private.overview_cache (k, v, at) values ('restock', v_restock, now())
    on conflict (k) do update set v = excluded.v, at = excluded.at;
  end if;
  j := j || jsonb_build_object('restock', v_restock);

  -- problems worth a look today
  j := j || jsonb_build_object('issues', jsonb_build_object(
    'not_live', (select count(*) from public.product_movement m join public.products p on p.id = m.product_id
                   join public.noon_listing_status ls on upper(ls.sku) = upper(p.sku)
                  where ls.live is false and coalesce(m.stock_qty, 0) > 0),
    'buy_box_lost', (select count(*) from public.noon_product_stats_cache c where c.units_30 > 0 and c.buy_box_pct is not null and c.buy_box_pct < 100),
    'losing', (select count(*) from public.product_prices pp join public.product_movement m on m.product_id = pp.product_id
                where pp.margin_now < 0 and coalesce(m.stock_qty, 0) > 0),
    'below_target', (select count(*) from public.product_prices pp join public.product_movement m on m.product_id = pp.product_id
                      where pp.margin_now * 100 < v_target and coalesce(m.stock_qty, 0) > 0),
    'cost_up', (select count(*) from public.cost_alerts(90)),
    'expired', (select count(*) from public.product_expiry where expiry_date < current_date),
    'expiring_30', (select count(*) from public.product_expiry where expiry_date between current_date and current_date + 30),
    'stagnant', (select count(*) from public.product_movement where stag_status in ('high', 'medium') and coalesce(stock_qty, 0) > 0),
    'stagnant_value', (select round(coalesce(sum(m.stock_qty * p.final_cost), 0)) from public.product_movement m join public.products p on p.id = m.product_id
                        where m.stag_status in ('high', 'medium') and coalesce(m.stock_qty, 0) > 0),
    'stopped', (select count(*) from public.product_movement where growth_status = 'stopped'),
    'no_cost', (select count(*) from public.products where final_cost is null)));

  -- biggest movers (last 30 days vs the 30 before, products selling 10+ a month)
  j := j || jsonb_build_object('movers', jsonb_build_object(
    'up', coalesce((select jsonb_agg(x) from (select p.sku, p.product_name, m.units_30, m.units_prev_30, m.growth_pct
                                                 from public.product_movement m join public.products p on p.id = m.product_id
                                                where greatest(m.units_30, m.units_prev_30) >= 10 and m.growth_pct > 0
                                                order by m.units_30 - m.units_prev_30 desc limit 5) x), '[]'),
    'down', coalesce((select jsonb_agg(x) from (select p.sku, p.product_name, m.units_30, m.units_prev_30, m.growth_pct
                                                   from public.product_movement m join public.products p on p.id = m.product_id
                                                  where greatest(m.units_30, m.units_prev_30) >= 10 and m.growth_pct < 0
                                                  order by m.units_30 - m.units_prev_30 limit 5) x), '[]')));
  return j;
end $$;
revoke all on function public.manager_overview() from public, anon;
grant execute on function public.manager_overview() to authenticated;
