-- =====================================================================
-- Tests for 0097: the task cycle (owner, section fill, short / long), the Noon change check, the weekly sample, KPI.
-- Users: admin a1 (manager), editors e1 / e2 (work), viewer f1.
-- =====================================================================
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
select set_config('request.jwt.claim.role', '', false);
insert into public.products (sku, product_name, partner_sku) values
  ('CK1', 'Cycle one', 'P-CK1'), ('CK2', 'Cycle two', 'P-CK2'), ('CK3', 'Cycle three', 'P-CK3'), ('CK4', 'Cycle four', 'P-CK4'),
  ('CK5', 'Cycle five', 'P-CK5'), ('CK6', 'Cycle six', 'P-CK6'), ('CK7', 'Cycle seven', 'P-CK7'), ('CK8', 'Cycle eight', 'P-CK8'),
  ('EV1', 'Even one', 'P-EV1'), ('EV2', 'Even two', 'P-EV2'), ('EV3', 'Even three', 'P-EV3'), ('EV4', 'Even four', 'P-EV4')
  on conflict do nothing;
update public.profiles set permissions = (select array_agg(distinct x) from unnest(permissions || array['team_send', 'team_work']) x),
                           team_away = false, team_capacity = 8
 where id in ('00000000-0000-0000-0000-0000000000e1', '00000000-0000-0000-0000-0000000000e2');
delete from public.team_assign_rules;

select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
select set_config('request.jwt.claim.role', 'authenticated', false);
set role authenticated;

-- ---------- a section that hands out its own items: order, then even ----------
do $$
declare v_sec bigint; r jsonb; e1 uuid := '00000000-0000-0000-0000-0000000000e1'; e2 uuid := '00000000-0000-0000-0000-0000000000e2';
begin
  v_sec := public.team_section_save(null, 'قسم التجربة', 8, true, false);
  perform set_config('test.sec', v_sec::text, false);
  perform public.team_section_member(v_sec, e1, 'employee');
  perform public.team_section_member(v_sec, e2, 'employee');
  perform public.team_section_member_cap(v_sec, e1, 1, 3);
  perform public.team_section_member_cap(v_sec, e2, 2, 3);
  perform test.expect_error(format($q$ select public.team_section_member_cap(%s, '00000000-0000-0000-0000-0000000000f1', 1, 3) $q$, v_sec), 'مش في القسم');
  perform public.team_section_cycle_save(v_sec, '{"distribute": true, "fill_mode": "order"}');
  perform test.expect_error(format($q$ select public.team_section_cycle_save(%s, '{"fill_mode": "x"}') $q$, v_sec), 'بالترتيب');
  -- 4 items, caps 3 / 3, «order» → 3 to e1 then 1 to e2
  r := public.team_items_send(v_sec, '[{"sku":"CK1"},{"sku":"CK2"},{"sku":"CK3"},{"sku":"CK4"}]');
  assert (r->>'by_rules')::int = 4, 'section filled: ' || r::text;
  assert (select count(*) from public.team_work_items where section_id = v_sec and assignee = e1) = 3, 'order: e1 first up to 3';
  assert (select count(*) from public.team_work_items where section_id = v_sec and assignee = e2) = 1, 'order: then e2';
  assert (select count(*) from public.team_work_events e join public.team_work_items i on i.id = e.item_id
           where i.section_id = v_sec and e.kind = 'auto_assign' and e.body = 'توزيع القسم') = 4, 'logged as the section''s';
  -- every product now has an owner (the person it went to)
  assert (select count(*) from public.team_product_owners o join public.products p on p.id = o.product_id
           where p.sku in ('CK1', 'CK2', 'CK3', 'CK4')) = 4, 'owners set';
  -- both full today: the next one waits in the queue
  r := public.team_items_send(v_sec, '[{"sku":"CK5"},{"sku":"CK6"},{"sku":"CK7"}]');
  assert (select count(*) from public.team_work_items where section_id = v_sec and sku in ('CK5', 'CK6', 'CK7') and status = 'todo') = 2, 'e2 takes 2 more';
  assert (select status from public.team_work_items where section_id = v_sec and sku = 'CK7') = 'queue', 'the rest waits for tomorrow';
end $$;

-- «even»: a second section, 4 items, caps 4 / 4 → 2 / 2
do $$
declare v_sec bigint; e1 uuid := '00000000-0000-0000-0000-0000000000e1'; e2 uuid := '00000000-0000-0000-0000-0000000000e2';
begin
  v_sec := public.team_section_save(null, 'قسم بالتساوي', 8, true, false);
  perform public.team_section_member(v_sec, e1, 'employee');
  perform public.team_section_member(v_sec, e2, 'employee');
  perform public.team_section_member_cap(v_sec, e1, 1, 4);
  perform public.team_section_member_cap(v_sec, e2, 2, 4);
  perform public.team_section_cycle_save(v_sec, '{"distribute": true, "fill_mode": "even"}');
  -- products without an owner yet (EV1–EV4)
  perform public.team_items_send(v_sec, '[{"sku":"EV1"},{"sku":"EV2"},{"sku":"EV3"},{"sku":"EV4"}]');
  assert (select count(*) from public.team_work_items where section_id = v_sec and assignee = e1) = 2
     and (select count(*) from public.team_work_items where section_id = v_sec and assignee = e2) = 2, 'even split';
end $$;

-- ---------- the owner: theirs even when full (urgent); away → covered, the ownership stays ----------
do $$
declare v_content bigint := (select id from public.team_sections where code = 'content'); v_owner uuid; i public.team_work_items;
        e1 uuid := '00000000-0000-0000-0000-0000000000e1'; e2 uuid := '00000000-0000-0000-0000-0000000000e2';
begin
  select o.user_id into v_owner from public.team_product_owners o join public.products p on p.id = o.product_id where p.sku = 'CK1';
  assert v_owner = e1, 'CK1 belongs to e1';
  perform public.set_team_capacity(e1, 1);     -- e1 is full
  perform public.team_items_send(v_content, '[{"sku":"CK1","reason":"خانة ناقصة"}]');
  select * into i from public.team_work_items where section_id = v_content and sku = 'CK1' and status not in ('confirmed', 'closed');
  assert i.assignee = e1 and i.urgent and i.cover_for is null, 'owner gets it, urgent because full: ' || to_jsonb(i)::text;
  perform public.set_team_capacity(e1, 8);
  perform public.team_item_action(array[i.id], 'close', 'تجربة');
  -- e1 away: a rule hands it to e2, who covers for e1
  perform public.team_set_away(e1, true);
  perform public.team_rule_save(jsonb_build_object('name', 'المحتوى لـ e2', 'section_id', v_content, 'mode', 'single',
                                'targets', jsonb_build_array(jsonb_build_object('user', e2))));
  perform public.team_items_send(v_content, '[{"sku":"CK2"}]');
  select * into i from public.team_work_items where section_id = v_content and sku = 'CK2' and status not in ('confirmed', 'closed');
  assert i.assignee = e2 and i.cover_for = e1, 'covered for the owner: ' || to_jsonb(i)::text;
  assert (select o.user_id from public.team_product_owners o join public.products p on p.id = o.product_id where p.sku = 'CK2') = e1, 'ownership stays';
  perform public.team_set_away(e1, false);
  perform public.team_item_action(array[i.id], 'close', 'تجربة');
  perform public.team_rule_action(r.id, 'delete') from public.team_assign_rules r;
end $$;

-- ---------- the content check: nothing changed on Noon → the submit comes back ----------
reset role;
select set_config('request.jwt.claim.role', '', false);
insert into public.noon_content_prints (sku, partner_sku, print, first_at, last_at)
values ('CK3', 'P-CK3', 'AAA', now() - interval '3 days', now() - interval '2 days');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e1', false);
select set_config('request.jwt.claim.role', 'authenticated', false);
set role authenticated;
do $$
declare v_content bigint := (select id from public.team_sections where code = 'content'); v bigint;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
  perform public.team_items_send(v_content, '[{"sku":"CK3"}]');
  select id into v from public.team_work_items where section_id = v_content and sku = 'CK3' and status = 'todo';
  assert (select assignee from public.team_work_items where id = v) = '00000000-0000-0000-0000-0000000000e1', 'to the owner';
  perform set_config('test.ck3', v::text, false);
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e1', false);
  perform public.team_item_action(array[v], 'start');
  perform public.team_item_action(array[v], 'submit', 'عدّلت');
  assert (select status = 'checking' and after is not null and on_time from public.team_work_items where id = v), 'submitted on time with an after';
end $$;
reset role;
select set_config('request.jwt.claim.role', '', false);
do $$
declare v bigint := current_setting('test.ck3')::bigint; j jsonb;
begin
  -- the engine reads the same content after the submit
  assert exists (select 1 from public.team_print_wanted() where sku = 'CK3'), 'wanted by the engine';
  perform public.apply_noon_content_prints('[{"sku":"CK3","partner_sku":"P-CK3","print":"AAA","title":"t"}]');
  assert (select count(*) from public.noon_content_prints where sku = 'CK3') = 1, 'same content: one row, read again';
  j := app_private.team_work_check();
  assert (j->>'bounced')::int = 1, 'bounced: ' || j::text;
  assert (select status = 'doing' and bounces = 1 and result like 'المنتج ما اتغيّرش%' from public.team_work_items where id = v), 'back to the employee';
  -- submits again; this time Noon has new content → not bounced (Noon has no answer yet → keeps checking)
  update public.team_work_items set status = 'checking', submitted_at = now() - interval '1 minute' where id = v;
  perform public.apply_noon_content_prints('[{"sku":"CK3","partner_sku":"P-CK3","print":"BBB"}]');
  assert (select count(*) from public.noon_content_prints where sku = 'CK3') = 2, 'new content: a new row';
  j := app_private.team_work_check();
  assert (j->>'bounced')::int = 0 and (select status from public.team_work_items where id = v) = 'checking', 'changed: waits for Noon: ' || j::text || (select to_jsonb(i)::text from public.team_work_items i where id = v);
  -- no answer from Noon in the review days → closed without review, counted
  update public.team_work_items set submitted_at = now() - interval '3 days' where id = v;
  j := app_private.team_work_check();
  assert (select status = 'confirmed' and outcome = 'unreviewed' from public.team_work_items where id = v), 'unreviewed: ' || j::text;
end $$;

-- ---------- long: stagnant → waiting → sales decide ----------
insert into public.noon_daily_sales (sku, day, gross_units) values ('CK4', current_date - 3, 2)
  on conflict do nothing;
insert into public.product_movement (product_id, stag_status)
select id, 'high' from public.products where sku in ('CK5', 'CK6')
on conflict (product_id) do update set stag_status = 'high';
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
select set_config('request.jwt.claim.role', 'authenticated', false);
set role authenticated;
do $$
declare v_st bigint := (select id from public.team_sections where code = 'stagnant'); a bigint; b bigint; j jsonb;
begin
  perform public.team_section_cycle_save(v_st, '{"wait_days": 7, "min_units": 1, "min_lift_pct": 20}');
  perform public.team_items_send(v_st, '[{"sku":"CK5"},{"sku":"CK6"}]', '00000000-0000-0000-0000-0000000000e2');
  select id into a from public.team_work_items where section_id = v_st and sku = 'CK5';
  select id into b from public.team_work_items where section_id = v_st and sku = 'CK6';
  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e2', false);
  perform public.team_item_action(array[a, b], 'submit', 'نزّلت السعر');
  assert (select count(*) from public.team_work_items where id in (a, b) and status = 'waiting' and sales_before = 0
            and wait_until > now() + interval '6 days') = 2, 'waiting 7 days';
  perform set_config('test.long', a || ',' || b, false);
end $$;
reset role;
select set_config('request.jwt.claim.role', '', false);
do $$
declare a bigint := split_part(current_setting('test.long'), ',', 1)::bigint; b bigint := split_part(current_setting('test.long'), ',', 2)::bigint;
        j jsonb;
begin
  j := app_private.team_work_check();
  assert (select status from public.team_work_items where id = a) = 'waiting', 'not before the period ends';
  -- the period is over: CK5 sold one piece, CK6 nothing
  update public.team_work_items set submitted_at = now() - interval '9 days', wait_until = now() - interval '2 days' where id in (a, b);
  insert into public.noon_daily_sales (sku, day, gross_units) values ('CK5', current_date - 5, 1), ('CK6', current_date - 1, 0)
    on conflict do nothing;
  j := app_private.team_work_check();
  assert (select status = 'confirmed' and outcome = 'improved' and sales_after = 1 from public.team_work_items where id = a), 'improved: ' || j::text;
  assert (select status = 'closed' and outcome = 'not_improved' from public.team_work_items where id = b), 'not improved';
  assert exists (select 1 from public.team_work_items i where i.sku = 'CK6' and i.status = 'todo'
                   and i.assignee = '00000000-0000-0000-0000-0000000000e2' and i.reason like 'المرة اللي فاتت%'), 'a new plan for the same person';
end $$;

-- ---------- the weekly sample ----------
do $$
declare v_n int; v_s bigint; v_item bigint;
begin
  -- last week's closed items
  update public.team_work_items set confirmed_at = (app_private.cairo_today() - ((extract(dow from app_private.cairo_today())::int + 1) % 7) - 3 + time '12:00') at time zone 'Africa/Cairo'
   where outcome in ('verified', 'unreviewed', 'improved') and sku in ('CK3', 'CK5');
  v_n := app_private.team_audit_pick(true);
  assert v_n >= 2, 'picked from the unreviewed and the others: ' || v_n;
  assert app_private.team_audit_pick() = 0, 'once a week';
  perform set_config('test.sample', (select a.id from public.team_audit_samples a join public.team_work_items i on i.id = a.item_id
                                      where i.sku = 'CK3')::text, false);
  -- back to this month for the KPI below (last week can be last month in the first days of a month)
  update public.team_work_items set confirmed_at = now() where outcome = 'improved' and sku = 'CK5';
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e1', false);
select set_config('request.jwt.claim.role', 'authenticated', false);
set role authenticated;
do $$ begin
  perform test.expect_error($q$ select public.team_audit_list() $q$, 'صلاحية');
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
do $$
declare v_s bigint := current_setting('test.sample')::bigint; v_item bigint;
begin
  assert jsonb_array_length(public.team_audit_list()) >= 2, 'the manager sees the sample';
  perform test.expect_error(format($q$ select public.team_audit_decide(%s, false) $q$, v_s), 'اكتب');
  perform public.team_audit_decide(v_s, false, 'العنوان لسه غلط');
  select item_id into v_item from public.team_audit_samples where id = v_s;
  assert (select status = 'todo' and audit = 'bad' and returns = 1 and result like 'مراجعة العينة%' from public.team_work_items where id = v_item),
         'bad → back to the employee';
end $$;

-- ---------- KPI ----------
do $$
declare j jsonb; e1 uuid := '00000000-0000-0000-0000-0000000000e1';
begin
  perform test.expect_error($q$ select public.team_kpi_settings_save('{"weights": {"achievement": 50}}') $q$, '100');
  j := public.team_kpi_settings_save('{"weights": {"achievement": 25, "quality": 25, "on_time": 15, "impact": 25, "attendance": 10}, "sample_pct": 10}');
  assert (j->'weights'->>'impact')::int = 25, 'weights saved';
  select x into j from jsonb_array_elements(public.team_kpi_team()->'people') x where x->>'user' = '00000000-0000-0000-0000-0000000000e2';
  assert (j->'counts'->>'improved')::int = 1 and (j->'counts'->>'not_improved')::int = 1 and (j->>'impact')::numeric = 50,
         'impact from the long items: ' || j::text;
  assert (j->>'score') is not null, 'a score';
  j := public.team_kpi_team();
  assert jsonb_array_length(j->'people') >= 2 and (j->>'live')::boolean, 'the team''s month';
  j := public.team_manager_board();
  assert jsonb_array_length(j->'sections') >= 12 and (j->>'audit_pending')::int >= 1, 'the manager''s board: ' || left(j::text, 300);
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000e1', false);
do $$
declare j jsonb;
begin
  j := public.team_kpi_me();
  assert j ? 'today' and j ? 'month' and (j->'today'->>'open')::int >= 0 and j->'rank' = 'null'::jsonb, 'mine, no ranking: ' || left(j::text, 300);
  assert (j->'month'->'counts'->>'unreviewed')::int >= 0, 'counts';
  perform test.expect_error($q$ select public.team_kpi_team() $q$, 'صلاحية');
  perform test.expect_error($q$ select public.team_manager_board() $q$, 'صلاحية');
end $$;
reset role;
select set_config('request.jwt.claim.role', '', false);
do $$
declare v_n int;
begin
  v_n := app_private.team_kpi_freeze((current_date - interval '1 month')::date);
  assert app_private.team_kpi_freeze((current_date - interval '1 month')::date) = 0, 'frozen once';
  v_n := app_private.team_kpi_freeze(current_date);
  assert v_n >= 1 and (select count(*) from public.team_kpi_months where month = date_trunc('month', current_date)::date) >= 1, 'frozen this month (test)';
  delete from public.team_kpi_months;
  -- attendance from HR: three past work days (Sat–Mon of last week): on time, late, no punch
  declare v_emp uuid; v_sat date := app_private.cairo_today() - ((extract(dow from app_private.cairo_today())::int + 1) % 7) - 7; a jsonb;
  begin
    select id into v_emp from public.hr_employees where profile_id = '00000000-0000-0000-0000-0000000000e2';
    if v_emp is null then
      insert into public.hr_employees (profile_id, code, full_name) values ('00000000-0000-0000-0000-0000000000e2', 'KPI-E2', 'e2')
      returning id into v_emp;
    end if;
    update public.hr_employees set active = true, hire_date = v_sat, shift_id = null, custom_start = '09:00', custom_grace = 15,
                                   custom_work_days = '{0,1,2,3,4,6}', device_sn = null, device_user_id = 'KPI-E2' where id = v_emp;
    insert into public.hr_punches (device_user_id, punched_at) values
      ('KPI-E2', v_sat + time '08:55'), ('KPI-E2', v_sat + time '17:01'), ('KPI-E2', v_sat + 1 + time '10:30');
    a := app_private.team_attendance('00000000-0000-0000-0000-0000000000e2', v_sat, v_sat + 2);
    assert (a->>'work_days')::int = 3 and (a->>'absent')::int = 1 and (a->>'late')::int = 1 and (a->>'score')::numeric = 87, 'attendance: ' || a::text;
  end;
end $$;
select set_config('request.jwt.claim.role', '', false);
\echo 'team cycle and KPI tests passed'
