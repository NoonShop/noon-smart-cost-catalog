-- Read-only: the last Noon syncs and the newest days in the reports (dates and counts only)
\pset footer off
begin read only;
select id, status, started_at at time zone 'Africa/Cairo' started_cairo, finished_at at time zone 'Africa/Cairo' finished_cairo, left(coalesce(error, ''), 120) error
  from public.noon_sync_runs order by id desc limit 6;
select 'sales', max(day), count(*) filter (where day = (select max(day) from public.noon_daily_sales)) rows_last_day from public.noon_daily_sales;
select day, count(*) skus, sum(gross_units) units from public.noon_daily_sales where day >= current_date - 5 group by day order by day;
select 'stock', max(day) from public.noon_daily_stock;
rollback;
