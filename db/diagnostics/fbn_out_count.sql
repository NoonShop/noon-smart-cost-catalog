-- counts only: why «مخزون FBN خلص» shows 0 (2026-12-29)
select 'products' k, count(*)::text v from public.products
union all select 'with noon stats', count(*)::text from public.products p join public.v_noon_product_stats n on n.k = upper(p.sku)
union all select 'listed true', count(*)::text from public.v_noon_product_stats where listed
union all select 'listed null', count(*)::text from public.v_noon_product_stats where listed is null
union all select 'stock_qty null', count(*)::text from public.v_noon_product_stats where stock_qty is null
union all select 'stock_qty 0', count(*)::text from public.v_noon_product_stats where stock_qty = 0
union all select 'listed and stock 0/null', count(*)::text from public.v_noon_product_stats where listed and coalesce(stock_qty, 0) = 0
union all select 'latest stock day', max(day)::text from public.noon_daily_stock
union all select 'rows on latest stock day', count(*)::text from public.noon_daily_stock where day = (select max(day) from public.noon_daily_stock)
union all select 'rows qty 0 on latest day', count(*)::text from public.noon_daily_stock where day = (select max(day) from public.noon_daily_stock) and qty = 0;
