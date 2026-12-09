-- Read-only: what the last Noon syncs got from the sales report (counts and dates only)
\pset footer off
begin read only;
select id, started_at at time zone 'Africa/Cairo' started_cairo, counts->'sales' sales, left(coalesce(counts->>'warnings', ''), 300) warnings
  from public.noon_sync_runs order by id desc limit 4;
select day, count(*) skus, sum(gross_units) units from public.noon_daily_sales where day >= date '2026-12-05' group by day order by day;
rollback;
