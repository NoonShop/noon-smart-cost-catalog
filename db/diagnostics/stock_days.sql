-- Read-only: which days have a Noon stock snapshot (counts only)
\pset footer off
begin read only;
select day, count(*) skus, count(*) filter (where qty > 0) with_stock from public.noon_daily_stock where day > current_date - 100 group by day order by day;
rollback;
