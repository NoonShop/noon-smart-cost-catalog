-- =====================================================================
-- Tests for 0042: team tasks (send, work, review, hold, reassign, permissions, duplicates, product link).
-- Users from test 10: admin a1, editor e1, viewer f1; test 13 adds editor2; c1 (new here) stays inactive.
-- =====================================================================
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
insert into public.products (sku, product_name) values ('TT1', 'Team task product') on conflict do nothing;
insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000c1', 'inactive-team@test');   -- stays inactive
-- test 13 left editor2 with quantity/discount only; here editor2 is on the team
update public.profiles set permissions = permissions || array['team_send', 'team_work'] where email = 'editor2@test';

select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);  -- admin sends
set role authenticated;

do $$
declare v_id bigint; v_editor uuid := '00000000-0000-0000-0000-0000000000e1'; j jsonb;
begin
  -- the team: active users only, viewer last
  assert (select count(*) from public.team_task_members()) >= 3, 'active members listed';
  assert not exists (select 1 from public.team_task_members() where id = '00000000-0000-0000-0000-0000000000c1'), 'inactive hidden';
  assert (select is_me from public.team_task_members() where id = '00000000-0000-0000-0000-0000000000a1'), 'is_me';

  -- can't send to a viewer / inactive, needs a type and something to do
  perform test.expect_error($q$ select public.create_team_task('00000000-0000-0000-0000-0000000000f1', 'تخزين', '[{"sku":"TT1"}]') $q$, 'يستلم مهام');
  perform test.expect_error($q$ select public.create_team_task('00000000-0000-0000-0000-0000000000c1', 'تخزين', '[{"sku":"TT1"}]') $q$, 'يستلم مهام');
  perform test.expect_error($q$ select public.create_team_task('00000000-0000-0000-0000-0000000000e1', ' ', '[{"sku":"TT1"}]') $q$, 'اكتب المطلوب');
  perform test.expect_error($q$ select public.create_team_task('00000000-0000-0000-0000-0000000000e1', 'تخزين', '[]') $q$, 'منتج واحد');

  v_id := public.create_team_task(v_editor, 'تخزين', '[{"sku":"tt1","qty":"5","price":"12","reason":"وصل"},{"sku":"X-UNKNOWN"}]',
                                  'ملاحظة', true, now() + interval '1 day');
  perform set_config('test.task', v_id::text, false);
  j := (select x from jsonb_array_elements(public.team_tasks_list()) x where (x->>'id')::bigint = v_id);
  assert j->>'status' = 'new' and (j->>'urgent')::boolean, 'new urgent task';
  assert jsonb_array_length(j->'items') = 2, 'two items';
  assert j->'items'->0->>'product_name' = 'Team task product', 'SKU matched to the catalog (any case)';
  assert j->'items'->1->>'product_name' is null, 'unknown SKU kept, not matched';
  assert j->'events'->0->>'kind' = 'created', 'created event';

  -- same product, same person, same job, still open → blocked; another job is fine
  perform test.expect_error($q$ select public.create_team_task('00000000-0000-0000-0000-0000000000e1', 'تخزين', '[{"sku":"TT1"}]') $q$, 'لسه مفتوحة');
  perform public.create_team_task(v_editor, 'تحديث بيانات', '[{"sku":"TT1"}]');

  -- the product page sees both
  assert jsonb_array_length(public.team_tasks_for_sku(' tt1 ')) = 2, 'tasks for SKU';
end $$;

-- the viewer reads, changes nothing
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
do $$ begin
  assert jsonb_array_length(public.team_tasks_list()) >= 2, 'viewer reads';
  assert (select count(*) from public.team_tasks) >= 2, 'viewer reads the table (RLS)';
  perform test.expect_error(format($q$ select public.team_task_action(%s, 'comment', 'x') $q$, current_setting('test.task')), 'صلاحية');
  perform test.expect_error($q$ select public.create_team_task('00000000-0000-0000-0000-0000000000e1', 'أخرى', '[{"sku":"Z"}]') $q$, 'صلاحية');
  perform test.expect_error($q$ insert into public.team_tasks (from_user, to_user, type) values ('00000000-0000-0000-0000-0000000000f1', '00000000-0000-0000-0000-0000000000f1', 'x') $q$, 'permission denied');
end $$;

-- another editor can't work on someone else's task
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e2', false);
do $$ begin
  perform test.expect_error(format($q$ select public.team_task_action(%s, 'start') $q$, current_setting('test.task')), 'مش مهمتك');
  perform test.expect_error(format($q$ select public.team_task_action(%s, 'delete') $q$, current_setting('test.task')), 'المسح');
  perform public.team_task_action(current_setting('test.task')::bigint, 'comment', 'أنا شايفها');   -- anyone on the team comments
end $$;

-- the assignee works on it
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e1', false);
do $$
declare v bigint := current_setting('test.task')::bigint; t public.team_tasks; v_item bigint;
begin
  perform public.team_task_action(v, 'start');
  perform test.expect_error(format($q$ select public.team_task_action(%s, 'hold') $q$, v), 'سبب');
  perform public.team_task_action(v, 'hold', 'مستني المورد');
  perform test.expect_error(format($q$ select public.team_task_action(%s, 'hold', 'تاني') $q$, v), 'فعلًا');
  perform test.expect_error(format($q$ update public.team_tasks set hold_at = now() where id = %s $q$, v), 'permission denied');
end $$;

reset role;
update public.team_tasks set hold_at = now() - interval '2 hours' where id = current_setting('test.task')::bigint;
set role authenticated;

do $$
declare v bigint := current_setting('test.task')::bigint; t public.team_tasks; v_item bigint;
begin
  perform public.team_task_action(v, 'resume');
  select * into t from public.team_tasks where id = v;
  assert t.hold_at is null and t.held_ms between 7100000 and 7300000, 'held time kept (≈2h)';
  select id into v_item from public.team_task_items where task_id = v order by line_no limit 1;
  perform public.team_task_item_done(v_item, true);
  assert (select done from public.team_task_items where id = v_item), 'item ticked';
  perform public.team_task_action(v, 'submit');
  perform test.expect_error(format($q$ select public.team_task_action(%s, 'approve') $q$, v), 'المراجعة');
end $$;

-- the sender (admin) returns it, then approves
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$
declare v bigint := current_setting('test.task')::bigint; t public.team_tasks;
begin
  perform test.expect_error(format($q$ select public.team_task_action(%s, 'return') $q$, v), 'محتاج يتعدل');
  perform public.team_task_action(v, 'return', 'الكمية غلط');
  select * into t from public.team_tasks where id = v;
  assert t.status = 'doing' and t.returned_count = 1, 'returned';
end $$;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e1', false);
select public.team_task_action(current_setting('test.task')::bigint, 'submit');

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$
declare v bigint := current_setting('test.task')::bigint; t public.team_tasks; v2 bigint; ev text[];
begin
  perform public.team_task_action(v, 'approve');
  select * into t from public.team_tasks where id = v;
  assert t.status = 'done' and t.done_at is not null, 'approved → done';
  perform test.expect_error(format($q$ select public.team_task_action(%s, 'item') $q$, v), 'مش معروف');
  select array_agg(kind order by id) into ev from public.team_task_events where task_id = v;
  assert ev = array['created', 'comment', 'start', 'hold', 'resume', 'submit', 'return', 'submit', 'approve'], 'event log: ' || ev::text;
  -- done task frees the duplicate rule
  v2 := public.create_team_task('00000000-0000-0000-0000-0000000000e1', 'تخزين', '[{"sku":"TT1"}]');
  -- reassign to editor2, then the sender deletes it (admin)
  perform public.team_task_action(v2, 'reassign', null, '00000000-0000-0000-0000-0000000000e2'::uuid);
  assert (select to_user from public.team_tasks where id = v2) = '00000000-0000-0000-0000-0000000000e2'::uuid, 'reassigned';
  perform public.team_task_action(v2, 'delete');
  assert not exists (select 1 from public.team_tasks where id = v2), 'deleted';
  assert exists (select 1 from public.team_task_events where kind = 'deleted' and task_id is null), 'deletion logged';
  assert jsonb_array_length(public.team_activity()) >= 10, 'activity log';
end $$;

-- inactive user sees nothing
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000c1', false);
do $$ begin
  assert (select count(*) from public.team_tasks) = 0, 'inactive: no rows';
  perform test.expect_error($q$ select public.team_tasks_list() $q$, 'صلاحية');
end $$;

reset role;
select set_config('request.jwt.claim.role', '', false);
\echo 'team tasks tests passed'

-- =====================================================================
-- 0043: team permissions
-- =====================================================================
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare v bigint;
begin
  -- editor2: may work, may not send, may not manage
  perform public.set_user_access('00000000-0000-0000-0000-0000000000e2', 'editor', true, array['team_work']);
  -- editor e1: sends, doesn't receive
  perform public.set_user_access('00000000-0000-0000-0000-0000000000e1', 'editor', true, array['team_send']);
  assert (select can_work and not can_send and not can_manage from public.team_task_members() where id = '00000000-0000-0000-0000-0000000000e2'), 'flags e2';
  assert (select can_send and can_work and can_manage from public.team_task_members() where id = '00000000-0000-0000-0000-0000000000a1'), 'admin: all';
  assert (select not (can_send or can_work or can_manage) from public.team_task_members() where id = '00000000-0000-0000-0000-0000000000f1'), 'viewer: none';
  perform test.expect_error($q$ select public.create_team_task('00000000-0000-0000-0000-0000000000e1', 'تخزين', '[{"sku":"P1"}]') $q$, 'صلاحية يستلم');
  perform test.expect_error($q$ select public.set_user_access('00000000-0000-0000-0000-0000000000e2', 'editor', true, array['team_boss']) $q$, 'غير معروفة');
end $$;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e2', false);
do $$ begin
  perform test.expect_error($q$ select public.create_team_task('00000000-0000-0000-0000-0000000000a1', 'تخزين', '[{"sku":"P1"}]') $q$, 'يبعت مهام');
end $$;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e1', false);
do $$
declare v bigint;
begin
  v := public.create_team_task('00000000-0000-0000-0000-0000000000e2', 'تخزين', '[{"sku":"P1"}]');
  perform set_config('test.task2', v::text, false);
end $$;

-- editor2 works it and submits; a third editor with team_manage can approve, without manage they can't
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e2', false);
select public.team_task_action(current_setting('test.task2')::bigint, 'submit');
reset role;
insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000e3', 'manager-editor@test');
update public.profiles set role = 'editor', active = true, permissions = array['team_manage'] where email = 'manager-editor@test';
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e3', false);
do $$ begin
  perform public.team_task_action(current_setting('test.task2')::bigint, 'approve');
  assert (select status from public.team_tasks where id = current_setting('test.task2')::bigint) = 'done', 'team_manage approves';
end $$;
reset role;
update public.profiles set permissions = '{}' where email = 'manager-editor@test';
set role authenticated;
do $$ begin
  perform test.expect_error(format($q$ select public.team_task_action(%s, 'reopen') $q$, current_setting('test.task2')), 'لمتابع الفريق');
end $$;
reset role;
select set_config('request.jwt.claim.role', '', false);
\echo 'team permission tests passed'

-- =====================================================================
-- 0044: scheduled tasks
-- =====================================================================
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare v bigint; t public.team_tasks;
begin
  perform test.expect_error($q$ select public.create_team_task('00000000-0000-0000-0000-0000000000e2', 'أخرى', '[{"sku":"S1"}]', null, false, null, now() + interval '100 days') $q$, '90 يوم');
  perform test.expect_error($q$ select public.create_team_task('00000000-0000-0000-0000-0000000000e2', 'أخرى', '[{"sku":"S1"}]', null, false, now() + interval '1 day', now() + interval '2 days') $q$, 'بعد ميعاد الإرسال');
  v := public.create_team_task('00000000-0000-0000-0000-0000000000e2', 'أخرى', '[{"sku":"S1"}]', null, false, null, now() + interval '1 day');
  perform set_config('test.task3', v::text, false);
  select * into t from public.team_tasks where id = v;
  assert t.send_at > now(), 'scheduled';
  assert (select body from public.team_task_events where task_id = v and kind = 'created') is not null, 'created event carries the time';
  -- a past time just sends it
  v := public.create_team_task('00000000-0000-0000-0000-0000000000e2', 'أخرى', '[{"sku":"S2"}]', null, false, null, now() - interval '1 hour');
  assert (select send_at from public.team_tasks where id = v) is null, 'past time = send now';
  perform test.expect_error(format($q$ select public.team_task_action(%s, 'send_now') $q$, v), 'اتبعتت فعلًا');
end $$;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e2', false);
do $$ begin
  perform test.expect_error(format($q$ select public.team_task_action(%s, 'start') $q$, current_setting('test.task3')), 'لسه مجدولة');
  perform test.expect_error(format($q$ select public.team_task_action(%s, 'send_now') $q$, current_setting('test.task3')), 'لسه مجدولة');
  perform public.team_task_action(current_setting('test.task3')::bigint, 'comment', 'تمام');   -- comments are fine
end $$;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$
declare v bigint := current_setting('test.task3')::bigint;
begin
  perform public.team_task_action(v, 'send_now');
  assert (select send_at is null and created_at > now() - interval '1 minute' from public.team_tasks where id = v), 'sent now: clock starts now';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e2', false);
select public.team_task_action(current_setting('test.task3')::bigint, 'start');
reset role;
select set_config('request.jwt.claim.role', '', false);
\echo 'team schedule tests passed'

-- =====================================================================
-- 0045: reports, archive, log by date, capacity
-- =====================================================================
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$ begin
  assert (select capacity from public.team_task_members() where id = '00000000-0000-0000-0000-0000000000e2') = 8, 'default capacity';
  perform public.set_team_capacity('00000000-0000-0000-0000-0000000000e2', 12);
  assert (select capacity from public.team_task_members() where id = '00000000-0000-0000-0000-0000000000e2') = 12, 'capacity set';
  perform test.expect_error($q$ select public.set_team_capacity('00000000-0000-0000-0000-0000000000e2', 0) $q$, 'من 1');
  assert jsonb_array_length(public.team_tasks_between(now() - interval '1 day', now())) >= 3, 'tasks in period';
  assert jsonb_array_length(public.team_tasks_between(now() - interval '300 days', now() - interval '200 days')) = 0, 'empty period';
  perform test.expect_error($q$ select public.team_tasks_between(now() - interval '500 days', now()) $q$, '400 يوم');
  assert jsonb_array_length(public.team_activity_range(now() - interval '1 day', now())) >= 10, 'log by date';
  assert (public.team_activity_range(now() - interval '1 day', now()) -> 0) ? 'task_to', 'log rows carry the task people';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e2', false);
do $$ begin
  perform test.expect_error($q$ select public.set_team_capacity('00000000-0000-0000-0000-0000000000e2', 20) $q$, 'صلاحية');
end $$;
reset role;
select set_config('request.jwt.claim.role', '', false);
\echo 'team report tests passed'

-- =====================================================================
-- 0046: quality rating, restock tasks that close themselves
-- =====================================================================
reset role;
insert into public.products (sku, product_name, barcode, quantity) values ('TRS1', 'Restock one', '6221000000011', 2), ('TRS2', 'Restock two', '6221000000012', 1)
  on conflict do nothing;
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$
declare v bigint;
begin
  v := public.create_team_task('00000000-0000-0000-0000-0000000000e2', 'تحديث بيانات', '[{"sku":"Q1"}]');
  perform set_config('test.q', v::text, false);
  v := public.create_team_task('00000000-0000-0000-0000-0000000000e2', 'توريد لنون', '[{"sku":"TRS1","qty":"3"},{"sku":"TRS2","qty":"5"}]');
  perform set_config('test.rs', v::text, false);
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e2', false);
select public.team_task_action(current_setting('test.q')::bigint, 'submit');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$
declare v bigint := current_setting('test.q')::bigint;
begin
  perform test.expect_error(format($q$ select public.team_task_action(%s, 'approve', '7') $q$, v), 'من 1 لـ 5');
  perform public.team_task_action(v, 'approve', '4');
  assert (select quality from public.team_tasks where id = v) = 4, 'rated on approve';
  perform public.team_task_action(v, 'rate', '5');
  assert (select quality from public.team_tasks where id = v) = 5, 're-rated';
  perform test.expect_error(format($q$ select public.team_task_action(%s, 'rate', '3') $q$, current_setting('test.rs')), 'بعد ما المهمة تخلص');
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e2', false);
do $$ begin
  perform test.expect_error(format($q$ select public.team_task_action(%s, 'rate', '1') $q$, current_setting('test.q')), 'المراجعة');
end $$;
reset role;
-- RS1 needs 3 packs × 2 pieces = 6; RS2 needs 5. Only RS1 arrives in full → one line ticked, task still open
insert into public.odoo_noon_transfers (move_id, direction, done_at, barcode, qty) values
  (880001, 'in', now(), '6221000000011', 4), (880002, 'in', now(), '6221000000011', 2), (880003, 'in', now(), '6221000000012', 3),
  (880004, 'in', now() - interval '2 days', '6221000000012', 50);   -- before the task: doesn't count
select app_private.team_auto_close_restock();
do $$
declare v bigint := current_setting('test.rs')::bigint;
begin
  assert (select array_agg(done order by line_no) from public.team_task_items where task_id = v) = array[true, false],
    'RS1 ticked only: ' || (select string_agg(format('%s qty=%s done=%s bc=%s q=%s', i.sku, i.qty, i.done, p.barcode, p.quantity), '; ')
                              from public.team_task_items i left join public.products p on upper(p.sku) = upper(i.sku) where i.task_id = v);
  assert (select status from public.team_tasks where id = v) = 'new', 'still open';
end $$;
insert into public.odoo_noon_transfers (move_id, direction, done_at, barcode, qty) values (880005, 'in', now(), '6221000000012', 2);
do $$
declare v bigint := current_setting('test.rs')::bigint;
begin
  assert app_private.team_auto_close_restock() = 1, 'one task closed';
  assert (select status = 'done' and status_by is null from public.team_tasks where id = v), 'closed by the system';
  assert exists (select 1 from public.team_task_events where task_id = v and kind = 'auto_done' and actor is null), 'logged';
end $$;
select set_config('request.jwt.claim.role', '', false);
\echo 'team quality/restock tests passed'
