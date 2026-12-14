-- =====================================================================
-- Noon Smart Cost Catalog — 0066: net profit by the day the piece was SOLD (2026-12-14)
--   Noon's finance report dates a line by its weekly settlement (transaction_date), so by that date the profit
--   came in lumps. Each line now counts on its order day (order_date), which matches the daily sales report.
--   The last day taken from the finance report = the latest order day it already covers (≥ 90 % of that day's
--   shipped pieces, it fills in over about a week); every day after that is estimated from the daily sales report.
-- =====================================================================

drop index if exists public.noon_item_fees_tday_idx;
create index if not exists noon_item_fees_oday_idx on public.noon_item_fees (order_date);

create or replace function app_private.net_profit_cutoff()
returns date language sql stable security definer set search_path = public, app_private as $$
  with f as (select order_date d, count(*) u from public.noon_item_fees
              where transaction_type = 'order' and order_date > current_date - 90 group by 1),
       s as (select day d, sum(shipped_units) u from public.noon_daily_sales where day > current_date - 90 group by 1)
  select coalesce(
    (select max(f.d) from f join s using (d) where f.u >= 0.9 * s.u),
    (select max(order_date) from public.noon_item_fees where transaction_type = 'order'))
$$;
revoke all on function app_private.net_profit_cutoff() from public, anon, authenticated;

create or replace function app_private.net_profit_rows(p_from date, p_to date)
returns table (d date, product_id bigint, k text, units integer, sales numeric, fees numeric, adj numeric, est boolean)
language sql stable security definer set search_path = public, app_private as $$
  with lim as (
    select app_private.net_profit_cutoff() as last_fee,
           (select health_rate / 100 from public.pricing_settings where id = 1) as rate
  ),
  raw as (
    select f.order_date as d, upper(f.sku) as rk,
           count(*) filter (where f.transaction_type = 'order')::int as units,
           coalesce(sum(f.net_proceeds) filter (where f.transaction_type = 'order'), 0) as sales,
           coalesce(sum(f.total - f.net_proceeds) filter (where f.transaction_type = 'order'), 0) as fees,
           coalesce(sum(f.total) filter (where f.transaction_type <> 'order'), 0) as adj,
           false as est
      from public.noon_item_fees f, lim
     where f.order_date between p_from and least(p_to, lim.last_fee) and f.sku is not null and f.sku <> ''
     group by 1, 2
    union all
    select s.day, upper(s.sku), coalesce(s.shipped_units, 0)::int, coalesce(s.revenue_shipped, 0),
           -round(coalesce(s.revenue_shipped, 0) * lim.rate, 2), 0, true
      from public.noon_daily_sales s, lim
     where s.day between greatest(p_from, coalesce(lim.last_fee, p_from - 1) + 1) and p_to
       and (coalesce(s.shipped_units, 0) > 0 or coalesce(s.revenue_shipped, 0) <> 0)
  ),
  keys as (select rk, app_private.order_site_key(rk) as k from (select distinct rk from raw) x)
  select r.d, p.id, keys.k, r.units, r.sales, r.fees, r.adj, r.est
    from raw r join keys using (rk)
    left join public.products p on upper(p.sku) = keys.k
$$;
revoke all on function app_private.net_profit_rows(date, date) from public, anon, authenticated;

create or replace function public.net_profit(p_from date default null, p_to date default null)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare
  v_to date; v_from date; v_days int; v_ads numeric; v_rate numeric; v_last_fee date; v_last_sales date;
  out jsonb;
begin
  if not (app_private.has_role(array['admin']::public.app_role[]) or app_private.team_can(auth.uid(), 'team_manage')) then
    raise exception 'صافي الربح للمديرين بس' using errcode = '42501';
  end if;
  select max(day) into v_last_sales from public.noon_daily_sales;
  v_last_fee := app_private.net_profit_cutoff();
  v_to := least(coalesce(p_to, v_last_sales, current_date), coalesce(v_last_sales, current_date));
  v_from := coalesce(p_from, v_to - 29);
  if v_from > v_to then raise exception 'بداية الفترة بعد نهايتها' using errcode = '22023'; end if;
  if v_to - v_from > 730 then raise exception 'أقصى فترة سنتين' using errcode = '22023'; end if;
  v_days := v_to - v_from + 1;
  select ads_pct / 100, health_rate into v_ads, v_rate from public.pricing_settings where id = 1;

  with r as (select * from app_private.net_profit_rows(v_from, v_to)),
  rp as (select * from app_private.net_profit_rows(v_from - v_days, v_from - 1)),
  c as (   -- each row with its cost (null = the product has no cost → left out of the profit)
    select r.*, p.final_cost * r.units as cost, round(r.sales * v_ads, 2) as ads
      from r left join public.products p on p.id = r.product_id
  ),
  cp as (select rp.*, p.final_cost * rp.units as cost, round(rp.sales * v_ads, 2) as ads
           from rp left join public.products p on p.id = rp.product_id),
  tot as (
    select coalesce(sum(units) filter (where cost is not null), 0) as units,
           coalesce(sum(sales) filter (where cost is not null), 0) as sales,
           coalesce(sum(fees) filter (where cost is not null), 0) as fees,
           coalesce(sum(adj) filter (where cost is not null), 0) as adj,
           coalesce(sum(cost), 0) as cost,
           coalesce(sum(ads) filter (where cost is not null), 0) as ads,
           coalesce(sum(sales) filter (where cost is null), 0) as nc_sales,
           coalesce(sum(units) filter (where cost is null), 0) as nc_units,
           count(distinct coalesce(product_id::text, k)) filter (where cost is null and units > 0) as nc_products,
           count(distinct k) filter (where product_id is null) as unmatched,
           coalesce(sum(sales) filter (where est), 0) as est_sales,
           min(d) filter (where est) as est_from
      from c
  ),
  prev as (
    select coalesce(sum(sales) filter (where cost is not null), 0) as sales,
           coalesce(sum(sales + fees + adj - cost - ads) filter (where cost is not null), 0) as net,
           count(*) > 0 as has
      from cp
  ),
  daily as (
    select d, sum(sales) filter (where cost is not null) as sales,
           sum(sales + fees + adj - cost - ads) filter (where cost is not null) as net,
           sum(sales) filter (where cost is null) as nc_sales, bool_or(est) as est
      from c group by d
  ),
  prod as (
    select c.product_id, max(c.k) as k, sum(c.units)::int as units, sum(c.sales) as sales, sum(c.fees) as fees,
           sum(c.adj) as adj, sum(c.cost) as cost, sum(c.ads) as ads, bool_or(c.est) as est
      from c group by c.product_id, case when c.product_id is null then c.k end
  )
  select jsonb_build_object(
    'from', v_from, 'to', v_to, 'days', v_days, 'last_actual_day', v_last_fee, 'last_sales_day', v_last_sales,
    'ads_pct', v_ads * 100, 'contract_pct', v_rate, 'ads_estimated', true,
    'totals', (select jsonb_build_object('units', units, 'sales', round(sales, 2), 'fees', round(fees, 2), 'adj', round(adj, 2),
                 'cost', round(cost, 2), 'ads', round(ads, 2), 'net', round(sales + fees + adj - cost - ads, 2),
                 'nc_sales', round(nc_sales, 2), 'nc_units', nc_units, 'nc_products', nc_products, 'unmatched', unmatched,
                 'est_sales', round(est_sales, 2), 'est_from', est_from) from tot),
    'prev', (select jsonb_build_object('from', v_from - v_days, 'to', v_from - 1, 'sales', round(sales, 2), 'net', round(net, 2), 'has', has) from prev),
    'daily', coalesce((select jsonb_agg(jsonb_build_object('d', d, 'sales', round(coalesce(sales, 0), 2), 'net', round(coalesce(net, 0), 2),
                 'nc_sales', round(coalesce(nc_sales, 0), 2), 'est', est) order by d) from daily), '[]'),
    'products', coalesce((select jsonb_agg(jsonb_build_object(
                 'product_id', x.product_id, 'sku', coalesce(p.sku, x.k), 'name', p.product_name, 'category', p.category,
                 'units', x.units, 'sales', round(x.sales, 2), 'fees', round(x.fees + x.adj, 2), 'cost', round(x.cost, 2),
                 'ads', round(x.ads, 2), 'net', case when x.cost is not null then round(x.sales + x.fees + x.adj - x.cost - x.ads, 2) end,
                 'fee_pct', case when x.sales > 0 then round(-100 * (x.fees + x.adj) / x.sales, 1) end,
                 'est', x.est, 'known', x.product_id is not null) order by x.sales desc)
               from prod x left join public.products p on p.id = x.product_id), '[]')
  ) into out;
  return out;
end $$;
revoke all on function public.net_profit(date, date) from public, anon;
grant execute on function public.net_profit(date, date) to authenticated;
