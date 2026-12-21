-- =====================================================================
-- Tests for 0050: work items by section — send, rules, work, nightly check, review, settings, reports.
-- Users: admin a1 (manager), editors e1 / e2 (send + work), viewer f1 (follows).
-- =====================================================================
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
insert into public.products (sku, product_name, partner_sku) values
  ('WS1', 'Work one', 'P-WS1'), ('WS2', 'Work two', 'P-WS2'), ('WS3', 'Work three', 'P-WS3'), ('WS4', 'Work four', 'P-WS4'),
  ('WS5', 'Work five', 'P-WS5')
  on conflict do nothing;
insert into public.product_prices (product_id, current_price, margin_now, profit_now)
select id, 50, -0.05, -2 from public.products where sku in ('WS1', 'WS2', 'WS3', 'WS4', 'WS5')
on conflict (product_id) do update set current_price = 50, margin_now = -0.05, profit_now = -2;
insert into public.noon_listing_status (partner_sku, sku, live, issues, content, net_stock, checked_at)
values ('P-WS5', 'WS5', false, '[]', '{"problems": ["خانة ناقصة: brand", "صورة 1: LOW_RES"]}', 10, now() - interval '1 day')
on conflict (partner_sku) do update set live = false, content = excluded.content, checked_at = excluded.checked_at;
update public.profiles set permissions = (select array_agg(distinct x) from unnest(permissions || array['team_send', 'team_work']) x)
 where id in ('00000000-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000000e2');

select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;

do $$
declare j jsonb; v_price bigint; v_content bigint; v_ads bigint; r jsonb;
        e1 uuid := '00000000-0000-0000-0000-0000000000e1'; e2 uuid := '00000000-0000-0000-0000-0000000000e2';
begin
  j := public.team_sections_info();
  assert jsonb_array_length(j->'sections') = 12, '12 sections (stagnant added in 0097)';
  assert (j->'me'->>'manager')::boolean, 'admin manages';
  assert (j->'opts'->>'grace_days')::int = 2, 'grace 2 days';
  select (x->>'id')::bigint into v_price from jsonb_array_elements(j->'sections') x where x->>'code' = 'price';
  select (x->>'id')::bigint into v_content from jsonb_array_elements(j->'sections') x where x->>'code' = 'content';
  select (x->>'id')::bigint into v_ads from jsonb_array_elements(j->'sections') x where x->>'code' = 'ads';
  perform set_config('test.price', v_price::text, false);
  perform set_config('test.content', v_content::text, false);
  perform set_config('test.ads', v_ads::text, false);
  assert (select cardinality(steps) > 0 and cardinality(reasons) > 0 from public.team_sections where id = v_price), 'steps + reasons seeded';

  -- a rule: price items → under 3 to e1, 3 or more split e1 / e2
  perform public.team_rule_save(jsonb_build_object('name', 'تقسيم السعر', 'section_id', v_price, 'mode', 'threshold',
           'targets', jsonb_build_array(jsonb_build_object('user', e1)), 'threshold', 3,
           'over_targets', jsonb_build_array(jsonb_build_object('user', e1), jsonb_build_object('user', e2))));
  perform test.expect_error($q$ select public.team_rule_save('{"name":"xx","targets":[]}') $q$, 'مين ياخد');

  -- send 4 products to the price queue (one unknown SKU): the rule splits them 2 / 2
  r := public.team_items_send(v_price, '[{"sku":"ws1","reason":"بيخسر","target":{"price":"60"}},{"sku":"P-WS2"},{"sku":"WS3"},{"sku":"WS4"},{"sku":"NOPE"}]',
                              null, false, null, 'دفعة', 'test');
  assert (r->>'created')::int = 4 and (r->>'by_rules')::int = 4, 'created + assigned by the rule: ' || r::text;
  assert r->'missing' = '["NOPE"]', 'unknown SKU reported';
  assert (select count(*) from public.team_work_items where section_id = v_price and assignee = e1) = 2, 'e1 got 2';
  assert (select count(*) from public.team_work_items where section_id = v_price and assignee = e2) = 2, 'e2 got 2';
  assert (select (before->>'price')::numeric from public.team_work_items where sku = 'WS1' and section_id = v_price) = 50, 'before kept';
  -- same product again → skipped with who has it
  r := public.team_items_send(v_price, '[{"sku":"WS1"}]');
  assert (r->>'created')::int = 0 and jsonb_array_length(r->'skipped') = 1 and r->'skipped'->0->>'who' is not null, 'duplicate skipped';

  -- content item straight to the queue (no rule), ads item to e1
  perform public.team_items_send(v_content, '[{"sku":"WS5","reason":"خانة ناقصة"}]');
  perform public.team_items_send(v_ads, '[{"sku":"WS1"}]', e1);
  assert (select status from public.team_work_items where section_id = v_content and sku = 'WS5') = 'queue', 'queued';

  -- dry run changes nothing
  assert jsonb_typeof(public.team_rules_dry_run()) = 'array', 'dry run';
end $$;

-- the viewer reads, can't send / act
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  assert jsonb_array_length(public.team_items_list()) >= 6, 'viewer sees all';
  perform test.expect_error(format($q$ select public.team_items_send(%s, '[{"sku":"WS1"}]') $q$, current_setting('test.price')), 'صلاحية');
  perform test.expect_error($q$ select public.team_rules_run() $q$, 'صلاحية');
end $$;

-- e2 works: take from the queue, start, hold, resume, submit with steps
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e2', false);
do $$
declare v_mine bigint[]; v_q bigint;
begin
  select id into v_q from public.team_work_items where section_id = current_setting('test.content')::bigint and sku = 'WS5';
  assert exists (select 1 from jsonb_array_elements(public.team_items_list()) x where (x->>'id')::bigint = v_q), 'queue visible to workers';
  assert public.team_item_action(array[v_q], 'take') = 1, 'took it';
  v_mine := array(select id from public.team_work_items where assignee = '00000000-0000-0000-0000-0000000000e2'
                    and section_id = current_setting('test.price')::bigint order by id);
  perform test.expect_error(format($q$ select public.team_item_action(array[%s]::bigint[], 'approve') $q$, v_mine[1]), 'مش متاح');
  perform test.expect_error(format($q$ select public.team_item_action(array[%s]::bigint[], 'hold') $q$, v_mine[1]), 'السبب');
  perform public.team_item_action(v_mine, 'start');
  perform public.team_item_action(array[v_mine[1]], 'hold', 'مستني المورد');
  perform public.team_item_action(array[v_mine[1]], 'resume');
  assert (select status from public.team_work_items where id = v_mine[1]) = 'doing', 'back to doing';
  assert public.team_item_action(v_mine || v_q, 'submit', 'غيّرت السعر', null, '{"steps":[0,1]}') = 3, 'submitted 3';
  assert (select count(*) from public.team_work_items where id = any (v_mine) and status = 'checking') = 2, 'checking';
  assert (select data ? 'steps' from public.team_work_events where item_id = v_mine[1] and kind = 'submit'), 'steps logged';
  perform set_config('test.e2items', array_to_string(v_mine, ','), false);
  perform set_config('test.q', v_q::text, false);
end $$;

-- e1 submits the ads item → human review
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e1', false);
do $$
declare v bigint;
begin
  select id into v from public.team_work_items where section_id = current_setting('test.ads')::bigint;
  perform public.team_item_action(array[v], 'submit', 'الحملة شغالة');
  assert (select status from public.team_work_items where id = v) = 'review', 'ads → review';
  perform test.expect_error(format($q$ select public.team_item_action(array[%s]::bigint[], 'approve', '5') $q$, v), 'مش متاح');
  perform set_config('test.adsitem', v::text, false);
end $$;

-- nightly check
reset role;
do $$
declare a bigint[] := string_to_array(current_setting('test.e2items'), ',')::bigint[]; j jsonb;
begin
  -- no fresh Noon sync yet → nothing happens
  j := app_private.team_work_check();
  assert (j->>'confirmed')::int = 0 and (j->>'returned')::int = 0, 'waits for fresh data: ' || j::text;
  insert into public.noon_sync_runs (status, finished_at) values ('completed', now() + interval '1 minute');
  -- first price item fixed (price changed, margin fine)
  update public.product_prices set current_price = 61, margin_now = 0.2 where product_id = (select product_id from public.team_work_items where id = a[1]);
  j := app_private.team_work_check();
  assert (select status from public.team_work_items where id = a[1]) = 'confirmed', 'fixed → confirmed';
  assert (select status from public.team_work_items where id = a[2]) = 'checking', 'not fixed yet, inside the grace period';
  -- after 2 days still not fixed → back to the employee with the reason
  update public.team_work_items set submitted_at = now() - interval '3 days' where id = a[2];
  perform app_private.team_work_check();
  assert (select status = 'todo' and returned and attempt = 2 and returns = 1 and result like 'السعر على نون ماتغيرش%'
            from public.team_work_items where id = a[2]), 'returned with the reason';
  -- returned twice already → the third failure goes to the supervisor
  update public.team_work_items set status = 'checking', returns = 2, submitted_at = now() - interval '3 days' where id = a[2];
  perform app_private.team_work_check();
  assert (select status = 'review' and escalated from public.team_work_items where id = a[2]), 'escalated';
  -- content fixed, image problem still there → confirmed + a new item in images
  update public.noon_listing_status set content = '{"problems": ["صورة 1: LOW_RES"]}', checked_at = now() + interval '1 minute' where partner_sku = 'P-WS5';
  perform app_private.team_work_check();
  assert (select status from public.team_work_items where id = current_setting('test.q')::bigint) = 'confirmed', 'content confirmed';
  assert exists (select 1 from public.team_work_items i join public.team_sections s on s.id = i.section_id
                  where s.code = 'images' and i.sku = 'WS5' and i.status = 'todo'
                    and i.assignee = '00000000-0000-0000-0000-0000000000e2'), 'images item spawned, straight to the product''s owner (0097)';
  assert app_private.work_ms('2026-12-05 08:00+02', '2026-12-05 10:00+02') = 3600000, 'work hours from 9 (Saturday)';
  assert app_private.work_ms('2026-12-04 08:00+02', '2026-12-04 18:00+02') = 0, 'Friday off';
end $$;

-- the manager reviews: approve ads with a rating, decide the escalated one
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare a bigint[] := string_to_array(current_setting('test.e2items'), ',')::bigint[]; j jsonb;
begin
  perform test.expect_error(format($q$ select public.team_item_action(array[%s]::bigint[], 'approve', '9') $q$, current_setting('test.adsitem')), 'من 1 لـ 5');
  perform public.team_item_action(array[current_setting('test.adsitem')::bigint], 'approve', '4');
  assert (select status = 'confirmed' and quality = 4 from public.team_work_items where id = current_setting('test.adsitem')::bigint), 'approved + rated';
  perform public.team_item_action(array[a[2]], 'return', 'السعر أقل من سعر التعادل', '00000000-0000-0000-0000-0000000000e1');
  assert (select status = 'todo' and assignee = '00000000-0000-0000-0000-0000000000e1' and not escalated
            from public.team_work_items where id = a[2]), 'handed to someone else';
  j := public.team_item_detail(a[2]);
  assert jsonb_array_length(j->'events') >= 5 and j->'now' is not null, 'history + now';
  assert jsonb_array_length(public.team_items_for_sku('ws1')) = 2, 'product page sees both items';

  -- settings: members, supervisor, away, options
  perform public.team_section_member(current_setting('test.price')::bigint, '00000000-0000-0000-0000-0000000000e2', 'supervisor');
  perform public.team_section_member(current_setting('test.price')::bigint, '00000000-0000-0000-0000-0000000000e1', 'employee');
  perform public.team_section_save(current_setting('test.price')::bigint, 'تعديل السعر', 8, true, true, array['خطوة'], null);
  assert (select auto_create and steps = array['خطوة'] from public.team_sections where id = current_setting('test.price')::bigint), 'section saved';
  perform public.team_settings_save('{"grace_days": 3}');
  assert (public.team_sections_info()->'opts'->>'grace_days')::int = 3, 'grace saved';
  perform test.expect_error($q$ select public.team_settings_save('{"grace_days": 40}') $q$, 'من 1 لـ 14');
  assert public.team_set_away('00000000-0000-0000-0000-0000000000e1', true, true) >= 1, 'away releases open items';
  perform public.team_set_away('00000000-0000-0000-0000-0000000000e1', false);

  -- reports
  j := public.team_items_report(now() - interval '7 days', now() + interval '1 day');
  assert jsonb_array_length(j->'sections') = 12 and jsonb_array_length(j->'people') >= 2, 'report: ' || left(j::text, 200);
  assert (select (x->>'confirmed')::int from jsonb_array_elements(j->'sections') x where x->>'code' is null and (x->>'id')::bigint = current_setting('test.price')::bigint) >= 0, 'section row';
end $$;

-- e2 now supervises price: can approve there; reports show only themselves? (supervisor sees all)
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e2', false);
do $$ begin
  assert (public.team_sections_info()->'me'->'supervises') @> to_jsonb(current_setting('test.price')::bigint), 'supervisor of price';
  perform test.expect_error($q$ select public.team_section_save(null, 'قسم', 8, true, false) $q$, 'صلاحية');
end $$;

-- daily: auto-create for price (margin < 0 products listed on Noon) runs once a day
reset role;
insert into public.noon_offers (sku, listed, is_active) values ('WS3', true, true), ('WS4', true, true) on conflict (sku) do update set listed = true;
insert into public.product_prices (product_id, current_price, margin_now, profit_now)
select id, 50, -0.05, -2 from public.products where sku in ('WS3', 'WS4')
on conflict (product_id) do update set current_price = 50, margin_now = -0.05, profit_now = -2;
do $$
declare j jsonb;
begin
  update public.team_work_items set status = 'closed' where sku in ('WS3', 'WS4') and section_id = current_setting('test.price')::bigint;
  j := app_private.team_daily(true);
  assert (j->>'created')::int >= 2, 'auto-created price items: ' || j::text;
  assert app_private.team_daily() is null, 'only once a day';
end $$;
select set_config('request.jwt.claim.role', '', false);
\echo 'team sections tests passed'
