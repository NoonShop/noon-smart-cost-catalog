-- Tests for 0055 + 0056: «فحص المنتجات» (sales against stock, new stock, before/after, reason, action),
-- pieces from the name (clear applied, unclear queued, pinned untouched), sales for any period.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;

-- the latest sales day = D
create temp table d as select greatest(current_date - 1, coalesce((select max(day) from public.noon_daily_sales), current_date - 1)) as d;
grant select on d to authenticated;
insert into public.products (sku, partner_sku, product_name, barcode, final_cost) values
  ('ZCHK1', 'PCHK1', 'منتج بيخسر ومش لايف', '6290000000011', 50),
  ('ZCHK2', 'PCHK2', 'Good seller', '6290000000022', 10),
  ('ZCHK3', 'PCHK3', 'Very slow', '6290000000033', 10),
  ('ZCHK4', 'PCHK4', 'New stock no sale', '6290000000044', 10),
  ('ZCHK5', 'PCHK5', 'Stopped after restock', '6290000000033', 10);
insert into public.product_prices (product_id, cost, current_price, display_price, margin_now, profit_now)
  select id, final_cost, case sku when 'ZCHK1' then 40 else 30 end, case sku when 'ZCHK1' then 80 else 20 end,
         case sku when 'ZCHK1' then -0.4 when 'ZCHK3' then 0.33 else 0.3 end, case sku when 'ZCHK1' then -16 else 6 end
    from public.products where sku like 'ZCHK%'
on conflict (product_id) do update set cost = excluded.cost, current_price = excluded.current_price, display_price = excluded.display_price,
  margin_now = excluded.margin_now, profit_now = excluded.profit_now;
insert into public.noon_listing_status (partner_sku, sku, live, issues) values
  ('PCHK1', 'ZCHK1', false, '[{"reason": "image", "description": "الصورة مرفوضة"}]'), ('PCHK2', 'ZCHK2', true, '[]'),
  ('PCHK3', 'ZCHK3', true, '[]'), ('PCHK4', 'ZCHK4', true, '[]'), ('PCHK5', 'ZCHK5', true, '[]');
-- movement: stock now and the last arrival
insert into public.product_movement (product_id, stock_qty, last_in_day)
  select p.id, case p.sku when 'ZCHK1' then 12 when 'ZCHK2' then 17 when 'ZCHK3' then 11 when 'ZCHK4' then 8 else 10 end,
         case p.sku when 'ZCHK4' then (select d from d) - 10 when 'ZCHK5' then (select d from d) - 20 end
    from public.products p where p.sku like 'ZCHK%'
on conflict (product_id) do update set stock_qty = excluded.stock_qty, last_in_day = excluded.last_in_day;
-- daily Noon stock for 60 days (ZCHK5: zero until the restock 20 days ago, but had stock 45..35 days ago)
insert into public.noon_daily_stock (sku, day, qty)
  select p.sku, g::date, case
           when p.sku = 'ZCHK2' then 17 when p.sku = 'ZCHK3' then 11 when p.sku = 'ZCHK1' then 12
           when p.sku = 'ZCHK4' then case when g::date >= (select d from d) - 10 then 8 else 0 end
           when p.sku = 'ZCHK5' then case when g::date >= (select d from d) - 20 then 10
                                          when g::date between (select d from d) - 45 and (select d from d) - 35 then 6 else 0 end end
    from public.products p, generate_series((select d from d) - 59, (select d from d), interval '1 day') g
   where p.sku like 'ZCHK%';
-- daily sales: ZCHK2 25 in 30 days, ZCHK3 1 (200 visitors), ZCHK4 4 before arriving, ZCHK5 6 before (days 45..40)
insert into public.noon_daily_sales (sku, day, gross_units, shipped_units, revenue_shipped, your_visitors)
  select 'ZCHK2', (select d from d) - g, case when g < 25 then 1 else 0 end, case when g < 25 then 1 else 0 end, 30, 20 from generate_series(0, 29) g
  union all select 'ZCHK3', (select d from d) - g, case when g = 3 then 1 else 0 end, case when g = 3 then 1 else 0 end, 30, 7 from generate_series(0, 29) g
  union all select 'ZCHK4', (select d from d) - g, 1, 1, 30, 5 from generate_series(12, 15) g
  union all select 'ZCHK5', (select d from d) - g, 1, 1, 30, 9 from generate_series(40, 45) g;

select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare j jsonb := public.products_check(array['zchk1', ' PCHK2 ', 'ZCHK3', 'ZCHK4', 'ZCHK5', 'NOPE-1', 'zchk1']);
        it jsonb := j->'items';
        one jsonb;
        has_k boolean;
begin
  assert jsonb_array_length(it) = 5, 'five products: ' || jsonb_array_length(it);
  assert j->'not_found' = '["NOPE-1"]', 'not found';
  assert (j->'rules'->>'good_days')::int = 30 and (j->'rules'->>'min_margin')::int = 10, 'default rules';

  select x into one from jsonb_array_elements(it) x where x->>'sku' = 'ZCHK1';
  assert one->>'level' = 'bad', 'bad';
  assert exists (select 1 from jsonb_array_elements(one->'checks') c where c->>'k' = 'not_live' and c->>'text' like '%الصورة مرفوضة%'), 'not live';
  assert exists (select 1 from jsonb_array_elements(one->'checks') c where c->>'k' = 'losing'), 'losing';

  select x into one from jsonb_array_elements(it) x where x->>'sku' = 'ZCHK2';
  assert one->>'level' = 'ok' and one->>'verdict' = 'good' and (one->>'cover_days')::int = 20, 'good seller: ' || one::text;
  assert one->'checks'->0->>'k' = 'ok' and exists (select 1 from jsonb_array_elements(one->'checks') c where c->>'k' = 'selling'), 'ok first, then why';

  select x into one from jsonb_array_elements(it) x where x->>'sku' = 'ZCHK3';
  assert one->>'verdict' = 'very_slow' and one->>'level' = 'bad', 'very slow: ' || one::text;
  assert one->>'reason' = 'price' and (one->>'new_margin')::numeric = 17, 'seen but not bought → half the margin: ' || one::text;
  assert exists (select 1 from jsonb_array_elements(one->'checks') c where c->>'k' = 'why' and c->>'text' like '%210 زائر واشترى 1%'), 'the reason';

  select x into one from jsonb_array_elements(it) x where x->>'sku' = 'ZCHK4';
  assert one->>'verdict' = 'new_no_sale' and one->>'level' = 'warn', 'new stock, no sale yet: ' || one::text;
  assert exists (select 1 from jsonb_array_elements(one->'checks') c where c->>'k' = 'new_no_sale' and c->>'text' like '%اتباعوا قبل ما يوصل%'), 'sold before it arrived';

  select x into one from jsonb_array_elements(it) x where x->>'sku' = 'ZCHK5';
  assert one->>'verdict' = 'no_sales', 'not selling: ' || one::text;
  assert exists (select 1 from jsonb_array_elements(one->'checks') c where c->>'k' = 'dropped' and c->>'level' = 'bad'), 'was selling before the restock';
end $$;

-- the rules can be changed (admin), with checks
do $$
declare v jsonb;
begin
  v := public.check_rules_save('{"good_days": 20, "min_margin": 12}');
  assert (v->>'good_days')::int = 20 and (v->>'slow_days')::int = 60 and (v->>'min_margin')::int = 12, 'saved';
  begin perform public.check_rules_save('{"good_days": 70}'); assert false, 'good < slow';
  exception when sqlstate '22023' then null; end;
  assert (public.check_rules()->>'good_days')::int = 20, 'read back';
  perform public.check_rules_save('{"good_days": 30, "min_margin": 10}');
end $$;

-- sales for any period
do $$
declare n bigint;
begin
  select units into n from public.products_sales_range(array['zchk2', 'ZCHK3'], (select d from d) - 10, (select d from d)) where sku = 'ZCHK2';
  assert n = 11, 'ZCHK2 last 11 days: ' || n;
end $$;
reset role;

-- pieces from the name
do $$
declare d jsonb;
begin
  d := app_private.pack_decide('Face Mask 50 Pieces Pack Of 6', 'كمامة طبية 50 قطعة');
  assert d->>'confidence' = 'clear' and (d->>'qty')::int = 6, 'masks: ' || d::text;
  d := app_private.pack_decide('Ultra Sheets 12 Pieces', 'الترا 12 قطعة');
  assert d->>'confidence' = 'contents' and (d->>'qty')::int = 1, 'the 12 is inside: ' || d::text;
  d := app_private.pack_decide('Shampoo 400ml x 2', 'شامبو 400 مل');
  assert d->>'confidence' = 'clear' and (d->>'qty')::int = 2, 'x 2: ' || d::text;
  d := app_private.pack_decide('Bandage 10 x 20 cm', 'رباط ١٠ × ٢٠');
  assert (d->>'qty')::int = 1 and d->>'confidence' in ('none', 'contents'), 'a size, not a count: ' || d::text;
  d := app_private.pack_decide('Lancets Pack Of 100', 'لانست');
  assert d->>'confidence' = 'unclear', 'big pack with nothing in Odoo → ask: ' || d::text;
  d := app_private.pack_decide('Brush 3 Pieces', 'فرشاة');
  assert d->>'confidence' = 'unclear' and (d->>'qty')::int = 3, 'few pieces → ask: ' || d::text;
  d := app_private.pack_decide('Wipes Pack Of 3', null);
  assert d->>'confidence' = 'unclear', 'no Odoo name → ask';
  d := app_private.pack_decide('Gel 2 Packs', 'جل عبوتين 2');
  assert d->>'confidence' = 'contents', 'Odoo sells the 2-pack itself';
end $$;

insert into public.products (sku, product_name, barcode, final_cost, unit_price, gross_cost, odoo_product_ref) values
  ('ZPACK1', 'Face Mask 50 Pieces Pack Of 6', '6290000001001', 10, 10, 10, 'كمامة طبية 50 قطعة'),
  ('ZPACK2', 'Brush 3 Pieces', '6290000001002', 10, 10, 10, 'فرشاة'),
  ('ZPACK3', 'Cream 100ml Pack Of 2', '6290000001003', 10, 10, 10, 'كريم 100 مل');
update public.products set quantity = 4, quantity_source = 'manual' where sku = 'ZPACK3';
do $$
declare r jsonb; q int; s text; c numeric;
begin
  r := app_private.pack_qty_scan(null);
  select quantity, quantity_source, final_cost into q, s, c from public.products where sku = 'ZPACK1';
  assert q = 6 and s = 'name' and c = 60, 'clear case applied and the cost follows: ' || q || ' ' || s || ' ' || c;
  assert exists (select 1 from public.pack_qty_reviews r join public.products p on p.id = r.product_id
                  where p.sku = 'ZPACK2' and r.status = 'pending' and r.suggested = 3), 'unclear one waits';
  assert (select quantity from public.products where sku = 'ZPACK3') = 4, 'pinned untouched';
  assert not exists (select 1 from public.pack_qty_reviews r join public.products p on p.id = r.product_id where p.sku = 'ZPACK3'), 'pinned not queued';
end $$;

select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare l jsonb; v_id bigint; r jsonb;
begin
  l := public.pack_qty_list();
  assert exists (select 1 from jsonb_array_elements(l->'pending') x where x->>'sku' = 'ZPACK2'), 'listed';
  assert exists (select 1 from jsonb_array_elements(l->'from_name') x where x->>'sku' = 'ZPACK1' and x->>'note' like '%pack of 6%'), 'from the name, with the words';
  select id into v_id from public.products where sku = 'ZPACK2';
  perform public.pack_qty_decide(array[v_id], 'apply', 2);
  assert (select quantity from public.products where id = v_id) = 2 and (select quantity_source from public.products where id = v_id) = 'manual', 'applied with the typed number, pinned';
  assert not exists (select 1 from jsonb_array_elements(public.pack_qty_list()->'pending') x where x->>'sku' = 'ZPACK2'), 'decided → gone';
  -- typing a quantity pins it; releasing hands it back to the name
  perform public.set_product_quantity('ZPACK1', 3);
  assert (select quantity_source from public.products where sku = 'ZPACK1') = 'manual', 'typed → pinned';
  r := public.product_quantity_unpin('ZPACK1');
  assert (r->>'quantity')::int = 6 and (select quantity_source from public.products where sku = 'ZPACK1') = 'name', 'released → the name again';
  -- the catalog filter
  assert (select count(*) from public.search_products('{"qty_source": "name", "q": "ZPACK"}', 50, 0, 'sku')) = 1, 'filter from the name';
  assert (select quantity_source from public.search_products('{"q": "ZPACK2"}', 50, 0, 'sku') limit 1) = 'manual', 'mark';
end $$;
select set_config('request.jwt.claim.role', '', false);
reset role;
\echo 'products check tests passed'

-- 0057: the last N days of Noon's data
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare j jsonb := public.products_sales_days(array['ZCHK2', 'zchk4'], 60);
begin
  assert (j->>'to')::date = (select d from d) and (j->>'from')::date = (select d from d) - 59, 'ends on the last sales day';
  assert (j->'rows'->'ZCHK2'->>'units')::int = 25 and (j->'rows'->'ZCHK4'->>'units')::int = 4, 'units: ' || j::text;
end $$;
select set_config('request.jwt.claim.role', '', false);
reset role;
\echo 'sales last days tests passed'
-- 0057: the check still gives the same answers; a pieces change is not a cost alert
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare j jsonb := public.products_check(array['ZCHK2', 'zchk3', '6290000000033']);
begin
  assert jsonb_array_length(j->'items') = 4, 'sku + barcode shared by 2: ' || jsonb_array_length(j->'items');
  assert (select x->>'verdict' from jsonb_array_elements(j->'items') x where x->>'sku' = 'ZCHK2' limit 1) = 'good', 'same verdict';
  assert (j->'rules'->>'low_days')::int = 10, 'low_days rule';
  assert not exists (select 1 from public.cost_alerts(90) a where a.sku = 'ZPACK1'), 'pieces change is not a cost alert';
end $$;
select set_config('request.jwt.claim.role', '', false);
reset role;
\echo 'check v3 tests passed'
-- 0058: days with no stock snapshot count as days with stock (only a known zero is left out)
insert into public.products (sku, product_name, final_cost) values ('ZCHK6', 'Sparse history', 10);
insert into public.product_movement (product_id, stock_qty) select id, 10 from public.products where sku = 'ZCHK6'
on conflict (product_id) do update set stock_qty = excluded.stock_qty;
delete from public.noon_daily_stock where day <> (select d from d);   -- only one snapshot day, like production's short history
insert into public.noon_daily_stock (sku, day, qty) values ('ZCHK6', (select d from d), 10);
insert into public.noon_daily_sales (sku, day, gross_units, shipped_units, revenue_shipped, your_visitors)
  select 'ZCHK6', (select d from d) - g, 1, 1, 30, 10 from generate_series(0, 28, 2) g;
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare j jsonb := public.products_check(array['ZCHK6']);
begin
  assert j->'items'->0->>'verdict' = 'good' and (j->'items'->0->>'cover_days')::int = 20, 'sparse history: ' || (j->'items'->0)::text;
  assert j ? 'stock_from', 'stock history start';
end $$;
select set_config('request.jwt.claim.role', '', false);
reset role;
\echo 'sparse stock tests passed'

-- 0064: sort the catalog by any column, both ways
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare a text[]; d text[]; c bigint;
begin
  select array_agg(sku order by rn) into a from (select sku, row_number() over () rn from public.search_products('{}', 1000, 0, 'final_cost:asc')) s;
  select array_agg(sku order by rn) into d from (select sku, row_number() over () rn from public.search_products('{}', 1000, 0, 'final_cost:desc')) s;
  assert (select final_cost from public.products where sku = a[1]) <= (select final_cost from public.products where sku = a[2]), 'asc';
  assert (select final_cost from public.products where sku = d[1]) = (select max(final_cost) from public.products), 'desc starts at the top';
  select count(*) into c from public.search_products('{}', 1000, 0, 'name:desc');
  assert c = (select count(*) from public.search_products('{}', 1000, 0, 'sku')), 'same rows, just reordered';
  assert (select product_name from public.search_products('{}', 1, 0, 'name:asc')) = (select min(product_name) from public.products), 'by name';
end $$;
select set_config('request.jwt.claim.role', '', false);
reset role;
\echo 'catalog column sort tests passed'
