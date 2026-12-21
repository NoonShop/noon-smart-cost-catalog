-- =====================================================================
-- Tests for 0051: notifications — instant from events, grouping, closing, deadlines, money alerts, e-mail lists, settings.
-- =====================================================================
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
delete from public.notifications;
update public.profiles set email = coalesce(email, id::text || '@test.local');
insert into public.products (sku, product_name) values ('NT1', 'Notify one'), ('NT2', 'Notify two'), ('NT3', 'Notify three') on conflict do nothing;

select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare v_sec bigint := (select id from public.team_sections where code = 'content'); r jsonb;
        e1 uuid := '00000000-0000-0000-0000-0000000000e1';
begin
  -- 2 normal items to e1 → one grouped notification «2 بند جديد»; 1 urgent → its own instant one
  perform public.team_items_send(v_sec, '[{"sku":"NT1"},{"sku":"NT2"}]', e1);
  perform public.team_items_send(v_sec, '[{"sku":"NT3","reason":"عاجل"}]', e1, true);
end $$;
reset role;
do $$
declare e1 uuid := '00000000-0000-0000-0000-0000000000e1';
begin
  assert (select count(*) from public.notifications where user_id = e1 and code = 'item_new') = 1, 'grouped';
  assert (select n = 2 and title like '2 بند جديد%' from public.notifications where user_id = e1 and code = 'item_new'), 'count 2';
  assert (select count(*) from public.notifications where user_id = e1 and code = 'item_urgent') = 1, 'urgent alone';
  -- money alert on a top seller losing money, to managers only; re-checking doesn't make it unread again
  insert into public.noon_daily_sales (sku, day, shipped_units) values ('NT1', current_date - 1, 99999) on conflict (sku, day) do update set shipped_units = 99999;
  insert into public.product_prices (product_id, current_price, margin_now, profit_now)
  select id, 30, -0.1, -3 from public.products where sku = 'NT1'
  on conflict (product_id) do update set profit_now = -3, margin_now = -0.1, current_price = 30;
  perform app_private.notify_business();
  perform set_config('test.nt1', (select id::text from public.products where sku = 'NT1'), false);
  assert (select count(*) from public.notifications where code = 'biz_losing' and data->>'product' = current_setting('test.nt1')
            and user_id = '00000000-0000-0000-0000-0000000000a1') = 1, 'manager told';
  assert not exists (select 1 from public.notifications where code = 'biz_losing' and user_id = e1), 'employee not told';
  update public.notifications set seen_at = now() where code = 'biz_losing';
  perform app_private.notify_business();
  assert (select bool_and(seen_at is not null) from public.notifications where code = 'biz_losing'), 'stays read';
  update public.product_prices set profit_now = 1, margin_now = 0.05 where product_id = current_setting('test.nt1')::bigint;
  perform app_private.notify_business();
  assert (select bool_and(resolved_at is not null) from public.notifications where code = 'biz_losing' and data->>'product' = current_setting('test.nt1')), 'closed when fixed';
  assert app_private.add_work_hours('2026-12-03 16:00+02', 2) = '2026-12-05 10:00+02', 'Thursday 16:00 + 2h = Saturday 10:00';
end $$;

-- e1 starts the urgent one → its notification closes; comments reach the other side
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e1', false);
set role authenticated;
do $$
declare v bigint := (select id from public.team_work_items where sku = 'NT3');
begin
  assert jsonb_array_length(public.notify_list()) >= 2, 'bell list';
  perform public.team_item_action(array[v], 'start');
  assert not exists (select 1 from jsonb_array_elements(public.notify_list()) x where x->>'code' = 'item_urgent' and (x->>'open')::boolean), 'closed after start';
  perform public.team_item_action(array[v], 'comment', 'محتاج صور');
  assert public.notify_seen() >= 1, 'mark seen';
  perform test.expect_error($q$ select public.notify_mute('item_urgent', true) $q$, 'مايتكتمش');
  perform public.notify_mute('item_new', true);
  assert not exists (select 1 from jsonb_array_elements(public.notify_list()) x where x->>'code' = 'item_new'), 'muted hidden';
  perform test.expect_error($q$ select public.notify_type_save('item_new', 'digest', true, true) $q$, 'صلاحية');
end $$;
reset role;
do $$ begin
  assert exists (select 1 from public.notifications where code = 'comment' and user_id = '00000000-0000-0000-0000-0000000000a1'), 'sender told of the comment';
end $$;

-- manager settings
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$ begin
  assert jsonb_array_length(public.notify_settings()->'types') = (select count(*) from public.notify_types) and (public.notify_settings()->>'manager')::boolean, 'settings';
  perform public.notify_type_save('biz_losing', 'instant', true, true, '{"top": 20}');
  perform test.expect_error($q$ select public.notify_type_save('biz_losing', 'twice', true, true) $q$, 'مش متاح');
  perform test.expect_error($q$ select public.notify_type_save('sync_failed', 'instant', true, false) $q$, 'مايتقفلش');
  perform test.expect_error($q$ select public.notify_type_save('biz_losing', null, null, null, '{"top": "x"}') $q$, 'رقم صحيح');
end $$;

-- the mailer's lists (the system, no signed-in user)
reset role;
select set_config('request.jwt.claim.role', '', false), set_config('request.jwt.claim.sub', '', false);
do $$
declare j jsonb; v_ids bigint[];
begin
  assert (select (params->>'top')::int from public.notify_types where code = 'biz_losing') = 20, 'param saved';
  j := public.notify_tick();
  assert jsonb_typeof(j) = 'array', 'tick list';
  v_ids := array(select (x #>> '{}')::bigint from jsonb_array_elements(j) e, jsonb_array_elements(e->'ids') x);
  if cardinality(v_ids) > 0 then
    assert public.notify_mark_emailed(v_ids) = cardinality(v_ids), 'marked';
    assert jsonb_array_length(public.notify_tick()) = 0 or not exists (
      select 1 from jsonb_array_elements(public.notify_tick()) e, jsonb_array_elements(e->'ids') x where (x #>> '{}')::bigint = any (v_ids)), 'not sent twice';
  end if;
  j := public.notify_digest();
  assert exists (select 1 from jsonb_array_elements(j) e where e->>'user' = '00000000-0000-0000-0000-0000000000e1'
                   and e->'sections'->0->>'title' = 'شغلك النهارده'), 'digest for e1: ' || left(j::text, 300);
  assert exists (select 1 from jsonb_array_elements(j) e, jsonb_array_elements(e->'sections') s
                  where e->>'user' = '00000000-0000-0000-0000-0000000000a1' and s->>'title' = 'المتجر'), 'manager gets the store';
  assert jsonb_typeof(public.notify_weekly()) = 'array', 'weekly';
  perform app_private.notify_check();
end $$;
select set_config('request.jwt.claim.role', '', false);
\echo 'notifications tests passed'
