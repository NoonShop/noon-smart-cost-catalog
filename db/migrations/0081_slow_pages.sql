-- =====================================================================
-- Noon Smart Cost Catalog — 0081: the slow pages (2026-12-20)
-- «canceling statement due to statement timeout»: two reads took ~22 s, over the 8 s limit a signed-in page has.
--  1. Noon problems (product page, «مشاكل نون»): every product was matched to the listing status and the content
--     checks by upper(btrim(partner_sku)), which no index covered, so each lookup read the whole table.
--  2. The dashboard: the restock counts were recomputed inside the page after each daily refresh (~20 s). The page now
--     reads the last counts kept; they are recomputed after the nightly jobs and right here.
-- =====================================================================
create index if not exists noon_listing_status_bpsku_idx on public.noon_listing_status (upper(btrim(partner_sku)));
create index if not exists noon_content_checks_bpsku_idx on public.noon_content_checks (upper(btrim(partner_sku)));
create index if not exists products_bpsku_idx on public.products (upper(btrim(partner_sku)));
analyze public.noon_listing_status; analyze public.noon_content_checks;

create or replace function app_private.overview_restock()
returns jsonb language plpgsql volatile security definer set search_path = public, app_private as $$
declare v jsonb;
begin
  select jsonb_build_object('out', count(*) filter (where status = 'out'), 'soon', count(*) filter (where status = 'soon'),
                            'value', round(coalesce(sum(need_value), 0)))
    into v from public.restock_list(false) where status in ('out', 'soon');
  insert into app_private.overview_cache (k, v, at) values ('restock', v, now())
  on conflict (k) do update set v = excluded.v, at = excluded.at;
  return v;
end $$;
revoke all on function app_private.overview_restock() from public, anon, authenticated;

-- run by the nightly jobs (service role) after Odoo and Noon data change
create or replace function public.refresh_overview_cache()
returns jsonb language plpgsql volatile security definer set search_path = public, app_private as $$
begin
  perform app_private.require_system();
  return app_private.overview_restock();
end $$;
revoke all on function public.refresh_overview_cache() from public, anon, authenticated;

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
  -- the restock list takes many seconds: the page reads the last counts kept (even from before the latest refresh) and
  -- the counts are recomputed by public.refresh_overview_cache() after the nightly jobs; computed here only if none kept
  select c.v || jsonb_build_object('at', c.at, 'stale', c.at < coalesce(v_data_at, '-infinity'))
    into v_restock from app_private.overview_cache c where c.k = 'restock';
  if v_restock is null then
    v_restock := app_private.overview_restock();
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

select app_private.overview_restock();
