-- =====================================================================
-- Noon Smart Cost Catalog — 0073: one call for the top of the product page (2026-12-15)
--   The new product page header and its 5 number cards: final price (and the own price / discount behind it),
--   cost, profit per piece + margin against the target, pieces sold in the last 30 days (by day, against the 30
--   before), Noon stock and how many days it lasts, and the status chips (Live, Buy Box, a running offer).
--   Same numbers the rest of the site shows (product_prices, noon_offers, noon_listing_status, noon_daily_sales).
-- =====================================================================

create or replace function public.product_summary(p_sku text)
returns jsonb language sql stable security definer set search_path = public, app_private as $$
  with p as (select * from public.products where upper(sku) = upper(btrim(p_sku)) and (select app_private.is_active_member())),
  last as (select coalesce(max(day), current_date) d from public.noon_daily_sales),
  pp as (select x.* from public.product_prices x join p on x.product_id = p.id),
  o as (select o.* from public.noon_offers o join p on upper(o.sku) = upper(p.sku) limit 1),
  ls as (select l.* from public.noon_listing_status l join p on upper(l.sku) = upper(p.sku) order by l.checked_at desc nulls last limit 1),
  s as (select d.day, d.shipped_units, d.buy_box_pct from public.noon_daily_sales d join p on upper(d.sku) = upper(p.sku)
         where d.day > (select d from last) - 60),
  series as (select g::date as day, coalesce(sum(s.shipped_units), 0)::int as u
               from generate_series((select d from last) - 29, (select d from last), '1 day') g left join s on s.day = g::date group by 1)
  select case when not exists (select 1 from p) then null else jsonb_build_object(
    'final_price', (select noon_price from p),
    'price_basis', (select noon_price_basis from p),
    'price_checked_at', (select noon_price_checked_at from p),
    'own_price', (select price from o),
    'sale_end', (select sale_end from o),
    'discount_pct', (select case when o.price > 0 and p.noon_price < o.price - 0.01 then round(100 * (1 - p.noon_price / o.price), 1) end from o, p),
    'cost', (select final_cost from p), 'unit_price', (select unit_price from p), 'quantity', (select quantity from p),
    'gross_cost', (select gross_cost from p), 'discount_value', (select discount_value from p), 'discount_type', (select discount_type from p),
    'profit', (select round(profit_now, 2) from pp), 'margin', (select round(margin_now * 100, 1) from pp),
    'target_price', (select base_price from pp), 'target_pct', (select target_pct from public.pricing_settings where id = 1),
    'units_30', (select coalesce(sum(shipped_units), 0) from s where day > (select d from last) - 30),
    'units_prev_30', (select coalesce(sum(shipped_units), 0) from s where day <= (select d from last) - 30),
    'buy_box_pct', (select round(avg(buy_box_pct), 0) from s where day > (select d from last) - 30 and buy_box_pct is not null),
    'daily', (select jsonb_agg(u order by day) from series),
    'sales_to', (select d from last),
    'live', (select live from ls), 'noon_stock', (select net_stock from ls), 'listing_checked_at', (select checked_at from ls)
  ) end
$$;
revoke all on function public.product_summary(text) from public, anon;
grant execute on function public.product_summary(text) to authenticated;
