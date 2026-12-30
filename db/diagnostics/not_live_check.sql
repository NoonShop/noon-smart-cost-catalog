-- counts only: the not-live products after 0140 (the one product asked about is matched by its md5, not its SKU)
select 'products' as what, count(*) as n from public.products
union all select 'on Noon, live', count(*) from public.noon_offers where listed and lower(coalesce(noon_status,'live')) = 'live'
union all select 'on Noon, not live', count(*) from public.noon_offers where listed and lower(noon_status) = 'not_live'
union all select 'asked-about product in products', count(*) from public.products where md5(upper(sku)) = '69d70bc4357125511eafff2f5f62cf90'
union all select 'asked-about product not live on Noon', count(*) from public.noon_offers where md5(upper(sku)) = '69d70bc4357125511eafff2f5f62cf90' and listed and lower(noon_status) = 'not_live';
