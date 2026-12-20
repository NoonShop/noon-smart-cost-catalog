-- Every page's read as a signed-in admin: times only (no values). Products: the best seller of the last 30 days.
\set ON_ERROR_STOP 0
\timing on
set statement_timeout = '60s';
select upper(sku) as sku from public.noon_daily_sales where day > current_date - 30 group by 1 order by sum(gross_units) desc limit 1 \gset
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', (select id::text from public.profiles where role = 'admin' and active limit 1), false),
       set_config('request.jwt.claims', json_build_object('role', 'authenticated',
         'sub', (select id::text from public.profiles where role = 'admin' and active limit 1))::text, false);
set role authenticated;
\o /dev/null
\echo T restock_list
select public.restock_list(false);
\echo T restock_list_all
select public.restock_list(true);
\echo T liquidation_list
select public.liquidation_list();
\echo T new_products_followup
select public.new_products_followup(14);
\echo T ad_candidates
select public.ad_candidates();
\echo T noon_shortage
select public.noon_shortage();
\echo T expiry_list
select public.expiry_list(90);
\echo T running_offers
select public.running_offers();
\echo T net_profit_30
select public.net_profit();
\echo T returns_report
select public.returns_report(30);
\echo T cost_alerts
select public.cost_alerts(90);
\echo T store_daily
select public.store_daily(90);
\echo T product_profit
select public.product_profit(30);
\echo T noon_inventory_30
select public.noon_inventory(30);
\echo T movement_summary
select public.movement_summary();
\echo T pack_qty_list
select public.pack_qty_list();
\echo T pinned_costs
select public.pinned_costs();
\echo T activity_timeline
select public.activity_timeline(72);
\echo T notify_list
select public.notify_list();
\echo T system_health
select public.system_health();
\echo T team_items_list
select public.team_items_list(30);
\echo T team_tasks_list
select public.team_tasks_list(30);
\echo T team_activity
select public.team_activity(30);
\echo T team_items_report
select public.team_items_report(current_date - 30, current_date);
\echo T team_sections_info
select public.team_sections_info();
\echo T list_users
select public.list_users();
\echo T search_noon_changes
select public.search_noon_changes('{}'::jsonb, 50, 0);
\echo T noon_product
select public.noon_product(:'sku');
\echo T product_summary
select public.product_summary(:'sku');
\echo T product_movement
select public.product_movement(:'sku');
\echo T product_pricing
select public.product_pricing(:'sku');
\echo T noon_product_sales
select public.noon_product_sales(:'sku', current_date - 90, current_date);
\echo T product_noon_problems
select public.product_noon_problems(:'sku');
\echo T search_sales_sort
select public.search_products('{}'::jsonb, 50, 0, 'units_30');
\echo T monitor_live
select public.monitor_live();
\echo T done
\echo T noon_problems
select public.noon_problems();
\echo T manager_overview
select public.manager_overview();
\echo T nav_counts
select public.nav_counts();
\echo T end
