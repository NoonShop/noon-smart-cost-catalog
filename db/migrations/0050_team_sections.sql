-- =====================================================================
-- Noon Smart Cost Catalog — 0050: «مهام الفريق» by product and section (2026-12-08)
--
-- The unit of work is now one product in one work section («بند»), not a whole task:
--   * team_sections      : 11 sections (Noon rejection, content, images, price, Buy Box, restock, liquidation, cost,
--                          new listing, ads, conversion review). Each has a check: the site confirms the fix by
--                          itself (8 sections) or a manager reviews it (ads, conversion).
--   * team_section_members: who works in / supervises which section. A section with no employees listed is open
--                          to everyone allowed to work on tasks (team_work); admins and team managers supervise all.
--   * team_work_items    : one product in one section. queue → todo → doing (hold) → checking («قيد التحقق»)
--                          or review (human) → confirmed, or back to todo with the reason (a new attempt).
--   * team_work_events   : every step, never deleted (attempts, check results, reviews, automatic assignment).
--   * team_assign_rules  : automatic assignment («التوزيع الآلي»): which items, to whom (one person, evenly,
--                          by share, by free capacity, or by count: under N / N or more), with daily / open caps.
-- The nightly check runs inside public.refresh_movement() (after the Noon sync and after the Odoo read):
-- fixed → confirmed; not fixed after the grace period (2 days) → returned with Noon's own reason; returned
-- twice already → goes to the supervisor; can't tell → human review. Once a day it also creates items for the
-- sections where the manager turned that on, and runs the daily rules.
-- The old tasks (team_tasks) stay as they are: they are the «مهام عامة» now.
-- =====================================================================

alter table public.profiles add column team_away boolean not null default false;

create table public.team_sections (
  id          bigint generated always as identity primary key,
  code        text unique,                       -- built-in sections; null for the ones a manager adds
  name        text not null check (length(btrim(name)) between 2 and 60),
  check_kind  text not null check (check_kind in ('listing', 'content', 'images', 'price', 'buybox', 'restock',
                                                  'liquidation', 'cost', 'human')),
  sla_hours   int not null default 16 check (sla_hours between 1 and 400),   -- work hours to finish an item
  active      boolean not null default true,
  auto_create boolean not null default false,    -- the system adds this section's items itself every night
  steps       text[] not null default '{}',      -- a short checklist the employee ticks before «تم التسليم»
  reasons     text[] not null default '{}',      -- ready-made reasons for sending an item back
  sort        int not null default 0
);
insert into public.team_sections (code, name, check_kind, sla_hours, sort) values
  ('rejection',   'رفض نون ومش Live',       'listing',     8,  1),
  ('content',     'تعديل المحتوى',          'content',     16, 2),
  ('images',      'تعديل الصور',            'images',      16, 3),
  ('price',       'تعديل السعر',            'price',       8,  4),
  ('buybox',      'الـ Buy Box',            'buybox',      8,  5),
  ('restock',     'التوريد والتخزين',       'restock',     24, 6),
  ('liquidation', 'التصفية',                'liquidation', 16, 7),
  ('cost',        'التكلفة والبيانات',      'cost',        16, 8),
  ('listing',     'منتج جديد وإعادة إضافة', 'listing',     16, 9),
  ('ads',         'الإعلانات',              'human',       24, 10),
  ('conversion',  'مراجعة التحويل',         'human',       16, 11);
update public.team_sections set steps = case code
    when 'rejection'   then array['قريت سبب الرفض من نون', 'صلّحت البيانات المطلوبة', 'رفعت التعديل على نون']
    when 'content'     then array['العنوان', 'الخصائص الناقصة', 'الوصف والنقاط', 'رفعت التعديل على نون']
    when 'images'      then array['الصورة الرئيسية على خلفية بيضا', 'المقاسات والجودة', 'رفعت الصور على نون']
    when 'price'       then array['السعر الجديد مش أقل من سعر التعادل', 'غيّرت السعر على نون']
    when 'buybox'      then array['شفت سعر المنافس', 'عدّلت السعر أو المخزون']
    when 'restock'     then array['جهّزت الكمية', 'عملت التحويل في Odoo']
    when 'liquidation' then array['السعر الجديد قد سعر التصفية', 'غيّرت السعر على نون أو سحبت المخزون']
    when 'cost'        then array['سجلت التكلفة', 'راجعت الباركود']
    when 'listing'     then array['المنتج متضاف على نون', 'السعر والمخزون متظبطين']
    when 'ads'         then array['الحملة شغالة', 'الميزانية والكلمات متظبطة']
    when 'conversion'  then array['راجعت العنوان والصور', 'راجعت السعر قصاد المنافسين', 'راجعت التقييمات']
  end,
  reasons = case code
    when 'price'       then array['السعر أقل من سعر التعادل', 'السعر ماتغيرش على نون', 'السعر مش قد المطلوب']
    when 'content'     then array['خاصية لسه ناقصة', 'الخاصية قيمتها غلط', 'العنوان مش مظبوط']
    when 'images'      then array['الصور ناقصة', 'الصورة الرئيسية مش مقبولة', 'الجودة ضعيفة']
    when 'ads'         then array['الحملة مش شغالة', 'الميزانية غلط', 'الكلمات مش مناسبة']
    when 'conversion'  then array['العنوان محتاج تعديل', 'الصور محتاجة تعديل', 'السعر أعلى من المنافسين']
    else array['المشكلة لسه موجودة على نون', 'التعديل مش كامل']
  end;

create table public.team_section_members (
  section_id bigint not null references public.team_sections (id) on delete cascade,
  user_id    uuid not null references public.profiles (id) on delete cascade,
  role       text not null check (role in ('supervisor', 'employee')),
  primary key (section_id, user_id)
);

create table public.team_work_batches (
  id         bigint generated always as identity primary key,
  section_id bigint not null references public.team_sections (id),
  note       text check (length(note) <= 2000),
  source     text,                                -- the list it was sent from
  created_by uuid references public.profiles (id),  -- null = the system
  created_at timestamptz not null default now()
);

create table public.team_assign_rules (
  id           bigint generated always as identity primary key,
  name         text not null check (length(btrim(name)) between 2 and 80),
  section_id   bigint references public.team_sections (id) on delete cascade,   -- null = any section
  trigger      text not null default 'instant' check (trigger in ('instant', 'daily')),
  filters      jsonb not null default '{}',     -- {stag:[..], text, min_value, brand}
  mode         text not null default 'single' check (mode in ('single', 'even', 'ratio', 'capacity', 'threshold')),
  targets      jsonb not null default '[]',     -- [{user, share}]
  threshold    int check (threshold between 1 and 100000),
  over_targets jsonb not null default '[]',     -- threshold mode: who gets them when there are «threshold» or more
  daily_cap    int check (daily_cap between 1 and 10000),   -- most items a person gets per day
  open_cap     int check (open_cap between 1 and 10000),    -- most open items a person may carry
  sort         int not null default 0,
  active       boolean not null default true,
  created_by   uuid references public.profiles (id),
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);

create table public.team_work_items (
  id           bigint generated always as identity primary key,
  batch_id     bigint references public.team_work_batches (id),
  section_id   bigint not null references public.team_sections (id),
  product_id   bigint not null references public.products (id),
  sku          text not null,
  reason       text check (length(reason) <= 1000),
  target       jsonb not null default '{}',      -- {price, qty, note}
  before       jsonb not null default '{}',      -- the product when it was sent (price, margin, live, Noon's reasons …)
  status       text not null default 'queue'
               check (status in ('queue', 'todo', 'doing', 'hold', 'checking', 'review', 'confirmed', 'closed')),
  assignee     uuid references public.profiles (id),
  rule_id      bigint references public.team_assign_rules (id) on delete set null,
  urgent       boolean not null default false,
  due_at       timestamptz,
  attempt      int not null default 1,
  returns      int not null default 0,
  returned     boolean not null default false,  -- the current attempt came back from a check / review
  escalated    boolean not null default false,  -- came back a third time: the supervisor decides
  result       text,                            -- the last check / review result, as written to the employee
  hold_reason  text,
  hold_prev    text,
  hold_at      timestamptz,
  held_ms      bigint not null default 0,       -- held in the current attempt (work hours)
  cycle_start  timestamptz,                     -- the current attempt started (assigned / returned)
  assigned_at  timestamptz,
  started_at   timestamptz,
  submitted_at timestamptz,
  checked_at   timestamptz,
  confirmed_at timestamptz,
  closed_at    timestamptz,
  quality      smallint check (quality between 1 and 5),
  created_by   uuid references public.profiles (id),
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);
create unique index team_work_items_open_uq on public.team_work_items (section_id, product_id)
  where status not in ('confirmed', 'closed');
create index team_work_items_assignee_idx on public.team_work_items (assignee) where status not in ('confirmed', 'closed');
create index team_work_items_status_idx on public.team_work_items (status);
create index team_work_items_product_idx on public.team_work_items (product_id);
create index team_work_items_done_idx on public.team_work_items (confirmed_at);

create table public.team_work_events (
  id         bigint generated always as identity primary key,
  item_id    bigint not null references public.team_work_items (id) on delete cascade,
  actor      uuid references public.profiles (id),    -- null = the system
  kind       text not null,
  body       text,
  to_user    uuid references public.profiles (id),
  attempt    int,
  data       jsonb,
  created_at timestamptz not null default now()
);
create index team_work_events_item_idx on public.team_work_events (item_id);
create index team_work_events_at_idx on public.team_work_events (created_at);

do $$
declare t text;
begin
  foreach t in array array['team_sections', 'team_section_members', 'team_work_batches', 'team_assign_rules',
                           'team_work_items', 'team_work_events'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
    execute format('create policy members_read on public.%I for select to authenticated '
                   'using ((select app_private.is_active_member()))', t);
  end loop;
end $$;

insert into public.app_settings (key, value) values ('team_items', '{"grace_days": 2, "self_take": true, "buybox_days": 3}')
  on conflict (key) do nothing;

-- =====================================================================
-- helpers
-- =====================================================================
create or replace function app_private.team_opts()
returns jsonb language sql stable security definer set search_path = public as $$
  select '{"grace_days": 2, "self_take": true, "buybox_days": 3}'::jsonb || coalesce((select value from public.app_settings where key = 'team_items'), '{}')
$$;
revoke all on function app_private.team_opts() from public, anon, authenticated;

-- work time between two moments: Saturday–Thursday, 9:00–17:00 Cairo
create or replace function app_private.work_ms(p_from timestamptz, p_to timestamptz)
returns bigint language sql stable set search_path = '' as $$
  select coalesce(sum(greatest(0, extract(epoch from
           least(p_to, (x.d + time '17:00') at time zone 'Africa/Cairo')
           - greatest(p_from, (x.d + time '09:00') at time zone 'Africa/Cairo')))) * 1000, 0)::bigint
    from generate_series((p_from at time zone 'Africa/Cairo')::date, (p_to at time zone 'Africa/Cairo')::date, interval '1 day') g(d0)
   cross join lateral (select g.d0::date as d) x
   where p_from is not null and p_to > p_from and extract(dow from x.d) <> 5
$$;

create or replace function app_private.team_is_manager(p uuid)
returns boolean language sql stable security definer set search_path = public, app_private as $$
  select app_private.team_can(p, 'team_manage')
$$;
revoke all on function app_private.team_is_manager(uuid) from public, anon, authenticated;

create or replace function app_private.team_supervises(p uuid, p_section bigint)
returns boolean language sql stable security definer set search_path = public, app_private as $$
  select app_private.team_is_manager(p)
      or (exists (select 1 from public.team_section_members m where m.user_id = p and m.section_id = p_section and m.role = 'supervisor')
          and exists (select 1 from public.profiles x where x.id = p and x.active and x.role in ('admin', 'editor')))
$$;
revoke all on function app_private.team_supervises(uuid, bigint) from public, anon, authenticated;

-- may work on this section's items (be assigned, take from its queue)
create or replace function app_private.team_works_in(p uuid, p_section bigint)
returns boolean language sql stable security definer set search_path = public, app_private as $$
  select app_private.team_can(p, 'team_work')
     and (exists (select 1 from public.team_section_members m where m.user_id = p and m.section_id = p_section)
          or not exists (select 1 from public.team_section_members m where m.section_id = p_section and m.role = 'employee'))
$$;
revoke all on function app_private.team_works_in(uuid, bigint) from public, anon, authenticated;

-- the product as it is now (kept on the item when it is sent, so the reviewer sees before / after)
create or replace function app_private.team_snapshot(p_product_id bigint)
returns jsonb language sql stable security definer set search_path = public, app_private as $$
  select jsonb_strip_nulls(jsonb_build_object(
           'price', pp.current_price, 'margin', round(pp.margin_now * 100, 1), 'profit', round(pp.profit_now, 2),
           'cost', round(p.final_cost, 2), 'live', n.live, 'issues', app_private.noon_issue_text(n.issues, n.content),
           'buy_box', bb.buy_box_pct, 'stock', coalesce(n.net_stock, o.stock_fbn_net), 'stag', m.stag_status,
           'units_30', m.units_30,
           'value', round(greatest(coalesce(n.net_stock, o.stock_fbn_net, 0), 0) * coalesce(p.final_cost, 0), 2),
           'at', now()))
    from public.products p
    left join public.product_prices pp on pp.product_id = p.id
    left join public.product_movement m on m.product_id = p.id
    left join public.noon_offers o on o.sku = p.sku
    left join lateral (select * from public.noon_listing_status x where upper(x.sku) = upper(p.sku)
                        order by x.checked_at desc nulls last limit 1) n on true
    left join lateral (select s.buy_box_pct from public.noon_daily_sales s where s.sku = p.sku and s.buy_box_pct is not null
                        order by s.day desc limit 1) bb on true
   where p.id = p_product_id
$$;
revoke all on function app_private.team_snapshot(bigint) from public, anon, authenticated;

create or replace function app_private.team_event(p_item public.team_work_items, p_actor uuid, p_kind text, p_body text,
                                                  p_to uuid default null, p_data jsonb default null)
returns void language sql volatile security definer set search_path = public as $$
  insert into public.team_work_events (item_id, actor, kind, body, to_user, attempt, data)
  values (p_item.id, p_actor, p_kind, left(p_body, 2000), p_to, p_item.attempt, p_data)
$$;
revoke all on function app_private.team_event(public.team_work_items, uuid, text, text, uuid, jsonb) from public, anon, authenticated;

-- one new item; null when the product is already open in that section
create or replace function app_private.team_add_item(p_section bigint, p_product bigint, p_reason text, p_target jsonb,
                                                     p_batch bigint, p_by uuid, p_to uuid, p_urgent boolean, p_due timestamptz)
returns bigint language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_id bigint; i public.team_work_items;
begin
  insert into public.team_work_items (batch_id, section_id, product_id, sku, reason, target, before, status, assignee,
                                      assigned_at, cycle_start, urgent, due_at, created_by)
  select p_batch, p_section, p.id, p.sku, left(nullif(btrim(p_reason), ''), 1000), coalesce(p_target, '{}'),
         coalesce(app_private.team_snapshot(p.id), '{}'), case when p_to is null then 'queue' else 'todo' end, p_to,
         case when p_to is not null then now() end, case when p_to is not null then now() end,
         coalesce(p_urgent, false), p_due, p_by
    from public.products p where p.id = p_product
  on conflict (section_id, product_id) where status not in ('confirmed', 'closed') do nothing
  returning id into v_id;
  if v_id is not null then
    select * into i from public.team_work_items where id = v_id;
    perform app_private.team_event(i, p_by, 'created', i.reason, p_to);
  end if;
  return v_id;
end $$;
revoke all on function app_private.team_add_item(bigint, bigint, text, jsonb, bigint, uuid, uuid, boolean, timestamptz) from public, anon, authenticated;

-- =====================================================================
-- automatic assignment
-- =====================================================================
-- Assigns queue items by the active rules (top to bottom, first rule that matches wins).
-- p_ids: only these items (null = the whole queue); p_trigger 'instant' runs the instant rules, 'daily' runs all;
-- p_rule: only this rule (the «جرّب» button), p_dry: only say what would happen.
create or replace function app_private.team_apply_rules(p_ids bigint[], p_trigger text, p_dry boolean default false,
                                                        p_rule bigint default null)
returns table (item_id bigint, user_id uuid, rule_id bigint)
language plpgsql volatile security definer set search_path = public, app_private as $$
declare r public.team_assign_rules; v_open jsonb; v_today jsonb; v_given jsonb; v_targets jsonb; v_items bigint[];
        v_it bigint; v_pick uuid; v_best numeric; v_score numeric; t jsonb; u uuid; v_share numeric; v_cap int;
        v_day_start timestamptz := ((now() at time zone 'Africa/Cairo')::date + time '00:00') at time zone 'Africa/Cairo';
begin
  create temp table if not exists _team_assign (item_id bigint primary key, user_id uuid, rule_id bigint) on commit drop;
  truncate _team_assign;
  select coalesce(jsonb_object_agg(a, n), '{}') into v_open
    from (select assignee::text a, count(*) n from public.team_work_items
           where assignee is not null and status in ('todo', 'doing', 'hold') group by 1) x;
  select coalesce(jsonb_object_agg(a, n), '{}') into v_today
    from (select assignee::text a, count(*) n from public.team_work_items
           where assignee is not null and assigned_at >= v_day_start group by 1) x;

  for r in select * from public.team_assign_rules x
            where (p_rule is not null and x.id = p_rule)
               or (p_rule is null and x.active and (p_trigger = 'daily' or x.trigger = 'instant'))
            order by x.sort, x.id loop
    v_items := array(
      select i.id from public.team_work_items i
        left join public.product_movement m on m.product_id = i.product_id
        left join public.noon_offers o on o.sku = i.sku
       where i.status = 'queue' and i.assignee is null
         and (p_ids is null or i.id = any (p_ids))
         and not exists (select 1 from _team_assign a where a.item_id = i.id)
         and (r.section_id is null or i.section_id = r.section_id)
         and (jsonb_typeof(r.filters->'stag') is distinct from 'array' or jsonb_array_length(r.filters->'stag') = 0
              or m.stag_status in (select jsonb_array_elements_text(r.filters->'stag')))
         and (coalesce(btrim(r.filters->>'text'), '') = '' or i.reason ilike '%' || btrim(r.filters->>'text') || '%')
         and (coalesce(btrim(r.filters->>'brand'), '') = '' or o.brand ilike '%' || btrim(r.filters->>'brand') || '%')
         and (coalesce(r.filters->>'min_value', '') !~ '^[0-9.]+$'
              or coalesce((i.before->>'value')::numeric, 0) >= (r.filters->>'min_value')::numeric)
       order by i.urgent desc, coalesce((i.before->>'value')::numeric, 0) desc, i.id);
    continue when coalesce(array_length(v_items, 1), 0) = 0;
    v_targets := case when r.mode = 'threshold' and r.threshold is not null and array_length(v_items, 1) >= r.threshold
                      then r.over_targets else r.targets end;
    if r.mode = 'single' then v_targets := coalesce(jsonb_build_array(v_targets->0), '[]'); end if;
    v_given := '{}';
    foreach v_it in array v_items loop
      v_pick := null; v_best := null;
      for t in select * from jsonb_array_elements(coalesce(v_targets, '[]')) loop
        begin u := (t->>'user')::uuid; exception when others then continue; end;
        continue when u is null;
        continue when not exists (select 1 from public.profiles x where x.id = u and x.active and not x.team_away);
        continue when not app_private.team_works_in(u, (select section_id from public.team_work_items where id = v_it));
        continue when r.open_cap is not null and coalesce((v_open->>u::text)::int, 0) >= r.open_cap;
        continue when r.daily_cap is not null and coalesce((v_today->>u::text)::int, 0) >= r.daily_cap;
        if r.mode = 'capacity' then
          select team_capacity into v_cap from public.profiles where id = u;
          continue when coalesce((v_open->>u::text)::int, 0) >= v_cap;
          v_score := coalesce((v_open->>u::text)::numeric, 0) / v_cap;   -- the emptiest goes first
        else
          v_share := case when r.mode = 'ratio' or r.mode = 'threshold'
                          then greatest(coalesce(nullif(t->>'share', '')::numeric, 1), 0.01) else 1 end;
          v_score := (coalesce((v_given->>u::text)::numeric, 0) + 1) / v_share;
        end if;
        if v_best is null or v_score < v_best then v_best := v_score; v_pick := u; end if;
      end loop;
      continue when v_pick is null;
      insert into _team_assign values (v_it, v_pick, r.id);
      v_open  := jsonb_set(v_open,  array[v_pick::text], to_jsonb(coalesce((v_open->>v_pick::text)::int, 0) + 1));
      v_today := jsonb_set(v_today, array[v_pick::text], to_jsonb(coalesce((v_today->>v_pick::text)::int, 0) + 1));
      v_given := jsonb_set(v_given, array[v_pick::text], to_jsonb(coalesce((v_given->>v_pick::text)::int, 0) + 1));
    end loop;
  end loop;

  if not p_dry then
    with u as (
      update public.team_work_items i set assignee = a.user_id, status = 'todo', assigned_at = now(), cycle_start = now(),
                                          held_ms = 0, rule_id = a.rule_id, updated_at = now()
        from _team_assign a where i.id = a.item_id and i.status = 'queue'
      returning i.id, i.attempt, a.user_id, a.rule_id)
    insert into public.team_work_events (item_id, actor, kind, body, to_user, attempt, data)
    select u.id, null, 'auto_assign', (select name from public.team_assign_rules where id = u.rule_id), u.user_id, u.attempt,
           jsonb_build_object('rule', u.rule_id)
      from u;
  end if;
  return query select a.item_id, a.user_id, a.rule_id from _team_assign a;
end $$;
revoke all on function app_private.team_apply_rules(bigint[], text, boolean, bigint) from public, anon, authenticated;

-- =====================================================================
-- the check: is the problem the item was sent for gone?
-- =====================================================================
create or replace function app_private.team_check_item(i public.team_work_items, out ok boolean, out fresh boolean,
                                                       out msg text, out spawn text)
language plpgsql stable security definer set search_path = public, app_private as $$
declare v_kind text; n public.noon_listing_status; p public.products; v_sync timestamptz; v_probs text[]; v_other text[];
        v_price numeric; v_margin numeric; v_goal numeric; v_t numeric; v_bb numeric; v_day date; v_need numeric; v_got numeric;
        v_stock int;
begin
  select check_kind into v_kind from public.team_sections where id = i.section_id;
  select * into p from public.products where id = i.product_id;
  select max(finished_at) into v_sync from public.noon_sync_runs where finished_at is not null and error is null;
  ok := false; fresh := coalesce(v_sync > i.submitted_at, false);

  if v_kind in ('listing', 'content', 'images') then
    select * into n from public.noon_listing_status x where upper(x.sku) = upper(p.sku) order by x.checked_at desc nulls last limit 1;
    fresh := coalesce(n.checked_at > i.submitted_at, false);
    v_probs := array(select jsonb_array_elements_text(case when jsonb_typeof(n.content->'problems') = 'array'
                                                           then n.content->'problems' else '[]' end));
    if v_kind = 'listing' then
      ok := coalesce(n.live, false) and (jsonb_typeof(n.issues) is distinct from 'array' or jsonb_array_length(n.issues) = 0);
      msg := case when ok then 'المنتج بقى Live ومفيش أسباب رفض من نون'
                  else coalesce(app_private.noon_issue_text(n.issues, n.content), 'المنتج لسه مش Live على نون') end;
    else
      v_other := array(select x from unnest(v_probs) x where (x like 'صورة%') = (v_kind = 'content'));
      v_probs := array(select x from unnest(v_probs) x where (x like 'صورة%') = (v_kind = 'images'));
      ok := coalesce(n.live, false) or cardinality(v_probs) = 0;
      msg := case when ok then case v_kind when 'content' then 'أخطاء المحتوى اختفت من فحص نون' else 'مشاكل الصور اختفت من فحص نون' end
                  else array_to_string(v_probs[1:8], ' | ') end;
      if ok and not coalesce(n.live, false) and cardinality(v_other) > 0 then
        spawn := case v_kind when 'content' then 'images' else 'content' end;
      end if;
    end if;

  elsif v_kind in ('price', 'liquidation') then
    select current_price, margin_now into v_price, v_margin from public.product_prices where product_id = i.product_id;
    v_t := nullif(regexp_replace(coalesce(i.target->>'price', ''), '[^0-9.]', '', 'g'), '')::numeric;
    if v_kind = 'price' then
      select target_pct / 100 into v_goal from public.pricing_settings where id = 1;
      ok := v_price is not null
            and (v_price is distinct from nullif(i.before->>'price', '')::numeric)
            and ((v_t is not null and abs(v_price - v_t) <= 0.05) or coalesce(v_margin, -1) >= coalesce(v_goal, 0) - 0.0005);
      msg := case when v_price is null then 'مفيش سعر لنون على المنتج'
                  when v_price is not distinct from nullif(i.before->>'price', '')::numeric
                    then format('السعر على نون ماتغيرش (لسه %s)', v_price)
                  when ok then format('السعر على نون بقى %s والربح %s%%', v_price, round(v_margin * 100, 1))
                  else format('السعر على نون %s والربح %s%% (الهدف %s%%%s)', v_price, round(coalesce(v_margin, 0) * 100, 1),
                              round(coalesce(v_goal, 0) * 100), case when v_t is not null then format(' أو السعر %s', v_t) else '' end) end;
    else
      select coalesce(x.net_stock, o.stock_fbn_net) into v_stock
        from public.products pr left join public.noon_offers o on o.sku = pr.sku
        left join lateral (select * from public.noon_listing_status y where upper(y.sku) = upper(pr.sku)
                            order by y.checked_at desc nulls last limit 1) x on true
       where pr.id = i.product_id;
      ok := coalesce(v_stock, 1) <= 0 or (v_t is not null and v_price is not null and v_price <= v_t + 0.05);
      msg := case when coalesce(v_stock, 1) <= 0 then 'المخزون اتسحب من نون'
                  when ok then format('السعر نزل لـ %s', v_price)
                  else format('السعر على نون لسه %s%s', coalesce(v_price::text, '—'),
                              case when v_t is not null then format(' (سعر التصفية %s)', v_t) else '' end) end;
    end if;

  elsif v_kind = 'buybox' then
    select s.buy_box_pct, s.day into v_bb, v_day from public.noon_daily_sales s
     where s.sku = p.sku and s.buy_box_pct is not null order by s.day desc limit 1;
    fresh := coalesce(v_day >= (i.submitted_at at time zone 'Africa/Cairo')::date, false);
    ok := fresh and v_bb >= 100;
    msg := case when v_bb is null then 'مفيش رقم Buy Box من نون'
                when ok then 'رجع الـ Buy Box 100%'
                else format('الـ Buy Box %s%% (يوم %s)', round(v_bb), v_day) end;

  elsif v_kind = 'restock' then
    fresh := true;
    v_need := nullif(regexp_replace(coalesce(i.target->>'qty', ''), '[^0-9.]', '', 'g'), '')::numeric * greatest(coalesce(p.quantity, 1), 1);
    if v_need is null or nullif(btrim(p.barcode), '') is null then
      fresh := false;   -- nothing to measure: goes to a person
      msg := 'مفيش كمية أو باركود يتقاس عليهم';
    else
      select coalesce(sum(x.qty), 0) into v_got from public.odoo_noon_transfers x
       where x.direction = 'in' and btrim(x.barcode) = btrim(p.barcode) and x.done_at >= i.created_at;
      ok := v_got >= v_need;
      msg := format('وصل مستودع نون %s من %s قطعة', round(v_got), round(v_need));
    end if;

  elsif v_kind = 'cost' then
    fresh := true;
    ok := p.final_cost is not null and p.match_status = 'matched';
    msg := case when ok then format('التكلفة اتسجلت (%s) والمنتج اتطابق', round(p.final_cost, 2))
                when p.final_cost is null then 'المنتج لسه من غير تكلفة'
                else format('حالة التكلفة: %s', p.match_status) end;
  end if;
end $$;
revoke all on function app_private.team_check_item(public.team_work_items) from public, anon, authenticated;

-- back to the employee with the reason; the third time it goes to the supervisor instead (system checks only)
create or replace function app_private.team_return(p_id bigint, p_reason text, p_actor uuid, p_to uuid default null)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare i public.team_work_items;
begin
  select * into i from public.team_work_items where id = p_id;
  if p_actor is null and i.returns >= 2 then
    update public.team_work_items set status = 'review', escalated = true, result = left(p_reason, 1000), checked_at = now(),
                                      updated_at = now() where id = p_id returning * into i;
    perform app_private.team_event(i, null, 'escalated', p_reason);
    return;
  end if;
  update public.team_work_items
     set status = case when coalesce(p_to, assignee) is null then 'queue' else 'todo' end,
         assignee = coalesce(p_to, assignee), returned = true, escalated = false, returns = returns + 1, attempt = attempt + 1,
         result = left(p_reason, 1000), checked_at = now(), cycle_start = now(), held_ms = 0, started_at = null,
         assigned_at = case when p_to is not null and p_to is distinct from assignee then now() else assigned_at end,
         updated_at = now()
   where id = p_id returning * into i;
  perform app_private.team_event(i, p_actor, 'return', p_reason, i.assignee);
end $$;
revoke all on function app_private.team_return(bigint, text, uuid, uuid) from public, anon, authenticated;

create or replace function app_private.team_confirm(p_id bigint, p_msg text, p_actor uuid, p_quality smallint default null)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare i public.team_work_items;
begin
  update public.team_work_items set status = 'confirmed', confirmed_at = now(), checked_at = now(), result = left(p_msg, 1000),
                                    escalated = false, quality = coalesce(p_quality, quality), updated_at = now()
   where id = p_id returning * into i;
  perform app_private.team_event(i, p_actor, case when p_actor is null then 'confirmed' else 'approve' end, p_msg, null,
                                 case when p_quality is not null then jsonb_build_object('quality', p_quality) end);
end $$;
revoke all on function app_private.team_confirm(bigint, text, uuid, smallint) from public, anon, authenticated;

-- items sent for a check: confirm, wait, return or hand to a person
create or replace function app_private.team_work_check()
returns jsonb language plpgsql volatile security definer set search_path = public, app_private as $$
declare i public.team_work_items; c record; o jsonb := app_private.team_opts(); v_kind text; v_new bigint;
        v_grace interval := make_interval(days => coalesce((o->>'grace_days')::int, 2));
        v_bbdays interval := make_interval(days => coalesce((o->>'buybox_days')::int, 3));
        n_ok int := 0; n_back int := 0; n_human int := 0;
begin
  for i in select * from public.team_work_items where status = 'checking' order by id for update skip locked loop
    select check_kind into v_kind from public.team_sections where id = i.section_id;
    c := app_private.team_check_item(i);
    if c.ok then
      perform app_private.team_confirm(i.id, c.msg, null);
      n_ok := n_ok + 1;
      if c.spawn is not null then   -- fixed, but Noon now shows another kind of problem: a new item there
        v_new := app_private.team_add_item((select id from public.team_sections where code = c.spawn and active), i.product_id,
                                           'ظهرت بعد ما «' || (select name from public.team_sections where id = i.section_id) || '» اتأكد',
                                           '{}', null, null, null, i.urgent, null);
        if v_new is not null then perform app_private.team_apply_rules(array[v_new], 'instant'); end if;
      end if;
    elsif v_kind = 'buybox' and now() - i.submitted_at >= v_bbdays then
      update public.team_work_items set status = 'review', result = c.msg, checked_at = now(), updated_at = now()
       where id = i.id returning * into i;
      perform app_private.team_event(i, null, 'to_review', 'الـ Buy Box مارجعش 100% في ' || extract(day from v_bbdays) || ' أيام: ' || c.msg);
      n_human := n_human + 1;
    elsif c.fresh and now() - i.submitted_at >= v_grace then
      perform app_private.team_return(i.id, c.msg, null);
      n_back := n_back + 1;
    elsif (not c.fresh and now() - i.submitted_at >= v_grace + interval '5 days')
          or (v_kind = 'restock' and not c.fresh) then
      update public.team_work_items set status = 'review', result = c.msg, checked_at = now(), updated_at = now()
       where id = i.id returning * into i;
      perform app_private.team_event(i, null, 'to_review', 'الموقع مقدرش يتأكد لوحده: ' || coalesce(c.msg, ''));
      n_human := n_human + 1;
    elsif c.msg is distinct from i.result then
      update public.team_work_items set result = c.msg, checked_at = now() where id = i.id;
    end if;
  end loop;
  return jsonb_build_object('confirmed', n_ok, 'returned', n_back, 'to_review', n_human);
end $$;
revoke all on function app_private.team_work_check() from public, anon, authenticated;

-- the sections the manager turned «auto_create» on: new problems become queue items (at most 200 per section a night)
create or replace function app_private.team_auto_create()
returns int language plpgsql volatile security definer set search_path = public, app_private as $$
declare s public.team_sections; r record; v_batch bigint; v_id bigint; v_n int := 0; v_ids bigint[] := '{}';
begin
  for s in select * from public.team_sections where active and auto_create and code is not null loop
    v_batch := null;
    for r in
      select x.pid, x.reason, x.target from (
        select p.id pid, app_private.noon_issue_text(n.issues, n.content) reason, '{}'::jsonb target
          from public.noon_listing_status n join public.products p on upper(p.sku) = upper(n.sku)
         where s.code = 'rejection' and n.live = false and coalesce(n.net_stock, 0) > 0
           and app_private.noon_issue_text(n.issues, n.content) is not null
        union all
        select p.id, (select string_agg(e, ' | ') from jsonb_array_elements_text(n.content->'problems') e
                       where (e like 'صورة%') = (s.code = 'images')), '{}'
          from public.noon_listing_status n join public.products p on upper(p.sku) = upper(n.sku)
         where s.code in ('content', 'images') and n.live = false and jsonb_typeof(n.content->'problems') = 'array'
           and exists (select 1 from jsonb_array_elements_text(n.content->'problems') e
                        where (e like 'صورة%') = (s.code = 'images') and e not like 'تعذر%')
        union all
        select pp.product_id, format('بيخسر %s ريال في القطعة على سعر %s', round(abs(pp.profit_now), 2), pp.current_price),
               jsonb_build_object('price', pp.display_price)
          from public.product_prices pp join public.products p on p.id = pp.product_id
          join public.noon_offers o on o.sku = p.sku and o.listed and coalesce(o.is_active, true)
         where s.code = 'price' and pp.profit_now < 0
        union all
        select p.id, format('الـ Buy Box %s%%', round(bb.buy_box_pct)), '{}'
          from public.products p join public.noon_offers o on o.sku = p.sku and o.listed
          join lateral (select x.buy_box_pct, x.day from public.noon_daily_sales x where x.sku = p.sku and x.buy_box_pct is not null
                         order by x.day desc limit 1) bb on true
         where s.code = 'buybox' and bb.buy_box_pct < 100 and bb.day >= current_date - 3
        union all
        select p.id, 'من غير تكلفة', '{}'
          from public.products p join public.noon_offers o on o.sku = p.sku and o.listed
         where s.code = 'cost' and p.final_cost is null
      ) x
      where not exists (select 1 from public.team_work_items w where w.section_id = s.id and w.product_id = x.pid
                          and w.status not in ('confirmed', 'closed'))
      limit 200
    loop
      if v_batch is null then
        insert into public.team_work_batches (section_id, note, source) values (s.id, 'اتعملت لوحدها من فحص الليل', 'auto')
        returning id into v_batch;
      end if;
      v_id := app_private.team_add_item(s.id, r.pid, r.reason, r.target, v_batch, null, null, false, null);
      if v_id is not null then v_n := v_n + 1; v_ids := v_ids || v_id; end if;
    end loop;
  end loop;
  return v_n;
end $$;
revoke all on function app_private.team_auto_create() from public, anon, authenticated;

-- once a day (the first refresh after midnight Cairo): create items, then run the daily rules
create or replace function app_private.team_daily(p_force boolean default false)
returns jsonb language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_today date := (now() at time zone 'Africa/Cairo')::date; v_created int; v_assigned int;
begin
  if not p_force and coalesce((select value #>> '{}' from public.app_settings where key = 'team_daily_last'), '') = v_today::text then
    return null;
  end if;
  insert into public.app_settings (key, value) values ('team_daily_last', to_jsonb(v_today::text))
  on conflict (key) do update set value = excluded.value, updated_at = now();
  v_created := app_private.team_auto_create();
  select count(*) into v_assigned from app_private.team_apply_rules(null, 'daily');
  return jsonb_build_object('created', v_created, 'assigned', v_assigned);
end $$;
revoke all on function app_private.team_daily(boolean) from public, anon, authenticated;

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
  return v;
end $$;

-- =====================================================================
-- reads
-- =====================================================================
-- sections, who is in each, the team, the settings, and what I may do
create or replace function public.team_sections_info()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.team_actor(false);
begin
  return jsonb_build_object(
    'sections', coalesce((select jsonb_agg(to_jsonb(s) || jsonb_build_object(
        'members', coalesce((select jsonb_agg(jsonb_build_object('user', m.user_id, 'role', m.role))
                               from public.team_section_members m where m.section_id = s.id), '[]'),
        'open', (select count(*) from public.team_work_items i where i.section_id = s.id and i.status not in ('confirmed', 'closed')),
        'queue', (select count(*) from public.team_work_items i where i.section_id = s.id and i.status = 'queue'))
        order by s.sort, s.id) from public.team_sections s), '[]'),
    'team', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', coalesce(nullif(btrim(p.full_name), ''), p.email),
                                                         'away', p.team_away, 'capacity', p.team_capacity,
                                                         'can_work', app_private.team_can(p.id, 'team_work'),
                                                         'manager', app_private.team_can(p.id, 'team_manage'))
                                      order by coalesce(nullif(btrim(p.full_name), ''), p.email))
                        from public.profiles p where p.active and p.role <> 'viewer'), '[]'),
    'opts', app_private.team_opts(),
    'me', jsonb_build_object(
      'manager', app_private.team_is_manager(v_me),
      'viewer', (select role = 'viewer' from public.profiles where id = v_me),
      'send', app_private.team_can(v_me, 'team_send'),
      'supervises', coalesce((select jsonb_agg(s.id) from public.team_sections s where app_private.team_supervises(v_me, s.id)), '[]'),
      'works_in', coalesce((select jsonb_agg(s.id) from public.team_sections s where s.active and app_private.team_works_in(v_me, s.id)), '[]')));
end $$;
revoke all on function public.team_sections_info() from public, anon;
grant execute on function public.team_sections_info() to authenticated;

create or replace function app_private.team_item_row(i public.team_work_items)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('id', i.id, 'batch_id', i.batch_id, 'section_id', i.section_id, 'product_id', i.product_id,
           'sku', i.sku, 'product_name', p.product_name, 'partner_sku', p.partner_sku, 'reason', i.reason, 'target', i.target,
           'before', i.before, 'status', i.status, 'assignee', i.assignee, 'rule_id', i.rule_id, 'urgent', i.urgent,
           'due_at', i.due_at, 'attempt', i.attempt, 'returns', i.returns, 'returned', i.returned, 'escalated', i.escalated,
           'result', i.result, 'hold_reason', i.hold_reason, 'hold_at', i.hold_at, 'held_ms', i.held_ms,
           'cycle_start', i.cycle_start, 'assigned_at', i.assigned_at, 'started_at', i.started_at,
           'submitted_at', i.submitted_at, 'checked_at', i.checked_at, 'confirmed_at', i.confirmed_at,
           'closed_at', i.closed_at, 'quality', i.quality, 'created_by', i.created_by, 'created_at', i.created_at,
           'note', b.note, 'section_name', (select s.name from public.team_sections s where s.id = i.section_id))
    from public.products p left join public.team_work_batches b on b.id = i.batch_id
   where p.id = i.product_id
$$;
revoke all on function app_private.team_item_row(public.team_work_items) from public, anon, authenticated;

-- what I may see: managers and followers everything; supervisors their sections; employees theirs + their sections' queues
create or replace function public.team_items_list(p_days int default 14)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.team_actor(false); v_all boolean; v_sup bigint[]; v_work bigint[];
begin
  v_all := app_private.team_is_manager(v_me) or (select role = 'viewer' from public.profiles where id = v_me);
  v_sup := array(select s.id from public.team_sections s where app_private.team_supervises(v_me, s.id));
  v_work := array(select s.id from public.team_sections s where app_private.team_works_in(v_me, s.id));
  return coalesce((
    select jsonb_agg(app_private.team_item_row(i) order by i.urgent desc, i.created_at desc)
      from public.team_work_items i
     where (i.status not in ('confirmed', 'closed')
            or coalesce(i.confirmed_at, i.closed_at) > now() - make_interval(days => greatest(1, least(coalesce(p_days, 14), 120))))
       and (v_all or i.assignee = v_me or i.section_id = any (v_sup) or (i.status = 'queue' and i.section_id = any (v_work)))
  ), '[]');
end $$;
revoke all on function public.team_items_list(int) from public, anon;
grant execute on function public.team_items_list(int) to authenticated;

create or replace function public.team_item_detail(p_id bigint)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare i public.team_work_items;
begin
  perform app_private.team_actor(false);
  select * into i from public.team_work_items where id = p_id;
  if not found then raise exception 'البند مش موجود' using errcode = 'P0002'; end if;
  return app_private.team_item_row(i) || jsonb_build_object(
    'now', app_private.team_snapshot(i.product_id),
    'events', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'actor', e.actor, 'kind', e.kind, 'body', e.body,
                                                            'to_user', e.to_user, 'attempt', e.attempt, 'data', e.data,
                                                            'created_at', e.created_at) order by e.id)
                          from public.team_work_events e where e.item_id = i.id), '[]'));
end $$;
revoke all on function public.team_item_detail(bigint) from public, anon;
grant execute on function public.team_item_detail(bigint) to authenticated;

-- the product page: every item ever made on this product
create or replace function public.team_items_for_sku(p_sku text)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
begin
  perform app_private.team_actor(false);
  return coalesce((
    select jsonb_agg(app_private.team_item_row(i) || jsonb_build_object(
             'events', (select count(*) from public.team_work_events e where e.item_id = i.id)) order by i.created_at desc)
      from public.team_work_items i join public.products p on p.id = i.product_id
     where upper(p.sku) = upper(btrim(p_sku)) or upper(btrim(p.partner_sku)) = upper(btrim(p_sku))), '[]');
end $$;
revoke all on function public.team_items_for_sku(text) from public, anon;
grant execute on function public.team_items_for_sku(text) to authenticated;

-- =====================================================================
-- sending
-- =====================================================================
-- p_rows: [{sku | product_id, reason, target:{price, qty}}]; p_to null = the section's queue (then the instant rules run)
create or replace function public.team_items_send(p_section bigint, p_rows jsonb, p_to uuid default null,
                                                  p_urgent boolean default false, p_due timestamptz default null,
                                                  p_note text default null, p_source text default null)
returns jsonb language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.team_actor(true); s public.team_sections; r jsonb; v_pid bigint; v_batch bigint; v_id bigint;
        v_ids bigint[] := '{}'; v_missing text[] := '{}'; v_skipped jsonb := '[]'; v_ruled int := 0; w public.team_work_items;
begin
  if not app_private.team_can(v_me, 'team_send') then
    raise exception 'مش معاك صلاحية تبعت لمهام الفريق' using errcode = '42501';
  end if;
  select * into s from public.team_sections where id = p_section;
  if not found or not s.active then raise exception 'اختار قسم شغّال' using errcode = '22023'; end if;
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) = 0 then
    raise exception 'اختار منتج واحد على الأقل' using errcode = '22023';
  end if;
  if jsonb_array_length(p_rows) > 1000 then raise exception 'أقصى عدد 1000 منتج في المرة' using errcode = '22023'; end if;
  if p_to is not null and not app_private.team_works_in(p_to, p_section) then
    raise exception 'الشخص ده مش في القسم ده أو مش معاه صلاحية يستلم' using errcode = '22023';
  end if;
  if p_due is not null and p_due <= now() then raise exception 'ميعاد التسليم لازم يكون بعد دلوقتي' using errcode = '22023'; end if;
  insert into public.team_work_batches (section_id, note, source, created_by)
  values (p_section, nullif(left(btrim(p_note), 2000), ''), left(p_source, 60), v_me) returning id into v_batch;
  for r in select * from jsonb_array_elements(p_rows) loop
    v_pid := null;
    if coalesce(r->>'product_id', '') ~ '^[0-9]+$' then
      select id into v_pid from public.products where id = (r->>'product_id')::bigint;
    end if;
    if v_pid is null and coalesce(btrim(r->>'sku'), '') <> '' then
      select id into v_pid from public.products
       where upper(sku) = upper(btrim(r->>'sku')) or upper(btrim(partner_sku)) = upper(btrim(r->>'sku'))
       order by (upper(sku) = upper(btrim(r->>'sku'))) desc limit 1;
    end if;
    if v_pid is null then v_missing := v_missing || coalesce(r->>'sku', r->>'product_id', '?'); continue; end if;
    v_id := app_private.team_add_item(p_section, v_pid, r->>'reason',
                                      case when jsonb_typeof(r->'target') = 'object' then r->'target' else '{}' end,
                                      v_batch, v_me, p_to, p_urgent, p_due);
    if v_id is null then
      select * into w from public.team_work_items where section_id = p_section and product_id = v_pid and status not in ('confirmed', 'closed');
      v_skipped := v_skipped || jsonb_build_object('sku', w.sku, 'status', w.status, 'assignee', w.assignee,
                                                   'who', case when w.assignee is not null then app_private.team_name(w.assignee) end);
    else
      v_ids := v_ids || v_id;
    end if;
  end loop;
  if cardinality(v_ids) = 0 then delete from public.team_work_batches where id = v_batch; v_batch := null; end if;
  if p_to is null and cardinality(v_ids) > 0 then
    select count(*) into v_ruled from app_private.team_apply_rules(v_ids, 'instant');
  end if;
  return jsonb_build_object('batch', v_batch, 'created', cardinality(v_ids), 'by_rules', v_ruled,
                            'skipped', v_skipped, 'missing', to_jsonb(v_missing));
end $$;
revoke all on function public.team_items_send(bigint, jsonb, uuid, boolean, timestamptz, text, text) from public, anon;
grant execute on function public.team_items_send(bigint, jsonb, uuid, boolean, timestamptz, text, text) to authenticated;

-- =====================================================================
-- working on items (any number at once; items an action doesn't fit are skipped, the count is returned)
--   take · assign (p_to) · unassign · start · hold (p_body = reason) · resume · submit (p_body = note)
--   notmine (p_body = reason) · approve (p_body = '1'–'5', optional) · return (p_body = reason, p_to optional)
--   close (p_body = reason) · reopen · comment
-- =====================================================================
create or replace function public.team_item_action(p_ids bigint[], p_action text, p_body text default null, p_to uuid default null,
                                                   p_data jsonb default null)
returns int language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.team_actor(true); i public.team_work_items; v_body text := nullif(btrim(p_body), '');
        v_kind text; v_sup boolean; v_n int := 0; v_ms bigint; v_q smallint; v_reason text;
begin
  if p_ids is null or cardinality(p_ids) = 0 then raise exception 'اختار بند واحد على الأقل' using errcode = '22023'; end if;
  if cardinality(p_ids) > 1000 then raise exception 'أقصى عدد 1000 بند في المرة' using errcode = '22023'; end if;
  if p_action in ('hold', 'notmine', 'return', 'close') and v_body is null then
    raise exception 'اكتب السبب' using errcode = '22023';
  end if;
  if p_action = 'comment' and v_body is null then raise exception 'اكتب التعليق' using errcode = '22023'; end if;
  if p_action = 'approve' and v_body is not null then
    if v_body !~ '^[1-5]$' then raise exception 'التقييم من 1 لـ 5' using errcode = '22023'; end if;
    v_q := v_body::smallint;
  end if;
  if p_action = 'assign' and p_to is null then raise exception 'اختار الشخص' using errcode = '22023'; end if;

  for i in select * from public.team_work_items where id = any (p_ids) order by id for update loop
    v_sup := app_private.team_supervises(v_me, i.section_id);
    select check_kind into v_kind from public.team_sections where id = i.section_id;
    case p_action
      when 'take' then
        continue when i.status <> 'queue' or not app_private.team_works_in(v_me, i.section_id);
        continue when not v_sup and not coalesce((app_private.team_opts()->>'self_take')::boolean, true);
        update public.team_work_items set assignee = v_me, status = 'todo', assigned_at = now(), cycle_start = now(), held_ms = 0,
                                          updated_at = now() where id = i.id returning * into i;
        perform app_private.team_event(i, v_me, 'take', null, v_me);
      when 'assign' then
        continue when not v_sup or i.status in ('confirmed', 'closed', 'checking') or i.assignee is not distinct from p_to;
        if not app_private.team_works_in(p_to, i.section_id) then
          raise exception 'الشخص ده مش في قسم «%»', (select name from public.team_sections where id = i.section_id) using errcode = '22023';
        end if;
        update public.team_work_items
           set assignee = p_to, status = case when status in ('queue', 'review') then 'todo' else status end,
               escalated = false, assigned_at = now(), cycle_start = now(), held_ms = 0,
               hold_at = case when status = 'hold' then null else hold_at end,
               hold_reason = case when status = 'hold' then null else hold_reason end, updated_at = now()
         where id = i.id returning * into i;
        if i.status = 'hold' then update public.team_work_items set status = 'todo' where id = i.id; end if;
        perform app_private.team_event(i, v_me, 'assign', v_body, p_to);
      when 'unassign' then
        continue when not v_sup or i.status not in ('todo', 'doing', 'hold', 'review');
        update public.team_work_items set assignee = null, status = 'queue', hold_at = null, hold_reason = null, escalated = false,
                                          updated_at = now() where id = i.id returning * into i;
        perform app_private.team_event(i, v_me, 'unassign', v_body);
      when 'start' then
        continue when i.assignee is distinct from v_me or i.status <> 'todo';
        update public.team_work_items set status = 'doing', started_at = coalesce(started_at, now()), updated_at = now()
         where id = i.id returning * into i;
        perform app_private.team_event(i, v_me, 'start', null);
      when 'hold' then
        continue when not (i.assignee = v_me or v_sup) or i.status not in ('todo', 'doing');
        update public.team_work_items set hold_prev = status, status = 'hold', hold_at = now(), hold_reason = left(v_body, 200),
                                          updated_at = now() where id = i.id returning * into i;
        perform app_private.team_event(i, v_me, 'hold', v_body);
      when 'resume' then
        continue when not (i.assignee = v_me or v_sup) or i.status <> 'hold';
        v_ms := app_private.work_ms(i.hold_at, now());
        update public.team_work_items set status = coalesce(hold_prev, 'todo'), held_ms = held_ms + v_ms, hold_at = null,
                                          hold_reason = null, updated_at = now() where id = i.id returning * into i;
        perform app_private.team_event(i, v_me, 'resume', null, null, jsonb_build_object('ms', v_ms));
      when 'submit' then
        continue when i.assignee is distinct from v_me or i.status not in ('todo', 'doing');
        v_ms := greatest(app_private.work_ms(coalesce(i.cycle_start, i.assigned_at, i.created_at), now()) - i.held_ms, 0);
        update public.team_work_items set status = case when v_kind = 'human' then 'review' else 'checking' end,
                                          submitted_at = now(), started_at = coalesce(started_at, now()), updated_at = now()
         where id = i.id returning * into i;
        perform app_private.team_event(i, v_me, 'submit', v_body, null,
                                       jsonb_build_object('ms', v_ms) || case when jsonb_typeof(p_data->'steps') = 'array'
                                                                              then jsonb_build_object('steps', p_data->'steps') else '{}' end);
      when 'notmine' then
        continue when i.assignee is distinct from v_me or i.status not in ('todo', 'doing', 'hold');
        update public.team_work_items set assignee = null, status = 'queue', hold_at = null, hold_reason = null, updated_at = now()
         where id = i.id returning * into i;
        perform app_private.team_event(i, v_me, 'notmine', v_body);
      when 'approve' then
        continue when not v_sup or i.status not in ('review', 'checking');
        perform app_private.team_confirm(i.id, coalesce('اعتمده ' || app_private.team_name(v_me), 'اتعتمد'), v_me, v_q);
      when 'return' then
        continue when not v_sup or i.status not in ('review', 'checking', 'confirmed');
        if p_to is not null and not app_private.team_works_in(p_to, i.section_id) then
          raise exception 'الشخص ده مش في القسم ده' using errcode = '22023';
        end if;
        if i.status = 'confirmed' then
          update public.team_work_items set status = 'checking', confirmed_at = null where id = i.id;
        end if;
        perform app_private.team_return(i.id, v_body, v_me, p_to);
      when 'close' then
        continue when not v_sup or i.status in ('confirmed', 'closed');
        update public.team_work_items set status = 'closed', closed_at = now(), result = left(v_body, 1000), updated_at = now()
         where id = i.id returning * into i;
        perform app_private.team_event(i, v_me, 'close', v_body);
      when 'reopen' then
        continue when not v_sup or i.status <> 'closed'
          or exists (select 1 from public.team_work_items x where x.section_id = i.section_id and x.product_id = i.product_id
                       and x.status not in ('confirmed', 'closed'));
        update public.team_work_items set status = case when assignee is null then 'queue' else 'todo' end, closed_at = null,
                                          cycle_start = now(), held_ms = 0, updated_at = now() where id = i.id returning * into i;
        perform app_private.team_event(i, v_me, 'reopen', v_body);
      when 'comment' then
        perform app_private.team_event(i, v_me, 'comment', v_body);
      else
        raise exception 'إجراء مش معروف: %', p_action using errcode = '22023';
    end case;
    v_n := v_n + 1;
  end loop;
  if v_n = 0 then
    raise exception 'الإجراء ده مش متاح على البنود اللي اخترتها' using errcode = '22023';
  end if;
  return v_n;
end $$;
revoke all on function public.team_item_action(bigint[], text, text, uuid, jsonb) from public, anon;
grant execute on function public.team_item_action(bigint[], text, text, uuid, jsonb) to authenticated;

-- =====================================================================
-- settings (managers): sections, members, away, options
-- =====================================================================
create or replace function app_private.team_require_manager()
returns uuid language plpgsql stable security definer set search_path = public, app_private as $$
declare v uuid := app_private.team_actor(true);
begin
  if not app_private.team_is_manager(v) then raise exception 'مش معاك صلاحية تدير مهام الفريق' using errcode = '42501'; end if;
  return v;
end $$;
revoke all on function app_private.team_require_manager() from public, anon, authenticated;

create or replace function app_private.team_clean_list(p text[])
returns text[] language sql immutable as $$
  select coalesce(array_agg(left(btrim(x), 120) order by o), '{}') from unnest(p) with ordinality u(x, o)
   where coalesce(btrim(x), '') <> '' and o <= 12
$$;

-- p_id null = a new section (checked by a person)
create or replace function public.team_section_save(p_id bigint, p_name text, p_sla int, p_active boolean, p_auto boolean,
                                                    p_steps text[] default null, p_reasons text[] default null)
returns bigint language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_id bigint;
begin
  perform app_private.team_require_manager();
  if coalesce(length(btrim(p_name)), 0) < 2 then raise exception 'اكتب اسم القسم' using errcode = '22023'; end if;
  if p_id is null then
    insert into public.team_sections (name, check_kind, sla_hours, active, sort, steps, reasons)
    values (btrim(p_name), 'human', coalesce(p_sla, 16), coalesce(p_active, true),
            coalesce((select max(sort) from public.team_sections), 0) + 1,
            app_private.team_clean_list(p_steps), app_private.team_clean_list(p_reasons)) returning id into v_id;
  else
    update public.team_sections
       set name = btrim(p_name), sla_hours = coalesce(p_sla, sla_hours), active = coalesce(p_active, active),
           auto_create = case when code in ('rejection', 'content', 'images', 'price', 'buybox', 'cost')
                              then coalesce(p_auto, auto_create) else false end,
           steps = case when p_steps is null then steps else app_private.team_clean_list(p_steps) end,
           reasons = case when p_reasons is null then reasons else app_private.team_clean_list(p_reasons) end
     where id = p_id returning id into v_id;
    if v_id is null then raise exception 'القسم مش موجود' using errcode = 'P0002'; end if;
  end if;
  return v_id;
end $$;
revoke all on function public.team_section_save(bigint, text, int, boolean, boolean, text[], text[]) from public, anon;
grant execute on function public.team_section_save(bigint, text, int, boolean, boolean, text[], text[]) to authenticated;

-- p_role null = out of the section
create or replace function public.team_section_member(p_section bigint, p_user uuid, p_role text)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
begin
  perform app_private.team_require_manager();
  if p_role is null then
    delete from public.team_section_members where section_id = p_section and user_id = p_user;
  else
    if p_role not in ('supervisor', 'employee') then raise exception 'الدور مشرف أو موظف' using errcode = '22023'; end if;
    if not exists (select 1 from public.profiles where id = p_user and active and role in ('admin', 'editor')) then
      raise exception 'الشخص ده مش عضو شغّال' using errcode = '22023';
    end if;
    insert into public.team_section_members (section_id, user_id, role) values (p_section, p_user, p_role)
    on conflict (section_id, user_id) do update set role = excluded.role;
  end if;
end $$;
revoke all on function public.team_section_member(bigint, uuid, text) from public, anon;
grant execute on function public.team_section_member(bigint, uuid, text) to authenticated;

-- away: the rules skip this person; p_release puts their open items back in the queues
create or replace function public.team_set_away(p_user uuid, p_away boolean, p_release boolean default false)
returns int language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.team_actor(true); v_n int := 0; i public.team_work_items;
begin
  if p_user <> v_me and not app_private.team_is_manager(v_me) then
    raise exception 'مش معاك صلاحية' using errcode = '42501';
  end if;
  update public.profiles set team_away = coalesce(p_away, false) where id = p_user;
  if p_away and p_release then
    for i in update public.team_work_items set assignee = null, status = 'queue', hold_at = null, hold_reason = null, updated_at = now()
              where assignee = p_user and status in ('todo', 'hold') returning * loop
      perform app_private.team_event(i, v_me, 'unassign', 'في إجازة');
      v_n := v_n + 1;
    end loop;
  end if;
  return v_n;
end $$;
revoke all on function public.team_set_away(uuid, boolean, boolean) from public, anon;
grant execute on function public.team_set_away(uuid, boolean, boolean) to authenticated;

create or replace function public.team_settings_save(p_opts jsonb)
returns jsonb language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.team_require_manager(); v jsonb := app_private.team_opts();
begin
  if (p_opts->>'grace_days') ~ '^[0-9]+$' then
    if (p_opts->>'grace_days')::int not between 1 and 14 then raise exception 'مهلة نون من 1 لـ 14 يوم' using errcode = '22023'; end if;
    v := v || jsonb_build_object('grace_days', (p_opts->>'grace_days')::int);
  end if;
  if (p_opts->>'buybox_days') ~ '^[0-9]+$' then
    if (p_opts->>'buybox_days')::int not between 1 and 14 then raise exception 'مهلة الـ Buy Box من 1 لـ 14 يوم' using errcode = '22023'; end if;
    v := v || jsonb_build_object('buybox_days', (p_opts->>'buybox_days')::int);
  end if;
  if jsonb_typeof(p_opts->'self_take') = 'boolean' then v := v || jsonb_build_object('self_take', p_opts->'self_take'); end if;
  insert into public.app_settings (key, value, updated_by) values ('team_items', v, v_me)
  on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
  return v;
end $$;
revoke all on function public.team_settings_save(jsonb) from public, anon;
grant execute on function public.team_settings_save(jsonb) to authenticated;

-- =====================================================================
-- rules (managers write them; supervisors and followers read)
-- =====================================================================
create or replace function public.team_rules_list()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
begin
  perform app_private.team_actor(false);
  return coalesce((select jsonb_agg(to_jsonb(r) || jsonb_build_object(
      'assigned', (select count(*) from public.team_work_items i where i.rule_id = r.id),
      'confirmed', (select count(*) from public.team_work_items i where i.rule_id = r.id and i.status = 'confirmed'),
      'returned', (select count(*) from public.team_work_items i where i.rule_id = r.id and i.returns > 0))
    order by r.sort, r.id) from public.team_assign_rules r), '[]');
end $$;
revoke all on function public.team_rules_list() from public, anon;
grant execute on function public.team_rules_list() to authenticated;

create or replace function app_private.team_clean_targets(p jsonb)
returns jsonb language sql immutable as $$
  select coalesce(jsonb_agg(jsonb_build_object('user', t->>'user', 'share', greatest(coalesce(nullif(t->>'share', '')::numeric, 1), 0.01))), '[]')
    from jsonb_array_elements(case when jsonb_typeof(p) = 'array' then p else '[]' end) t
   where coalesce(t->>'user', '') ~ '^[0-9a-f-]{36}$'
$$;

-- p_rule: {id?, name, section_id, trigger, filters, mode, targets, threshold, over_targets, daily_cap, open_cap, active}
create or replace function public.team_rule_save(p_rule jsonb)
returns bigint language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.team_require_manager(); v_id bigint; v_targets jsonb; v_over jsonb; u text;
begin
  v_targets := app_private.team_clean_targets(p_rule->'targets');
  v_over := app_private.team_clean_targets(p_rule->'over_targets');
  if coalesce(length(btrim(p_rule->>'name')), 0) < 2 then raise exception 'اكتب اسم القاعدة' using errcode = '22023'; end if;
  if jsonb_array_length(v_targets) = 0 then raise exception 'اختار مين ياخد البنود' using errcode = '22023'; end if;
  if p_rule->>'mode' = 'threshold' and (coalesce(p_rule->>'threshold', '') !~ '^[0-9]+$' or jsonb_array_length(v_over) = 0) then
    raise exception 'اكتب العدد ومين ياخد لما البنود توصله' using errcode = '22023';
  end if;
  for u in select t->>'user' from jsonb_array_elements(v_targets || v_over) t loop
    if not app_private.team_can(u::uuid, 'team_work') then
      raise exception '% مش معاه صلاحية يستلم مهام', coalesce(app_private.team_name(u::uuid), u) using errcode = '22023';
    end if;
  end loop;
  if coalesce(p_rule->>'id', '') ~ '^[0-9]+$' then
    update public.team_assign_rules
       set name = btrim(p_rule->>'name'), section_id = nullif(p_rule->>'section_id', '')::bigint,
           trigger = coalesce(nullif(p_rule->>'trigger', ''), 'instant'),
           filters = case when jsonb_typeof(p_rule->'filters') = 'object' then p_rule->'filters' else '{}' end,
           mode = coalesce(nullif(p_rule->>'mode', ''), 'single'), targets = v_targets,
           threshold = nullif(p_rule->>'threshold', '')::int, over_targets = v_over,
           daily_cap = nullif(p_rule->>'daily_cap', '')::int, open_cap = nullif(p_rule->>'open_cap', '')::int,
           active = coalesce((p_rule->>'active')::boolean, active), updated_at = now()
     where id = (p_rule->>'id')::bigint returning id into v_id;
    if v_id is null then raise exception 'القاعدة مش موجودة' using errcode = 'P0002'; end if;
  else
    insert into public.team_assign_rules (name, section_id, trigger, filters, mode, targets, threshold, over_targets,
                                          daily_cap, open_cap, active, sort, created_by)
    values (btrim(p_rule->>'name'), nullif(p_rule->>'section_id', '')::bigint, coalesce(nullif(p_rule->>'trigger', ''), 'instant'),
            case when jsonb_typeof(p_rule->'filters') = 'object' then p_rule->'filters' else '{}' end,
            coalesce(nullif(p_rule->>'mode', ''), 'single'), v_targets, nullif(p_rule->>'threshold', '')::int, v_over,
            nullif(p_rule->>'daily_cap', '')::int, nullif(p_rule->>'open_cap', '')::int,
            coalesce((p_rule->>'active')::boolean, true),
            coalesce((select max(sort) from public.team_assign_rules), 0) + 1, v_me)
    returning id into v_id;
  end if;
  return v_id;
end $$;
revoke all on function public.team_rule_save(jsonb) from public, anon;
grant execute on function public.team_rule_save(jsonb) to authenticated;

-- delete · up · down · on · off
create or replace function public.team_rule_action(p_id bigint, p_action text)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare r public.team_assign_rules; o public.team_assign_rules;
begin
  perform app_private.team_require_manager();
  select * into r from public.team_assign_rules where id = p_id;
  if not found then raise exception 'القاعدة مش موجودة' using errcode = 'P0002'; end if;
  case p_action
    when 'delete' then delete from public.team_assign_rules where id = p_id;
    when 'on' then update public.team_assign_rules set active = true, updated_at = now() where id = p_id;
    when 'off' then update public.team_assign_rules set active = false, updated_at = now() where id = p_id;
    when 'up', 'down' then
      select * into o from public.team_assign_rules
       where case when p_action = 'up' then (sort, id) < (r.sort, r.id) else (sort, id) > (r.sort, r.id) end
       order by case when p_action = 'up' then sort end desc, case when p_action = 'up' then id end desc,
                case when p_action = 'down' then sort end, case when p_action = 'down' then id end
       limit 1;
      if found then
        update public.team_assign_rules set sort = case when id = r.id then o.sort else r.sort end
         where id in (r.id, o.id);
        if o.sort = r.sort then   -- same sort number: separate them
          update public.team_assign_rules set sort = sort + case when p_action = 'up' then 1 else -1 end where id = o.id;
        end if;
      end if;
    else raise exception 'إجراء مش معروف' using errcode = '22023';
  end case;
end $$;
revoke all on function public.team_rule_action(bigint, text) from public, anon;
grant execute on function public.team_rule_action(bigint, text) to authenticated;

-- «جرّب»: what the rule (or all rules) would do to today's queue, without assigning anything
create or replace function public.team_rules_dry_run(p_rule bigint default null)
returns jsonb language plpgsql volatile security definer set search_path = public, app_private as $$
begin
  perform app_private.team_actor(false);
  return coalesce((select jsonb_agg(jsonb_build_object('item_id', a.item_id, 'user', a.user_id, 'rule_id', a.rule_id,
                                                       'sku', i.sku, 'section_id', i.section_id, 'reason', i.reason))
                     from app_private.team_apply_rules(null, 'daily', true, p_rule) a
                     join public.team_work_items i on i.id = a.item_id), '[]');
end $$;
revoke all on function public.team_rules_dry_run(bigint) from public, anon;
grant execute on function public.team_rules_dry_run(bigint) to authenticated;

-- run the rules on the queue now (managers)
create or replace function public.team_rules_run()
returns int language plpgsql volatile security definer set search_path = public, app_private as $$
declare n int;
begin
  perform app_private.team_require_manager();
  select count(*) into n from app_private.team_apply_rules(null, 'daily');
  return n;
end $$;
revoke all on function public.team_rules_run() from public, anon;
grant execute on function public.team_rules_run() to authenticated;

-- =====================================================================
-- reports: per person and per section, between two days
-- =====================================================================
create or replace function public.team_items_report(p_from timestamptz, p_to timestamptz)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.team_actor(false); v_all boolean; v_days numeric;
begin
  if p_from is null or p_to is null or p_to <= p_from then raise exception 'الفترة غلط' using errcode = '22023'; end if;
  if p_to - p_from > interval '400 days' then raise exception 'أقصى فترة 400 يوم' using errcode = '22023'; end if;
  v_all := app_private.team_is_manager(v_me) or (select role = 'viewer' from public.profiles where id = v_me)
           or exists (select 1 from public.team_section_members where user_id = v_me and role = 'supervisor');
  select greatest(count(*), 1) into v_days
    from generate_series((p_from at time zone 'Africa/Cairo')::date, (p_to at time zone 'Africa/Cairo')::date - 1, interval '1 day') d
   where extract(dow from d) <> 5;
  return (
    with ev as (
      select e.*, i.section_id, i.assignee, i.product_id
        from public.team_work_events e join public.team_work_items i on i.id = e.item_id
       where e.created_at >= p_from and e.created_at < p_to),
    subm as (select e.actor u, e.section_id s, e.item_id, (e.data->>'ms')::bigint ms from ev e where e.kind = 'submit'),
    back as (select i.assignee u, e.section_id s, e.item_id from ev e join public.team_work_items i on i.id = e.item_id
              where e.kind in ('return', 'escalated')),
    conf as (select i.* from public.team_work_items i where i.confirmed_at >= p_from and i.confirmed_at < p_to),
    recur as (select c.id from conf c where exists (
                select 1 from public.team_work_items x where x.section_id = c.section_id and x.product_id = c.product_id
                   and x.created_at > c.confirmed_at and x.created_at <= c.confirmed_at + interval '30 days')),
    impact as (select c.id, c.section_id, c.assignee,
                      (select coalesce(sum(s.shipped_units), 0) from public.noon_daily_sales s
                        where s.sku = c.sku and s.day > (c.confirmed_at at time zone 'Africa/Cairo')::date
                          and s.day <= (c.confirmed_at at time zone 'Africa/Cairo')::date + 14) > 0 as sold
                 from conf c join public.team_sections ts on ts.id = c.section_id and ts.check_kind = 'human'
                where c.confirmed_at <= now() - interval '14 days'),
    lift as (select c.section_id,
                    (select coalesce(sum(s.shipped_units), 0) from public.noon_daily_sales s
                      where s.sku = c.sku and s.day > (c.created_at at time zone 'Africa/Cairo')::date - 15
                        and s.day <= (c.created_at at time zone 'Africa/Cairo')::date) u_before,
                    (select coalesce(sum(s.shipped_units), 0) from public.noon_daily_sales s
                      where s.sku = c.sku and s.day > (c.confirmed_at at time zone 'Africa/Cairo')::date
                        and s.day <= (c.confirmed_at at time zone 'Africa/Cairo')::date + 14) u_after
               from conf c join public.team_sections ts on ts.id = c.section_id
              where ts.code in ('price', 'content', 'images', 'buybox', 'ads', 'conversion')
                and c.confirmed_at <= now() - interval '14 days'),
    openi as (select * from public.team_work_items where status not in ('confirmed', 'closed')),
    people as (
      select p.id u, coalesce(nullif(btrim(p.full_name), ''), p.email) name from public.profiles p
       where p.active and p.role <> 'viewer' and (v_all or p.id = v_me)),
    per_user as (
      select pe.u, pe.name,
             (select count(*) from subm x where x.u = pe.u) submitted,
             (select count(*) from conf c where c.assignee = pe.u) confirmed,
             (select count(*) from conf c where c.assignee = pe.u and c.returns = 0) first_ok,
             (select count(*) from back b where b.u = pe.u) returned,
             (select round(avg(x.ms)) from subm x where x.u = pe.u and x.ms is not null) avg_ms,
             (select count(*) from recur r join conf c on c.id = r.id where c.assignee = pe.u) recurred,
             (select round(avg(c.quality), 2) from conf c where c.assignee = pe.u and c.quality is not null) quality,
             (select count(*) from openi o where o.assignee = pe.u) open_now,
             (select count(*) from openi o join public.team_sections s on s.id = o.section_id
               where o.assignee = pe.u and o.status in ('todo', 'doing')
                 and coalesce(o.due_at, o.cycle_start + make_interval(hours => s.sla_hours * 3)) < now()) late
        from people pe),
    per_section as (
      select s.id, s.name, s.check_kind,
             (select count(*) from public.team_work_items i where i.section_id = s.id and i.created_at >= p_from and i.created_at < p_to) created,
             (select count(*) from subm x where x.s = s.id) submitted,
             (select count(*) from conf c where c.section_id = s.id) confirmed,
             (select count(*) from conf c where c.section_id = s.id and c.returns = 0) first_ok,
             (select count(*) from back b where b.s = s.id) returned,
             (select round(avg(x.ms)) from subm x where x.s = s.id and x.ms is not null) avg_ms,
             (select count(*) from recur r join conf c on c.id = r.id where c.section_id = s.id) recurred,
             (select count(*) from openi o where o.section_id = s.id) open_now,
             (select count(*) from openi o where o.section_id = s.id and o.status = 'queue') queue_now,
             (select min(o.created_at) from openi o where o.section_id = s.id) oldest_open,
             (select count(*) from impact m where m.section_id = s.id) impact_n,
             (select count(*) from impact m where m.section_id = s.id and m.sold) impact_sold,
             (select round(avg(c.quality), 2) from conf c where c.section_id = s.id and c.quality is not null) quality,
             (select count(*) from lift l where l.section_id = s.id) lift_n,
             (select sum(l.u_before) from lift l where l.section_id = s.id) units_before,
             (select sum(l.u_after) from lift l where l.section_id = s.id) units_after
        from public.team_sections s)
    select jsonb_build_object(
      'work_days', v_days,
      'people', coalesce((select jsonb_agg(to_jsonb(x) order by x.submitted desc, x.name) from per_user x), '[]'),
      'sections', coalesce((select jsonb_agg(to_jsonb(x) order by x.id) from per_section x where v_all), '[]'),
      'weekly', coalesce((select jsonb_agg(jsonb_build_object('week', w.wk, 'created', w.c, 'confirmed', w.f) order by w.wk)
                            from (select date_trunc('week', d)::date wk,
                                         (select count(*) from public.team_work_items i where date_trunc('week', i.created_at) = date_trunc('week', d)) c,
                                         (select count(*) from public.team_work_items i where date_trunc('week', i.confirmed_at) = date_trunc('week', d)) f
                                    from generate_series(date_trunc('week', p_from), p_to, interval '1 week') d) w
                           where v_all), '[]'),
      'rules', coalesce((select jsonb_agg(jsonb_build_object('id', r.id, 'name', r.name,
                            'assigned', (select count(*) from ev e where e.kind = 'auto_assign' and (e.data->>'rule')::bigint = r.id),
                            'confirmed', (select count(*) from conf c where c.rule_id = r.id),
                            'returned', (select count(*) from back b join public.team_work_items i on i.id = b.item_id where i.rule_id = r.id))
                          order by r.sort, r.id) from public.team_assign_rules r where v_all), '[]'),
      'reasons', coalesce((select jsonb_agg(jsonb_build_object('reason', x.b, 'n', x.n) order by x.n desc)
                             from (select left(e.body, 80) b, count(*) n from ev e where e.kind in ('return', 'escalated') and e.body is not null
                                    and (v_all or e.assignee = v_me) group by 1 order by 2 desc limit 10) x), '[]'))
  );
end $$;
revoke all on function public.team_items_report(timestamptz, timestamptz) from public, anon;
grant execute on function public.team_items_report(timestamptz, timestamptz) to authenticated;
