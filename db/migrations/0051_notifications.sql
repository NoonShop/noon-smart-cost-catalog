-- =====================================================================
-- Noon Smart Cost Catalog — 0051: notifications that matter (2026-12-08)
--
-- One place for every notification: the bell in the site and the e-mails (to the address each user signs in with).
--   * notify_types  : the table in Settings → «الإشعارات»: each kind, who gets it, when (instant / the 9:00 summary /
--                     11:00 and 15:00 / Saturday's weekly / the site only), e-mail on or off, and limits for money alerts.
--   * notify_mutes  : a person turns a kind off for themselves (not the locked ones: urgent, escalated, sync failed).
--   * notifications : one row per person per thing. The same thing again updates the row (30 items sent at once are one
--                     notification, not 30), and a row closes by itself when the thing is done.
-- Rules: instant e-mails go out in work hours only (Saturday–Thursday 9–17 Cairo) except money and sync alerts; the
-- nightly check's results wait for the 9:00 summary; money alerts go to managers only, and only for products that matter
-- (top sellers or stock worth more than a set amount).
-- Sources: triggers on the task / item events (instant), notify_tick() every 15 minutes in work hours (deadlines, stale
-- queues and reviews, money alerts, closing what is done), notify_digest() at 9:00, notify_weekly() on Saturday.
-- The mailer (engine/noon_catalog/notify_mail.py) only reads what to send and marks it sent; it prints counts only.
-- =====================================================================

create table public.notify_types (
  code     text primary key,
  label    text not null,
  audience text not null check (audience in ('employee', 'supervisor', 'manager')),
  timing   text not null check (timing in ('instant', 'digest', 'twice', 'weekly', 'page')),
  email    boolean not null default true,
  active   boolean not null default true,
  locked   boolean not null default false,     -- nobody can mute it, and it can't be turned off
  params   jsonb not null default '{}',
  sort     int not null default 0
);
insert into public.notify_types (code, label, audience, timing, email, locked, params, sort) values
  ('item_urgent',          'بند عاجل اتبعتلك',                         'employee',   'instant', true,  true,  '{}', 1),
  ('item_new',             'بنود جديدة اتبعتتلك',                      'employee',   'digest',  true,  false, '{}', 2),
  ('item_returned',        'بند رجعلك من فحص الليل',                   'employee',   'digest',  true,  false, '{}', 3),
  ('item_returned_review', 'بند رجّعه المراجع',                        'employee',   'instant', true,  false, '{}', 4),
  ('item_due_soon',        'بند فاضل على مهلته ساعة',                  'employee',   'instant', false, false, '{"minutes": 60}', 5),
  ('item_late',            'بند عدّى المهلة',                          'employee',   'digest',  true,  false, '{}', 6),
  ('comment',              'تعليق على بند أو مهمة ليك',                'employee',   'instant', false, false, '{}', 7),
  ('task_new',             'مهمة عامة جديدة',                          'employee',   'instant', true,  false, '{}', 8),
  ('task_returned',        'مهمة رجعتلك للتعديل',                      'employee',   'instant', true,  false, '{}', 9),
  ('task_review',          'مهمة مستنية مراجعتك',                      'employee',   'digest',  true,  false, '{}', 10),
  ('item_escalated',       'بند رجع للمرة التالتة ومحتاج قرارك',      'supervisor', 'instant', true,  true,  '{}', 20),
  ('item_notmine',         'موظف قال «مش قسمي»',                      'supervisor', 'instant', false, false, '{}', 21),
  ('queue_stale',          'بنود في الطابور من غير توزيع',             'supervisor', 'twice',   true,  false, '{"hours": 4}', 22),
  ('review_stale',         'بنود مستنية مراجعتك',                      'supervisor', 'twice',   true,  false, '{"hours": 4}', 23),
  ('biz_not_live',         'منتج مهم وقف Live أو اترفض وعليه مخزون',  'manager',    'instant', true,  false, '{"top": 50, "min_value": 500}', 30),
  ('biz_buybox',           'منتج من الأعلى مبيعًا خسر الـ Buy Box',   'manager',    'instant', true,  false, '{"top": 50}', 31),
  ('biz_losing',           'منتج بيبيع وبقى بيخسر',                   'manager',    'instant', true,  false, '{"top": 50}', 32),
  ('sync_failed',          'مزامنة نون أو Odoo وقفت',                  'manager',    'instant', true,  true,  '{"hours": 30}', 33),
  ('weekly_team',          'تقرير الفريق الأسبوعي',                    'manager',    'weekly',  true,  false, '{}', 40);

create table public.notify_mutes (
  user_id uuid not null references public.profiles (id) on delete cascade,
  code    text not null references public.notify_types (code) on delete cascade,
  primary key (user_id, code)
);

create table public.notifications (
  id          bigint generated always as identity primary key,
  user_id     uuid not null references public.profiles (id) on delete cascade,
  code        text not null references public.notify_types (code) on delete cascade,
  key         text not null,                 -- the thing it is about; the same key updates the open row
  title       text not null,
  body        text,
  link        text,                          -- a route in the site, e.g. team/mine
  n           int not null default 1,        -- how many things it stands for
  data        jsonb not null default '{}',   -- {item, task, product}
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  seen_at     timestamptz,
  resolved_at timestamptz,
  emailed_at  timestamptz
);
create unique index notifications_open_uq on public.notifications (user_id, key) where resolved_at is null;
create index notifications_user_idx on public.notifications (user_id, updated_at desc);
create index notifications_mail_idx on public.notifications (emailed_at) where emailed_at is null and resolved_at is null;

do $$
declare t text;
begin
  foreach t in array array['notify_types', 'notify_mutes', 'notifications'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
end $$;
grant select on public.notify_types to authenticated;
create policy members_read on public.notify_types for select to authenticated using ((select app_private.is_active_member()));
grant select on public.notifications to authenticated;
create policy own_read on public.notifications for select to authenticated using (user_id = (select auth.uid()));
grant select on public.notify_mutes to authenticated;
create policy own_read on public.notify_mutes for select to authenticated using (user_id = (select auth.uid()));

-- =====================================================================
-- helpers
-- =====================================================================
-- work hours are Saturday–Thursday 9:00–17:00 Cairo
create or replace function app_private.in_work_hours(p timestamptz default now())
returns boolean language sql stable set search_path = '' as $$
  select extract(dow from p at time zone 'Africa/Cairo') <> 5
     and (p at time zone 'Africa/Cairo')::time between time '09:00' and time '17:00'
$$;

-- a moment plus some work hours (the same rule as the site's deadlines)
create or replace function app_private.add_work_hours(p_from timestamptz, p_hours numeric)
returns timestamptz language plpgsql stable set search_path = '' as $$
declare v_left numeric := p_hours * 3600; v_at timestamp := p_from at time zone 'Africa/Cairo'; v_start timestamp; v_end timestamp; v_take numeric;
begin
  for i in 1..400 loop
    if extract(dow from v_at) = 5 then v_at := v_at::date + 1 + time '09:00'; continue; end if;
    v_start := greatest(v_at, v_at::date + time '09:00');
    v_end := v_at::date + time '17:00';
    if v_start >= v_end then v_at := v_at::date + 1 + time '09:00'; continue; end if;
    v_take := extract(epoch from v_end - v_start);
    if v_take >= v_left then return (v_start + make_interval(secs => v_left)) at time zone 'Africa/Cairo'; end if;
    v_left := v_left - v_take;
    v_at := v_at::date + 1 + time '09:00';
  end loop;
  return (v_at) at time zone 'Africa/Cairo';
end $$;

create or replace function app_private.item_deadline(i public.team_work_items)
returns timestamptz language sql stable security definer set search_path = public, app_private as $$
  select coalesce(i.due_at, app_private.add_work_hours(coalesce(i.cycle_start, i.assigned_at, i.created_at),
                                                       (select sla_hours from public.team_sections where id = i.section_id)))
         + make_interval(secs => (i.held_ms + case when i.hold_at is not null then app_private.work_ms(i.hold_at, now()) else 0 end) / 1000.0)
$$;
revoke all on function app_private.item_deadline(public.team_work_items) from public, anon, authenticated;

create or replace function app_private.notify_managers()
returns setof uuid language sql stable security definer set search_path = public, app_private as $$
  select id from public.profiles where active and (role = 'admin' or app_private.team_can(id, 'team_manage'))
$$;
revoke all on function app_private.notify_managers() from public, anon, authenticated;

-- the section's supervisors, else the managers
create or replace function app_private.notify_supervisors(p_section bigint)
returns setof uuid language plpgsql stable security definer set search_path = public, app_private as $$
begin
  return query select m.user_id from public.team_section_members m join public.profiles p on p.id = m.user_id
                where m.section_id = p_section and m.role = 'supervisor' and p.active;
  if not found then return query select * from app_private.notify_managers(); end if;
end $$;
revoke all on function app_private.notify_supervisors(bigint) from public, anon, authenticated;

-- add or refresh one notification. p_add: add to the count of the open row (grouping) instead of replacing it.
create or replace function app_private.notify_push(p_user uuid, p_code text, p_key text, p_title text, p_body text,
                                                   p_link text, p_data jsonb default '{}', p_add boolean default false)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare t public.notify_types;
begin
  select * into t from public.notify_types where code = p_code;
  if not found or not t.active or p_user is null then return; end if;
  if not exists (select 1 from public.profiles where id = p_user and active) then return; end if;
  insert into public.notifications (user_id, code, key, title, body, link, data)
  values (p_user, p_code, p_key, left(p_title, 300), left(p_body, 1000), p_link, coalesce(p_data, '{}'))
  on conflict (user_id, key) where resolved_at is null do update
     set n = case when p_add then public.notifications.n + 1 else public.notifications.n end,
         title = excluded.title, body = excluded.body, data = excluded.data,
         -- the same thing again with nothing new (every tick re-checks): leave it as it is, read stays read
         updated_at = case when p_add or (excluded.title, excluded.body) is distinct from (public.notifications.title, public.notifications.body)
                           then now() else public.notifications.updated_at end,
         seen_at = case when p_add or excluded.title is distinct from public.notifications.title then null else public.notifications.seen_at end,
         emailed_at = case when p_add then null else public.notifications.emailed_at end;
end $$;
revoke all on function app_private.notify_push(uuid, text, text, text, text, text, jsonb, boolean) from public, anon, authenticated;

create or replace function app_private.notify_resolve(p_key_like text, p_data_key text default null, p_data_val text default null)
returns void language sql volatile security definer set search_path = public as $$
  update public.notifications set resolved_at = now()
   where resolved_at is null and key like p_key_like
     and (p_data_key is null or data->>p_data_key = p_data_val)
$$;
revoke all on function app_private.notify_resolve(text, text, text) from public, anon, authenticated;

-- =====================================================================
-- instant: from the task and item events
-- =====================================================================
create or replace function app_private.notify_on_item_event()
returns trigger language plpgsql security definer set search_path = public, app_private as $$
declare i public.team_work_items; v_sec text; u uuid; v_n int;
begin
  select * into i from public.team_work_items where id = new.item_id;
  select name into v_sec from public.team_sections where id = i.section_id;
  if new.kind in ('created', 'assign', 'auto_assign') and new.to_user is not null and new.to_user is distinct from new.actor then
    if i.urgent then
      perform app_private.notify_push(new.to_user, 'item_urgent', 'item:' || i.id || ':' || i.attempt,
        format('بند عاجل في «%s»: %s', v_sec, i.sku), coalesce(i.reason, ''), 'team/mine', jsonb_build_object('item', i.id));
    else
      perform app_private.notify_push(new.to_user, 'item_new', format('new:%s:%s', i.section_id, (now() at time zone 'Africa/Cairo')::date),
        format('بنود جديدة في «%s»', v_sec), null, 'team/mine', jsonb_build_object('section', i.section_id), true);
      update public.notifications set title = format('%s بند جديد في «%s»', n, v_sec)
       where user_id = new.to_user and resolved_at is null
         and key = format('new:%s:%s', i.section_id, (now() at time zone 'Africa/Cairo')::date) and n > 1;
    end if;
  elsif new.kind = 'return' and new.to_user is not null then
    perform app_private.notify_push(new.to_user, case when new.actor is null then 'item_returned' else 'item_returned_review' end,
      'ret:' || i.id || ':' || i.attempt, format('رجعلك %s في «%s»', i.sku, v_sec), new.body, 'team/mine', jsonb_build_object('item', i.id));
  elsif new.kind = 'escalated' then
    for u in select * from app_private.notify_supervisors(i.section_id) loop
      perform app_private.notify_push(u, 'item_escalated', 'esc:' || i.id, format('%s رجع للمرة التالتة في «%s»', i.sku, v_sec),
        new.body, 'team/distribute', jsonb_build_object('item', i.id));
    end loop;
  elsif new.kind = 'notmine' then
    for u in select * from app_private.notify_supervisors(i.section_id) loop
      perform app_private.notify_push(u, 'item_notmine', 'notmine:' || i.id,
        format('%s قال «مش قسمي» على %s', app_private.team_name(new.actor), i.sku), new.body, 'team/distribute', jsonb_build_object('item', i.id));
    end loop;
  elsif new.kind = 'comment' then
    for u in select distinct x from unnest(array[i.assignee, i.created_by]) x where x is not null and x is distinct from new.actor loop
      perform app_private.notify_push(u, 'comment', 'cmt:item:' || i.id, format('%s علّق على %s', app_private.team_name(new.actor), i.sku),
        new.body, 'team/mine', jsonb_build_object('item', i.id));
    end loop;
  end if;
  -- the employee acted: what was about this item for them is done
  if new.kind in ('start', 'submit', 'notmine', 'take') then
    update public.notifications set resolved_at = now()
     where resolved_at is null and user_id = new.actor and data->>'item' = i.id::text
       and code in ('item_urgent', 'item_returned', 'item_returned_review', 'item_due_soon');
  end if;
  if new.kind in ('approve', 'return', 'assign', 'close', 'unassign') then
    update public.notifications set resolved_at = now()
     where resolved_at is null and data->>'item' = i.id::text and code in ('item_escalated', 'item_notmine');
  end if;
  return null;
end $$;
create trigger team_work_events_notify after insert on public.team_work_events
  for each row execute function app_private.notify_on_item_event();

create or replace function app_private.notify_on_task_event()
returns trigger language plpgsql security definer set search_path = public, app_private as $$
declare t public.team_tasks; u uuid;
begin
  select * into t from public.team_tasks where id = new.task_id;
  if not found then return null; end if;
  if new.kind in ('created', 'send_now', 'reassign') and (t.send_at is null or t.send_at <= now()) then
    perform app_private.notify_push(t.to_user, 'task_new', 'task:' || t.id, format('%s بعتلك مهمة: %s', app_private.team_name(t.from_user), t.type),
      t.note, 'team/tasks?view=inbox&open=' || t.id, jsonb_build_object('task', t.id));
  elsif new.kind = 'return' then
    perform app_private.notify_push(t.to_user, 'task_returned', 'taskret:' || t.id, format('مهمة «%s» رجعتلك للتعديل', t.type),
      new.body, 'team/tasks?view=inbox&open=' || t.id, jsonb_build_object('task', t.id));
  elsif new.kind = 'submit' then
    perform app_private.notify_push(t.from_user, 'task_review', 'taskrev:' || t.id, format('%s سلّم «%s» للمراجعة', app_private.team_name(t.to_user), t.type),
      null, 'team/tasks?view=sent&open=' || t.id, jsonb_build_object('task', t.id));
  elsif new.kind = 'comment' then
    for u in select distinct x from unnest(array[t.from_user, t.to_user]) x where x is distinct from new.actor loop
      perform app_private.notify_push(u, 'comment', 'cmt:task:' || t.id, format('%s علّق على «%s»', app_private.team_name(new.actor), t.type),
        new.body, 'team/tasks?open=' || t.id, jsonb_build_object('task', t.id));
    end loop;
  end if;
  if new.kind in ('start', 'submit', 'done') then
    update public.notifications set resolved_at = now()
     where resolved_at is null and user_id = new.actor and data->>'task' = t.id::text and code in ('task_new', 'task_returned');
  end if;
  if new.kind in ('approve', 'return', 'done', 'delete') then
    update public.notifications set resolved_at = now() where resolved_at is null and data->>'task' = t.id::text and code = 'task_review';
  end if;
  return null;
end $$;
create trigger team_task_events_notify after insert on public.team_task_events
  for each row execute function app_private.notify_on_task_event();

-- =====================================================================
-- money alerts (managers): only products that matter
-- =====================================================================
create or replace function app_private.notify_business()
returns int language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_top int; v_min numeric; r record; u uuid; v_n int := 0; v_hours int; v_last timestamptz;
begin
  -- products that matter: the top sellers of the last 30 days
  create temp table if not exists _top_sellers (product_id bigint primary key, sku text, name text, units int, rnk int) on commit drop;
  truncate _top_sellers;
  insert into _top_sellers
  select p.id, p.sku, p.product_name, s.u, row_number() over (order by s.u desc)
    from (select sku, sum(shipped_units) u from public.noon_daily_sales where day > current_date - 31 group by sku having sum(shipped_units) > 0) s
    join public.products p on p.sku = s.sku
   order by s.u desc limit 500;

  -- stopped being live / rejected, with stock: a top seller, or the stock is worth enough
  select coalesce((params->>'top')::int, 50), coalesce((params->>'min_value')::numeric, 500) into v_top, v_min
    from public.notify_types where code = 'biz_not_live' and active;
  if found then
    for r in
      select p.id, p.sku, p.product_name, app_private.noon_issue_text(n.issues, n.content) why, n.net_stock,
             round(greatest(n.net_stock, 0) * coalesce(p.final_cost, 0)) val, t.rnk
        from public.noon_listing_status n join public.products p on upper(p.sku) = upper(n.sku)
        left join _top_sellers t on t.product_id = p.id
       where n.live = false and coalesce(n.net_stock, 0) > 0
         and (t.rnk <= v_top or greatest(n.net_stock, 0) * coalesce(p.final_cost, 0) >= v_min)
    loop
      for u in select * from app_private.notify_managers() loop
        perform app_private.notify_push(u, 'biz_not_live', 'notlive:' || r.id, format('%s مش Live وعليه %s قطعة', r.sku, r.net_stock),
          concat_ws(' — ', r.product_name, case when r.rnk is not null then format('رقم %s في المبيعات', r.rnk) end,
                    format('مخزون بـ %s ريال', r.val), r.why),
          'product/' || r.sku, jsonb_build_object('product', r.id));
      end loop;
      v_n := v_n + 1;
    end loop;
    -- back live: closed
    update public.notifications x set resolved_at = now()
      from public.products p join public.noon_listing_status n on upper(n.sku) = upper(p.sku)
     where x.resolved_at is null and x.code = 'biz_not_live' and (x.data->>'product')::bigint = p.id and (n.live or coalesce(n.net_stock, 0) <= 0);
  end if;

  -- a top seller lost the Buy Box (latest day in the last 3 days below 100%)
  select coalesce((params->>'top')::int, 50) into v_top from public.notify_types where code = 'biz_buybox' and active;
  if found then
    for r in
      select t.product_id id, t.sku, t.name, t.rnk, b.buy_box_pct, b.day
        from _top_sellers t
        join lateral (select s.buy_box_pct, s.day from public.noon_daily_sales s where s.sku = t.sku and s.buy_box_pct is not null
                       order by s.day desc limit 1) b on true
       where t.rnk <= v_top and b.buy_box_pct < 100 and b.day >= current_date - 3
    loop
      for u in select * from app_private.notify_managers() loop
        perform app_private.notify_push(u, 'biz_buybox', 'buybox:' || r.id, format('%s خسر الـ Buy Box (%s%%)', r.sku, round(r.buy_box_pct)),
          format('%s — رقم %s في المبيعات', r.name, r.rnk), 'product/' || r.sku, jsonb_build_object('product', r.id));
      end loop;
    end loop;
    update public.notifications x set resolved_at = now()
     where x.resolved_at is null and x.code = 'biz_buybox'
       and coalesce((select s.buy_box_pct from public.noon_daily_sales s join public.products p on p.sku = s.sku
                      where p.id = (x.data->>'product')::bigint and s.buy_box_pct is not null order by s.day desc limit 1), 100) >= 100;
  end if;

  -- a top seller is losing money at its Noon price
  select coalesce((params->>'top')::int, 50) into v_top from public.notify_types where code = 'biz_losing' and active;
  if found then
    for r in
      select t.product_id id, t.sku, t.name, t.rnk, pp.profit_now, pp.current_price
        from _top_sellers t join public.product_prices pp on pp.product_id = t.product_id
       where t.rnk <= v_top and pp.profit_now < 0
    loop
      for u in select * from app_private.notify_managers() loop
        perform app_private.notify_push(u, 'biz_losing', 'losing:' || r.id, format('%s بيخسر %s ريال في القطعة', r.sku, round(abs(r.profit_now), 2)),
          format('%s — رقم %s في المبيعات، السعر %s', r.name, r.rnk, r.current_price), 'product/' || r.sku, jsonb_build_object('product', r.id));
      end loop;
    end loop;
    update public.notifications x set resolved_at = now()
     where x.resolved_at is null and x.code = 'biz_losing'
       and coalesce((select pp.profit_now from public.product_prices pp where pp.product_id = (x.data->>'product')::bigint), 0) >= 0;
  end if;

  -- the Noon sync or the Odoo read has not succeeded for a while, or the last one failed
  select coalesce((params->>'hours')::int, 30) into v_hours from public.notify_types where code = 'sync_failed' and active;
  if found then
    select max(finished_at) into v_last from public.noon_sync_runs where status = 'completed';
    if v_last is null or v_last < now() - make_interval(hours => v_hours) then
      for u in select * from app_private.notify_managers() loop
        perform app_private.notify_push(u, 'sync_failed', 'sync:noon', 'مزامنة نون وقفت',
          format('آخر مزامنة ناجحة: %s', coalesce(to_char(v_last at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI'), 'مفيش')), 'reports', '{}');
      end loop;
    else
      perform app_private.notify_resolve('sync:noon');
    end if;
    select max(finished_at) into v_last from public.cost_runs where status = 'completed';
    if v_last is null or v_last < now() - make_interval(hours => v_hours) then
      for u in select * from app_private.notify_managers() loop
        perform app_private.notify_push(u, 'sync_failed', 'sync:odoo', 'قراية Odoo وقفت',
          format('آخر قراية ناجحة: %s', coalesce(to_char(v_last at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI'), 'مفيش')), 'reports', '{}');
      end loop;
    else
      perform app_private.notify_resolve('sync:odoo');
    end if;
  end if;
  return v_n;
end $$;
revoke all on function app_private.notify_business() from public, anon, authenticated;

-- =====================================================================
-- every 15 minutes: deadlines, stale queues / reviews (11:00 and 15:00), money alerts, closing what is done
-- =====================================================================
create or replace function app_private.notify_check()
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare r record; u uuid; v_soon int; v_hours int; v_slot text; v_now timestamp := now() at time zone 'Africa/Cairo';
begin
  -- close what is no longer true
  update public.notifications x set resolved_at = now()
    from public.team_work_items i
   where x.resolved_at is null and x.code in ('item_urgent', 'item_returned', 'item_returned_review', 'item_due_soon', 'item_late')
     and i.id = (x.data->>'item')::bigint and (i.assignee is distinct from x.user_id or i.status not in ('todo', 'doing', 'hold'));
  update public.notifications x set resolved_at = now()
    from public.team_work_items i
   where x.resolved_at is null and x.code in ('item_escalated', 'item_notmine')
     and i.id = (x.data->>'item')::bigint and not (i.status in ('review', 'queue'));
  update public.notifications x set resolved_at = now()
    from public.team_tasks t
   where x.resolved_at is null and x.code in ('task_new', 'task_returned', 'task_review') and t.id = (x.data->>'task')::bigint
     and (t.status = 'done' or (x.code = 'task_review' and t.status <> 'review') or (x.code <> 'task_review' and t.status in ('review', 'done')));
  update public.notifications set resolved_at = now()
   where resolved_at is null and code = 'item_new' and key not like '%:' || (v_now::date)::text;

  -- scheduled general tasks whose time came (no event fires when send_at passes)
  for r in select t.* from public.team_tasks t where t.status = 'new' and t.send_at between now() - interval '1 day' and now()
              and not exists (select 1 from public.notifications x where x.user_id = t.to_user and x.key = 'task:' || t.id) loop
    perform app_private.notify_push(r.to_user, 'task_new', 'task:' || r.id, format('%s بعتلك مهمة: %s', app_private.team_name(r.from_user), r.type),
      r.note, 'team/tasks?view=inbox&open=' || r.id, jsonb_build_object('task', r.id));
  end loop;

  -- deadlines
  select coalesce((params->>'minutes')::int, 60) into v_soon from public.notify_types where code = 'item_due_soon';
  for r in select i.*, app_private.item_deadline(i) dl, s.name sec from public.team_work_items i join public.team_sections s on s.id = i.section_id
            where i.status in ('todo', 'doing') and i.assignee is not null loop
    if r.dl < now() then
      perform app_private.notify_push(r.assignee, 'item_late', 'late:' || r.id || ':' || r.attempt, format('%s عدّى المهلة في «%s»', r.sku, r.sec),
        null, 'team/mine', jsonb_build_object('item', r.id));
    elsif r.dl < now() + make_interval(mins => v_soon) and app_private.in_work_hours() then
      perform app_private.notify_push(r.assignee, 'item_due_soon', 'due:' || r.id || ':' || r.attempt,
        format('%s فاضل على مهلته أقل من %s دقيقة', r.sku, v_soon), r.sec, 'team/mine', jsonb_build_object('item', r.id));
    end if;
  end loop;

  -- stale queues and reviews: twice a day, at 11:00 and 15:00 Cairo (the first tick of that hour)
  v_slot := case when extract(hour from v_now) in (11, 15) and extract(dow from v_now) <> 5 then v_now::date || '-' || extract(hour from v_now) end;
  if v_slot is not null then
    select coalesce((params->>'hours')::int, 4) into v_hours from public.notify_types where code = 'queue_stale';
    for r in select i.section_id, count(*) n, s.name from public.team_work_items i join public.team_sections s on s.id = i.section_id
              where i.status = 'queue' and i.created_at < now() - make_interval(hours => v_hours) group by i.section_id, s.name loop
      for u in select * from app_private.notify_supervisors(r.section_id) loop
        perform app_private.notify_push(u, 'queue_stale', format('queue:%s:%s', r.section_id, v_slot), format('%s بند في طابور «%s» من غير توزيع', r.n, r.name),
          format('من أكتر من %s ساعات', v_hours), 'team/distribute', jsonb_build_object('section', r.section_id));
      end loop;
    end loop;
    select coalesce((params->>'hours')::int, 4) into v_hours from public.notify_types where code = 'review_stale';
    for r in select i.section_id, count(*) n, s.name from public.team_work_items i join public.team_sections s on s.id = i.section_id
              where i.status = 'review' and coalesce(i.checked_at, i.submitted_at) < now() - make_interval(hours => v_hours) group by i.section_id, s.name loop
      for u in select * from app_private.notify_supervisors(r.section_id) loop
        perform app_private.notify_push(u, 'review_stale', format('review:%s:%s', r.section_id, v_slot), format('%s بند مستني مراجعتك في «%s»', r.n, r.name),
          format('من أكتر من %s ساعات', v_hours), 'team/distribute', jsonb_build_object('section', r.section_id));
      end loop;
    end loop;
  end if;
  update public.notifications set resolved_at = now()
   where resolved_at is null and code in ('queue_stale', 'review_stale') and created_at < now() - interval '3 hours';

  perform app_private.notify_business();
end $$;
revoke all on function app_private.notify_check() from public, anon, authenticated;

-- what to e-mail now, one e-mail per person: instant kinds not sent yet, e-mail on, not muted; outside work hours only
-- money and sync alerts. Returns [{user, email, name, ids:[..], items:[{title, body, link}]}]
create or replace function public.notify_tick()
returns jsonb language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_work boolean := app_private.in_work_hours();
begin
  perform app_private.require_system();
  perform app_private.notify_check();
  return coalesce((
    select jsonb_agg(jsonb_build_object('user', p.id, 'email', p.email, 'name', coalesce(nullif(btrim(p.full_name), ''), p.email),
                                        'ids', x.ids, 'items', x.items))
      from (select n.user_id, jsonb_agg(n.id order by n.updated_at) ids,
                   jsonb_agg(jsonb_build_object('title', n.title, 'body', n.body, 'link', n.link, 'n', n.n) order by t.sort, n.updated_at) items
              from public.notifications n join public.notify_types t on t.code = n.code
             where n.resolved_at is null and n.emailed_at is null and t.active and t.email and t.timing = 'instant'
               and n.updated_at > now() - interval '24 hours'
               and (v_work or t.audience = 'manager')
               and (t.locked or not exists (select 1 from public.notify_mutes m where m.user_id = n.user_id and m.code = n.code))
             group by n.user_id) x
      join public.profiles p on p.id = x.user_id and p.active and coalesce(p.email, '') like '%@%'), '[]');
end $$;
revoke all on function public.notify_tick() from public, anon, authenticated;

create or replace function public.notify_mark_emailed(p_ids bigint[])
returns int language plpgsql volatile security definer set search_path = public, app_private as $$
declare v int;
begin
  perform app_private.require_system();
  update public.notifications set emailed_at = now() where id = any (p_ids) and emailed_at is null;
  get diagnostics v = row_count;
  return v;
end $$;
revoke all on function public.notify_mark_emailed(bigint[]) from public, anon, authenticated;

-- =====================================================================
-- 9:00 summary: one e-mail per person with what concerns them; [{user, email, name, ids, sections:[{title, lines:[..]}]}]
-- =====================================================================
create or replace function public.notify_digest()
returns jsonb language plpgsql volatile security definer set search_path = public, app_private as $$
declare p record; v_out jsonb := '[]'; v_secs jsonb; v_lines jsonb; v_ids jsonb; v_y date := (now() at time zone 'Africa/Cairo')::date - 1;
        v_rev numeric; v_avg numeric; v_units int; v_mgr boolean;
begin
  perform app_private.require_system();
  perform app_private.notify_check();
  for p in select pr.* from public.profiles pr where pr.active and pr.role <> 'viewer' and coalesce(pr.email, '') like '%@%' loop
    v_secs := '[]';
    v_mgr := p.id in (select * from app_private.notify_managers());
    -- my items, by section
    select coalesce(jsonb_agg(format('%s: %s بند%s', s.name, x.n, case when x.back > 0 then format(' (رجعلك %s)', x.back) else '' end) order by s.sort), '[]')
      into v_lines
      from (select section_id, count(*) n, count(*) filter (where returned) back from public.team_work_items
             where assignee = p.id and status in ('todo', 'doing', 'hold') group by 1) x join public.team_sections s on s.id = x.section_id;
    if jsonb_array_length(v_lines) > 0 then
      v_secs := v_secs || jsonb_build_object('title', 'شغلك النهارده', 'link', 'team/mine', 'lines', v_lines);
    end if;
    -- what waited for the summary (returned overnight, late, new, reviews), not muted
    select coalesce(jsonb_agg(n.title || coalesce(' — ' || n.body, '') order by t.sort, n.updated_at), '[]'), coalesce(jsonb_agg(n.id), '[]')
      into v_lines, v_ids
      from public.notifications n join public.notify_types t on t.code = n.code
     where n.user_id = p.id and n.resolved_at is null and n.emailed_at is null and t.active and t.email and t.timing = 'digest'
       and t.code <> 'item_new'   -- the new items are already counted in «شغلك النهارده»
       and (t.locked or not exists (select 1 from public.notify_mutes m where m.user_id = p.id and m.code = n.code));
    if jsonb_array_length(v_lines) > 0 then
      v_secs := v_secs || jsonb_build_object('title', 'محتاج تبص عليه', 'link', 'team/mine', 'lines', v_lines);
    end if;
    v_ids := v_ids || coalesce((select jsonb_agg(n.id) from public.notifications n
                                 where n.user_id = p.id and n.code = 'item_new' and n.resolved_at is null and n.emailed_at is null), '[]');
    select count(*) into v_units from public.team_work_items where assignee = p.id and confirmed_at::date = v_y;
    if v_units > 0 then
      v_secs := v_secs || jsonb_build_object('title', 'امبارح', 'lines', jsonb_build_array(format('اتأكدلك %s بند', v_units)));
    end if;
    select count(*) into v_units from public.team_tasks where to_user = p.id and status in ('new', 'doing') and (send_at is null or send_at <= now());
    if v_units > 0 then
      v_secs := v_secs || jsonb_build_object('title', 'مهام عامة', 'link', 'team/tasks?view=inbox', 'lines', jsonb_build_array(format('عندك %s مهمة مفتوحة', v_units)));
    end if;
    -- my sections as supervisor
    select coalesce(jsonb_agg(format('%s: طابور %s، للمراجعة %s، متأخر %s', s.name, x.q, x.r, x.l) order by s.sort), '[]') into v_lines
      from (select i.section_id, count(*) filter (where i.status = 'queue') q, count(*) filter (where i.status = 'review') r,
                   count(*) filter (where i.status in ('todo', 'doing') and app_private.item_deadline(i) < now()) l
              from public.team_work_items i
             where i.status in ('queue', 'review', 'todo', 'doing') and (app_private.team_supervises(p.id, i.section_id))
             group by 1) x join public.team_sections s on s.id = x.section_id
     where x.q + x.r + x.l > 0;
    if jsonb_array_length(v_lines) > 0 then
      v_secs := v_secs || jsonb_build_object('title', 'أقسامك', 'link', 'team/distribute', 'lines', v_lines);
    end if;
    -- managers: yesterday's sales, the money alerts still open, the team yesterday
    if v_mgr then
      select coalesce(sum(revenue_shipped), 0), coalesce(sum(shipped_units), 0) into v_rev, v_units from public.noon_daily_sales where day = v_y;
      select coalesce(sum(revenue_shipped), 0) / 7 into v_avg from public.noon_daily_sales where day between v_y - 7 and v_y - 1;
      v_lines := jsonb_build_array(format('مبيعات %s: %s ريال (%s قطعة)%s', v_y, to_char(round(v_rev), 'FM999,999,999'), v_units,
                   case when v_avg > 0 then format('، %s%s%% عن متوسط الأسبوع', case when v_rev >= v_avg then '+' else '' end, round((v_rev - v_avg) / v_avg * 100)) else '' end));
      v_lines := v_lines || coalesce((select jsonb_agg(x) from (
                   select format('%s: %s', t.label, count(*)) x from public.notifications n join public.notify_types t on t.code = n.code
                    where n.user_id = p.id and n.resolved_at is null and t.audience = 'manager' and t.timing = 'instant'
                    group by t.label, t.sort order by t.sort) y), '[]');
      v_lines := v_lines || jsonb_build_array(format('الفريق امبارح: سلّم %s، اتأكد %s، رجع %s',
                   (select count(*) from public.team_work_events where kind = 'submit' and (created_at at time zone 'Africa/Cairo')::date = v_y),
                   (select count(*) from public.team_work_items where (confirmed_at at time zone 'Africa/Cairo')::date = v_y),
                   (select count(*) from public.team_work_events where kind in ('return', 'escalated') and (created_at at time zone 'Africa/Cairo')::date = v_y)));
      v_secs := jsonb_build_array(jsonb_build_object('title', 'المتجر', 'link', 'dashboard', 'lines', v_lines)) || v_secs;
    end if;
    if jsonb_array_length(v_secs) > 0 then
      v_out := v_out || jsonb_build_object('user', p.id, 'email', p.email, 'name', coalesce(nullif(btrim(p.full_name), ''), p.email),
                                           'ids', v_ids, 'sections', v_secs);
    end if;
  end loop;
  return v_out;
end $$;
revoke all on function public.notify_digest() from public, anon, authenticated;

-- Saturday 9:00, managers: the team's week
create or replace function public.notify_weekly()
returns jsonb language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_lines jsonb; v_secs jsonb;
begin
  perform app_private.require_system();
  if not exists (select 1 from public.notify_types where code = 'weekly_team' and active and email) then return '[]'; end if;
  select coalesce(jsonb_agg(format('%s: سلّم %s، اتأكد %s، صح من أول مرة %s، رجع %s', x.name, x.s, x.c,
                                   case when x.c > 0 then round(x.f * 100.0 / x.c) || '%' else '—' end, x.r) order by x.s desc), '[]')
    into v_lines
    from (select coalesce(nullif(btrim(p.full_name), ''), p.email) name,
                 (select count(*) from public.team_work_events e where e.actor = p.id and e.kind = 'submit' and e.created_at > now() - interval '7 days') s,
                 (select count(*) from public.team_work_items i where i.assignee = p.id and i.confirmed_at > now() - interval '7 days') c,
                 (select count(*) from public.team_work_items i where i.assignee = p.id and i.confirmed_at > now() - interval '7 days' and i.returns = 0) f,
                 (select count(*) from public.team_work_events e join public.team_work_items i on i.id = e.item_id
                   where i.assignee = p.id and e.kind in ('return', 'escalated') and e.created_at > now() - interval '7 days') r
            from public.profiles p where p.active and p.role <> 'viewer' and app_private.team_can(p.id, 'team_work')) x
   where x.s + x.c + x.r > 0;
  v_secs := jsonb_build_array(jsonb_build_object('title', 'كل موظف آخر 7 أيام', 'link', 'team/reports', 'lines', v_lines));
  select coalesce(jsonb_agg(format('%s: اتكشف %s، اتأكد %s، مفتوح %s', s.name, x.c, x.f, x.o) order by s.sort), '[]') into v_lines
    from (select section_id,
                 count(*) filter (where created_at > now() - interval '7 days') c,
                 count(*) filter (where confirmed_at > now() - interval '7 days') f,
                 count(*) filter (where status not in ('confirmed', 'closed')) o
            from public.team_work_items group by 1) x join public.team_sections s on s.id = x.section_id where x.c + x.f + x.o > 0;
  v_secs := v_secs || jsonb_build_object('title', 'كل قسم', 'link', 'team/reports', 'lines', v_lines);
  return coalesce((select jsonb_agg(jsonb_build_object('user', p.id, 'email', p.email, 'name', coalesce(nullif(btrim(p.full_name), ''), p.email),
                                                       'ids', '[]'::jsonb, 'sections', v_secs))
                     from public.profiles p where p.id in (select * from app_private.notify_managers()) and coalesce(p.email, '') like '%@%'
                       and not exists (select 1 from public.notify_mutes m where m.user_id = p.id and m.code = 'weekly_team')), '[]');
end $$;
revoke all on function public.notify_weekly() from public, anon, authenticated;

-- after every sync: money alerts right away (not waiting for the next tick)
create or replace function public.refresh_movement()
returns integer language plpgsql security definer set search_path = public, app_private as $$
declare v int;
begin
  perform app_private.require_system();
  perform app_private.refresh_noon_stats();
  perform app_private.refresh_order_sku_map();
  perform app_private.refresh_supply_stats();
  v := app_private.refresh_movement();
  perform app_private.team_auto_close_restock();
  perform app_private.team_work_check();
  perform app_private.team_daily();
  perform app_private.notify_business();
  return v;
end $$;

-- =====================================================================
-- the site: the bell and the settings table
-- =====================================================================
create or replace function public.notify_list()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.team_actor(false);
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', n.id, 'code', n.code, 'title', n.title, 'body', n.body, 'link', n.link, 'n', n.n,
                                        'at', n.updated_at, 'seen', n.seen_at is not null, 'open', n.resolved_at is null,
                                        'urgent', t.locked or t.audience = 'manager', 'timing', t.timing)
                     order by (n.resolved_at is null) desc, n.updated_at desc)
      from (select * from public.notifications x where x.user_id = v_me
               and (x.resolved_at is null or x.updated_at > now() - interval '3 days')
             order by x.updated_at desc limit 60) n
      join public.notify_types t on t.code = n.code
     where t.locked or not exists (select 1 from public.notify_mutes m where m.user_id = v_me and m.code = n.code)), '[]');
end $$;
revoke all on function public.notify_list() from public, anon;
grant execute on function public.notify_list() to authenticated;

-- p_ids null = all of mine
create or replace function public.notify_seen(p_ids bigint[] default null)
returns int language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.team_actor(false); v int;
begin
  update public.notifications set seen_at = now()
   where user_id = v_me and seen_at is null and (p_ids is null or id = any (p_ids));
  get diagnostics v = row_count;
  return v;
end $$;
revoke all on function public.notify_seen(bigint[]) from public, anon;
grant execute on function public.notify_seen(bigint[]) to authenticated;

create or replace function public.notify_settings()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.team_actor(false);
begin
  return jsonb_build_object(
    'types', coalesce((select jsonb_agg(to_jsonb(t) || jsonb_build_object(
               'muted', exists (select 1 from public.notify_mutes m where m.user_id = v_me and m.code = t.code)) order by t.sort)
               from public.notify_types t), '[]'),
    'manager', v_me in (select * from app_private.notify_managers()),
    'email', (select email from public.profiles where id = v_me));
end $$;
revoke all on function public.notify_settings() from public, anon;
grant execute on function public.notify_settings() to authenticated;

-- managers: timing, e-mail, on / off, limits
create or replace function public.notify_type_save(p_code text, p_timing text, p_email boolean, p_active boolean, p_params jsonb default null)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.team_actor(true); t public.notify_types; k text;
begin
  if v_me not in (select * from app_private.notify_managers()) then raise exception 'مش معاك صلاحية' using errcode = '42501'; end if;
  select * into t from public.notify_types where code = p_code;
  if not found then raise exception 'نوع إشعار مش معروف' using errcode = 'P0002'; end if;
  if p_timing is not null and p_timing <> all (case when t.code = 'weekly_team' then array['weekly']
                                                     when t.code in ('queue_stale', 'review_stale') then array['twice', 'page']
                                                     else array['instant', 'digest', 'page'] end) then
    raise exception 'التوقيت ده مش متاح للإشعار ده' using errcode = '22023';
  end if;
  if t.locked and p_active is false then raise exception 'الإشعار ده مايتقفلش' using errcode = '22023'; end if;
  if p_params is not null then
    for k in select jsonb_object_keys(p_params) loop
      if not (t.params ? k) or coalesce(p_params->>k, '') !~ '^[0-9]+$' or (p_params->>k)::numeric not between 1 and 1000000 then
        raise exception 'القيمة «%» لازم تكون رقم صحيح', k using errcode = '22023';
      end if;
    end loop;
  end if;
  update public.notify_types
     set timing = coalesce(p_timing, timing),
         email = coalesce(p_email, email), active = coalesce(p_active, active),
         params = case when p_params is null then params else params || (select jsonb_object_agg(k2, (p_params->>k2)::numeric) from jsonb_object_keys(p_params) k2) end
   where code = p_code;
end $$;
revoke all on function public.notify_type_save(text, text, boolean, boolean, jsonb) from public, anon;
grant execute on function public.notify_type_save(text, text, boolean, boolean, jsonb) to authenticated;

-- everyone: mute a kind for myself
create or replace function public.notify_mute(p_code text, p_mute boolean)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.team_actor(false);
begin
  if (select locked from public.notify_types where code = p_code) then raise exception 'الإشعار ده مايتكتمش' using errcode = '22023'; end if;
  if p_mute then
    insert into public.notify_mutes (user_id, code) values (v_me, p_code) on conflict do nothing;
  else
    delete from public.notify_mutes where user_id = v_me and code = p_code;
  end if;
end $$;
revoke all on function public.notify_mute(text, boolean) from public, anon;
grant execute on function public.notify_mute(text, boolean) to authenticated;
