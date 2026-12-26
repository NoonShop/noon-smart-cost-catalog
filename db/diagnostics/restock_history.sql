-- How far back the Noon stock and sales history goes (for the tiered restock rule, 2026-12-26)
select 'stock' src, min(day), max(day), count(distinct day) days from public.noon_daily_stock
union all select 'sales', min(day), max(day), count(distinct day) from public.noon_daily_sales;
select date_trunc('month', day)::date m, count(distinct day) stock_days from public.noon_daily_stock group by 1 order by 1;
select date_trunc('month', day)::date m, count(distinct day) sales_days from public.noon_daily_sales group by 1 order by 1;
select count(*) showroom_rows, (select count(*) from public.odoo_open_po_lines) po_lines from public.odoo_showroom_stock;
select quantity, count(*) from public.products group by 1 order by 2 desc limit 8;
select key, value from public.app_settings where key in ('restock_settings', 'check_rules');
