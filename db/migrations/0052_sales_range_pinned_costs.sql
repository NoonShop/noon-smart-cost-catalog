-- =====================================================================
-- Noon Smart Cost Catalog — 0052: a product's Noon sales for any period, and the products whose cost is pinned (2026-12-09)
--
--   * noon_product_sales(sku, from, to): the product page chart for any period (yesterday … a year, or custom):
--     a row per day (per week when the period is longer than 120 days) and the period's totals, with the same
--     length of time just before it for comparison.
--   * pinned_costs(): every product whose cost is typed in by hand and pinned (cost_locked) — since when, by whom, the note,
--     and what Odoo's latest purchase order says now (the nightly cost refresh records it without changing the cost),
--     so a forgotten pin shows up.
-- =====================================================================

create or replace function public.noon_product_sales(p_sku text, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_days int; v_weekly boolean; v_prev_from date; v_prev_to date;
begin
  if not app_private.is_active_member() then raise exception 'ليس لديك صلاحية لهذه العملية' using errcode = '42501'; end if;
  if p_from is null or p_to is null or p_to < p_from then raise exception 'الفترة غلط' using errcode = '22023'; end if;
  v_days := p_to - p_from + 1;
  if v_days > 731 then raise exception 'أقصى فترة سنتين' using errcode = '22023'; end if;
  v_weekly := v_days > 120;
  v_prev_to := p_from - 1;
  v_prev_from := p_from - v_days;
  return (
    with d as (
      select g::date as day from generate_series(p_from, p_to, interval '1 day') g),
    sales as (
      select s.day, s.gross_units, s.shipped_units, s.revenue_shipped, s.your_visitors, s.total_visitors, s.buy_box_pct
        from public.noon_daily_sales s where upper(s.sku) = upper(p_sku) and s.day between v_prev_from and p_to),
    stock as (
      select st.day, st.qty from public.noon_daily_stock st where upper(st.sku) = upper(p_sku) and st.day between p_from and p_to),
    stock_days as (select distinct day from public.noon_daily_stock where day between p_from and p_to),
    daily as (
      select d.day, s.gross_units units, s.revenue_shipped revenue, s.your_visitors visitors, s.total_visitors, s.buy_box_pct,
             case when sd.day is not null then coalesce(st.qty, 0) end stock
        from d left join sales s on s.day = d.day left join stock_days sd on sd.day = d.day left join stock st on st.day = d.day),
    buckets as (
      select case when v_weekly then date_trunc('week', day)::date else day end as day,
             sum(units) units, sum(revenue) revenue, sum(visitors) visitors, sum(total_visitors) total_visitors,
             round(avg(buy_box_pct), 1) buy_box_pct,
             (array_agg(stock order by day desc) filter (where stock is not null))[1] stock,
             count(*) days
        from daily group by 1)
    select jsonb_build_object(
      'from', p_from, 'to', p_to, 'days', v_days, 'bucket', case when v_weekly then 'week' else 'day' end,
      'last_day', (select max(day) from public.noon_daily_sales),
      'rows', coalesce((select jsonb_agg(to_jsonb(b) order by b.day) from buckets b), '[]'),
      'total', (select jsonb_build_object(
                  'units', coalesce(sum(units), 0), 'revenue', coalesce(sum(revenue), 0), 'visitors', coalesce(sum(visitors), 0),
                  'days_sold', count(*) filter (where units > 0), 'buy_box_pct', round(avg(buy_box_pct), 1),
                  'conversion', case when sum(visitors) > 0 then round(sum(units)::numeric * 100 / sum(visitors), 2) end,
                  'best_day', (select to_jsonb(x) from (select day, units from daily where units > 0 order by units desc, day desc limit 1) x))
                from daily),
      'prev', (select jsonb_build_object('from', v_prev_from, 'to', v_prev_to,
                                         'units', coalesce(sum(gross_units), 0), 'revenue', coalesce(sum(revenue_shipped), 0))
                 from sales where day between v_prev_from and v_prev_to))
  );
end $$;
revoke all on function public.noon_product_sales(text, date, date) from public, anon;
grant execute on function public.noon_product_sales(text, date, date) to authenticated;

create or replace function public.pinned_costs()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
begin
  if not app_private.is_active_member() then raise exception 'ليس لديك صلاحية لهذه العملية' using errcode = '42501'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', p.id, 'sku', p.sku, 'product_name', p.product_name, 'unit_price', p.unit_price, 'final_cost', p.final_cost,
             'pinned_at', coalesce(h.created_at, p.cost_updated_at), 'note', h.note,
             'pinned_by', (select coalesce(nullif(btrim(x.full_name), ''), x.email) from public.profiles x where x.id = h.changed_by),
             'odoo_price', nullif(r.details->>'odoo_unit_price', '')::numeric, 'odoo_po', r.details->>'odoo_po',
             'odoo_vendor', r.details->>'odoo_vendor', 'odoo_checked_at', r.created_at,
             'diff_pct', case when nullif(r.details->>'odoo_unit_price', '')::numeric > 0 and p.unit_price > 0
                              then round((nullif(r.details->>'odoo_unit_price', '')::numeric - p.unit_price) * 100 / p.unit_price, 1) end)
           order by coalesce(h.created_at, p.cost_updated_at))
      from public.products p
      left join lateral (select c.created_at, c.note, c.changed_by from public.cost_history c
                          where c.product_id = p.id and c.change_type = 'manual_cost' order by c.id desc limit 1) h on true
      left join lateral (select x.details, x.created_at from public.cost_run_results x
                          where x.product_id = p.id and x.result = 'skipped_locked' order by x.id desc limit 1) r on true
     where p.cost_locked), '[]');
end $$;
revoke all on function public.pinned_costs() from public, anon;
grant execute on function public.pinned_costs() to authenticated;

-- the store's daily Noon sales (all products) for the dashboard chart: the last p_days days up to the last reported day
create or replace function public.store_daily(p_days int default 60)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_last date;
begin
  if not app_private.is_active_member() then raise exception 'ليس لديك صلاحية لهذه العملية' using errcode = '42501'; end if;
  select max(day) into v_last from public.noon_daily_sales;
  if v_last is null then return '[]'; end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object('day', x.d, 'units', x.u, 'revenue', x.r) order by x.d)
      from (select g::date d, coalesce(sum(s.gross_units), 0) u, round(coalesce(sum(s.revenue_shipped), 0)) r
              from generate_series(v_last - (least(greatest(coalesce(p_days, 60), 7), 400) - 1), v_last, interval '1 day') g
              left join public.noon_daily_sales s on s.day = g::date
             group by 1) x), '[]');
end $$;
revoke all on function public.store_daily(int) from public, anon;
grant execute on function public.store_daily(int) to authenticated;
