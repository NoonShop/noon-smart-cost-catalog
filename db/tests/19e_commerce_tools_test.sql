-- =====================================================================
-- Tests for 0047: campaign check, liquidation, new products, profit, returns, cost alerts, expiry.
-- =====================================================================
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
select set_config('request.jwt.claim.role', '', false);

insert into public.products (sku, product_name, barcode, quantity, final_cost, noon_price) values
  ('CT1', 'Commerce one', '6229000000001', 1, 20, 60),    -- healthy margin, stagnant
  ('CT2', 'Commerce two', '6229000000002', 1, 50, 40),    -- sells below cost
  ('CT3', 'Commerce three', '6229000000003', 1, 10, 30);  -- new on Noon, never sold
insert into public.product_movement (product_id, stag_status, stock_qty, units_30, days_no_sale, days_since_in)
select id, case sku when 'CT3' then 'recent' else 'high' end, case sku when 'CT1' then 40 when 'CT2' then 10 else 5 end, 0, 80, 120
  from public.products where sku in ('CT1', 'CT2', 'CT3');
insert into public.odoo_noon_transfers (move_id, direction, done_at, barcode, qty) values (990001, 'in', now() - interval '30 days', '6229000000003', 5);
-- (relative to the newest day other tests already put in the report)
insert into public.noon_daily_sales (sku, day, shipped_units, cancelled_units, revenue_shipped, gross_units)
select v.sku, d.last - v.back, v.su, v.cu, v.rev, v.gu
  from (select coalesce(max(day), current_date) as last from public.noon_daily_sales) d,
       (values ('CT1', 1, 4, 1, 240, 5), ('CT1', 0, 2, 0, 120, 2), ('CT2', 0, 3, 0, 120, 3)) v(sku, back, su, cu, rev, gu);
insert into public.noon_orders (item_nr, order_nr, sku, item_status, order_placed_at)
select 'ct-' || g, 'o' || g, 'CT1', case when g <= 6 then 'undeliverable' else 'delivered' end, now() - interval '5 days'
  from generate_series(1, 20) g;
insert into public.cost_history (product_id, sku, change_type, previous_final_cost, new_final_cost, quantity)
select id, sku, 'odoo_refresh', 35, 50, 1 from public.products where sku = 'CT2';

select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);  -- a viewer reads all of it
set role authenticated;
do $$
declare r record; n int;
begin
  -- campaign check: verdicts and the break-even price
  for r in select * from public.campaign_check('[{"sku":"ct1","price":"60"},{"sku":"CT1","price":"21"},{"sku":"CT1","price":"30.50 SAR"},{"sku":"NOPE","price":"9"},{"sku":"CT1","price":"abc"}]') loop
    case r.line
      when 1 then assert r.verdict = 'ok' and r.profit > 0 and r.breakeven < 60 and r.floor_price <= 60 and r.rule_min_margin = 1, 'ok at 60: ' || r::text;
      when 2 then assert r.verdict = 'loss' and r.profit < 0, 'loss at 21';
      when 3 then assert r.campaign_price = 30.50 and r.verdict in ('below_rule', 'ok', 'loss'), 'price parsed from text';
      when 4 then assert r.verdict = 'no_product', 'unknown SKU';
      when 5 then assert r.verdict = 'bad_price', 'not a number';
    end case;
  end loop;
  -- 0091: the rule — a 1 % floor by default; a stricter one for this check; a most-discount rule
  assert (select breakeven from public.campaign_check('[{"sku":"CT1","price":"60"}]')) <=
         (select floor_price from public.campaign_check('[{"sku":"CT1","price":"60"}]')), 'the 1 % floor is above break-even';
  select * into r from public.campaign_check('[{"sku":"CT1","price":"60"}]', 50, null);
  assert r.verdict = 'below_rule' and r.floor_price > 60 and r.note like '%أقل من القاعدة%', 'a 50 % floor: ' || r::text;
  select * into r from public.campaign_check('[{"sku":"CT1","price":"60"}]', 1, 0.5);
  assert (r.discount is null or r.discount <= 0.5) = (r.verdict = 'ok'), 'most discount 0.5 %: ' || r::text;
  assert (public.campaign_rule()->>'min_margin')::numeric = 1, 'default rule';
  perform test.expect_error($q$ select public.set_campaign_rule(5, null) $q$, 'صلاحية');
  perform test.expect_error($q$ select * from public.campaign_check('{}') $q$, 'فاضية');

  -- liquidation: by locked value, actions
  select count(*) into n from public.liquidation_list() where sku in ('CT1', 'CT2');
  assert n = 2, 'both stagnant products listed';
  assert (select sku from public.liquidation_list() where sku in ('CT1', 'CT2') limit 1) = 'CT1', 'CT1 locks 800 SAR vs CT2 500';
  assert (select action_code from public.liquidation_list() where sku = 'CT2') = 'pull', 'selling below cost → pull';
  assert (select action_code from public.liquidation_list() where sku = 'CT1') = 'discount'
     and (select clearance_price < current_price and clearance_margin between 4 and 7 from public.liquidation_list() where sku = 'CT1'),
     'CT1 → discount to a ~5 % margin';

  -- new products: sent 30 days ago, never sold
  assert exists (select 1 from public.new_products_followup(14) where sku = 'CT3' and days_since_in >= 29 and reason_code = 'no_visits'), 'new product';
  assert not exists (select 1 from public.new_products_followup(60) where sku = 'CT3'), 'not 60 days yet';

  -- profit: 6 units of CT1 at an average 60 → positive; CT2 at 40 → loss
  assert (select units = 6 and avg_price = 60 and profit > 0 from public.product_profit(30) where sku = 'CT1'), 'CT1 profit';
  assert (select profit < 0 from public.product_profit(30) where sku = 'CT2'), 'CT2 loses';

  -- returns: 6 of 20 undeliverable = 30 %, unusual
  assert (select undeliverable = 6 and delivered = 14 and return_rate = 30 and unusual from public.returns_report(90) where sku = 'CT1'), 'returns';

  -- cost alert: CT2 cost went 35 → 50 and the price now misses the target
  assert (select increase_pct = 42.9 and not price_changed_after from public.cost_alerts(90) where sku = 'CT2'), 'cost alert';
  assert not exists (select 1 from public.cost_alerts(90) where sku = 'CT1'), 'no alert without an increase';

  -- expiry: viewers read, can't write
  perform test.expect_error($q$ select public.add_product_expiry('[{"sku":"CT1","expiry_date":"2027-01-01"}]') $q$, 'صلاحية');
end $$;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e1', false);   -- an editor records dates
do $$
declare j jsonb; v bigint;
begin
  perform test.expect_error($q$ select public.add_product_expiry('[{"sku":"CT1","expiry_date":"01/02/2027"}]') $q$, 'YYYY-MM-DD');
  j := public.add_product_expiry(format('[{"sku":"CT1","expiry_date":"%s","qty":"12","location":"noon"},{"sku":"6229000000002","expiry_date":"%s","location":"showroom"},{"sku":"GHOST","expiry_date":"2027-05-01"}]',
                                        current_date + 20, current_date + 200)::jsonb);
  assert (j->>'added')::int = 2 and j->'missing' = '["GHOST"]', 'added by SKU and barcode, unknown reported: ' || j::text;
  assert (select count(*) from public.expiry_list(60) where sku in ('CT1', 'CT2')) = 1, 'within 60 days';
  assert (select days_left = 20 and value = 240 from public.expiry_list(60) where sku = 'CT1'), 'days left + value';
  select id into v from public.expiry_list() where sku = 'CT2';
  perform public.delete_product_expiry(v);
  assert not exists (select 1 from public.expiry_list() where sku = 'CT2'), 'deleted';
end $$;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);   -- inactive: nothing
do $$ begin
  perform test.expect_error($q$ select * from public.liquidation_list() $q$, 'غير مصرح');
  perform test.expect_error($q$ select * from public.campaign_check('[]') $q$, 'غير مصرح');
end $$;
reset role;
select set_config('request.jwt.claim.role', '', false);
\echo 'commerce tools tests passed'

-- =====================================================================
-- 0048: manager overview
-- =====================================================================
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
set role authenticated;
do $$
declare j jsonb;
begin
  j := public.manager_overview();
  assert j ? 'sales' and j ? 'stock' and j ? 'restock' and j ? 'issues' and j ? 'movers', 'all parts: ' || j::text;
  assert (j->'issues'->>'stagnant')::int >= 2 and (j->'issues'->>'stagnant_value')::numeric >= 1300, 'CT1 + CT2 stagnant (800 + 500)';
  assert (j->'issues'->>'losing')::int >= 1, 'CT2 loses';
  assert (j->'issues'->>'expiring_30')::int >= 1, 'CT1 expiry in 20 days';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ begin perform test.expect_error($q$ select public.manager_overview() $q$, 'غير مصرح'); end $$;
reset role;
select set_config('request.jwt.claim.role', '', false);
\echo 'manager overview tests passed'

-- 0049: the overview keeps the restock counts until the data changes
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
set role authenticated;
select public.manager_overview() is not null;
reset role;
do $$ begin
  assert (select count(*) from app_private.overview_cache where k = 'restock') = 1, 'restock counts kept';
  update app_private.overview_cache set v = '{"out": 999, "soon": 0, "value": 0}' where k = 'restock';
end $$;
set role authenticated;
do $$ begin
  assert (public.manager_overview()->'restock'->>'out')::int = 999, 'second call reads the kept counts';
end $$;
reset role;
update public.product_movement set computed_at = now() where product_id = (select id from public.products where sku = 'CT1');
set role authenticated;
do $$ begin
  assert (public.manager_overview()->'restock'->>'out')::int = 999, 'the page never recomputes (too slow): kept counts';
  assert (public.manager_overview()->'restock'->>'stale')::boolean, 'marked as from before the latest refresh';
end $$;
reset role;
select app_private.overview_restock() is not null;   -- what public.refresh_overview_cache() runs for the nightly jobs
set role authenticated;
do $$ begin
  assert (public.manager_overview()->'restock'->>'out')::int <> 999, 'the nightly refresh recomputes';
  assert not (public.manager_overview()->'restock'->>'stale')::boolean, 'fresh again';
end $$;
reset role;
select set_config('request.jwt.claim.role', '', false);
\echo 'overview cache tests passed'
