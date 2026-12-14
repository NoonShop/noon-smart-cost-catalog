-- Offer API "live" share by the day each product was last checked (counts only): did Noon take products down today?
select (checked_at at time zone 'Africa/Cairo')::date as checked_day, count(*) as checked,
       count(*) filter (where live) as live, round(100.0 * count(*) filter (where live) / count(*), 1) as live_pct,
       count(*) filter (where coalesce(net_stock, 0) > 0) as with_stock,
       count(*) filter (where live and coalesce(net_stock, 0) > 0) as live_with_stock
  from public.noon_listing_status group by 1 order by 1 desc limit 6;
select (select count(*) from public.noon_daily_sales where day = (select max(day) from public.noon_daily_sales) and shipped_units > 0) as skus_sold_last_day,
       (select max(day) from public.noon_daily_sales) as last_day;
