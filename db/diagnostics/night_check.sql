-- Night sync check: aggregated counts only (no prices, no per-product rows)
select 'images' k, count(*) total, count(url) with_url, count(*) - count(url) no_picture, max(updated_at)::text latest from public.noon_product_images
union all
select 'content_checks', count(*), count(*) filter (where checked_at > now() - interval '24 hours'), null, max(checked_at)::text from public.noon_content_checks
union all
select 'stock_types_days', count(*), count(*) filter (where types is not null), null, max(day)::text from public.noon_daily_stock where day >= current_date - 2;
