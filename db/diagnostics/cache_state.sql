-- Kept page copies vs what changed since (times only)
select k, at from app_private.page_cache order by k;
select (select at from app_private.cache_stamp) stamp, (select max(updated_at) from public.products) products,
       (select max(updated_at) from public.app_settings) settings,
       (select (to_jsonb(ps)->>'updated_at')::timestamptz from public.pricing_settings ps where id = 1) pricing, now();
select count(*) filter (where updated_at > now() - interval '30 minutes') products_changed_30min from public.products;
