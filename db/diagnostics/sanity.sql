-- counts only: odd things in the live data (2026-12-29)
select 'barcode looks wrong (not digits)' k, count(*)::text v from public.products where barcode is not null and barcode !~ '^[0-9]{6,14}$'
union all select 'barcode shared by >1 product', count(*)::text from (select barcode from public.products where barcode is not null group by 1 having count(*) > 1) x
union all select 'quantity <= 0 or null', count(*)::text from public.products where coalesce(quantity, 0) <= 0
union all select 'quantity > 100', count(*)::text from public.products where quantity > 100
union all select 'final_cost <= 0 with cost status', count(*)::text from public.products where match_status in ('matched','matched_outside_team','manual_cost') and coalesce(final_cost, 0) <= 0
union all select 'unit cost > noon price', count(*)::text from public.products where final_cost > 0 and noon_price > 0 and final_cost > noon_price
union all select 'margin < -50%', count(*)::text from public.product_prices where margin_now < -0.5
union all select 'margin > 80%', count(*)::text from public.product_prices where margin_now > 0.8
union all select 'no price row', count(*)::text from public.products p where not exists (select 1 from public.product_prices pp where pp.product_id = p.id)
union all select 'price computed > 2 days ago', count(*)::text from public.product_prices where computed_at < now() - interval '2 days'
union all select 'no category on price', count(*)::text from public.product_prices where category_code is null
union all select 'cost from avg (matched, reason avg)', count(*)::text from public.products where match_status = 'matched' and review_reason like 'متوسط%'
union all select 'matched with no reason (old rule)', count(*)::text from public.products where match_status = 'matched' and review_reason is null
union all select 'noon runs failed 3d', count(*)::text from public.noon_sync_runs where status = 'failed' and started_at > now() - interval '3 days'
union all select 'noon runs running', count(*)::text from public.noon_sync_runs where status = 'running'
union all select 'cost runs failed 3d', count(*)::text from public.cost_runs where status = 'failed' and started_at > now() - interval '3 days'
union all select 'last cost run', max(started_at)::text from public.cost_runs
union all select 'storeco products', (select count(*) from acct_storeco.products)::text
union all select 'storeco no barcode', (select count(*) from acct_storeco.products where barcode is null)::text
union all select 'storeco runs running', (select count(*) from acct_storeco.noon_sync_runs where status = 'running')::text
union all select 'mega products', (select count(*) from acct_mega.products)::text
union all select 'mega runs running', (select count(*) from acct_mega.noon_sync_runs where status = 'running')::text
union all select 'notifications open', count(*)::text from public.notifications where resolved_at is null
union all select 'notifications open >30d', count(*)::text from public.notifications where resolved_at is null and created_at < now() - interval '30 days'
union all select 'users active / with no account', (select count(*) from public.profiles where active)::text || ' / ' || (select count(*) from public.profiles p where p.active and p.role <> 'admin' and not exists (select 1 from public.account_access x where x.profile_id = p.id))::text
union all select 'page cache oldest', min(at)::text from app_private.page_cache
union all select 'db size', pg_size_pretty(pg_database_size(current_database()));
