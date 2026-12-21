-- =====================================================================
-- Noon Smart Cost Catalog — 0097: the team's task cycle, follow-up and KPI (2026-12-21)
--
-- The plan «دورة مهام الفريق والمتابعة والـ KPI», with the owner's decisions:
--   1. Who gets what
--      * one owner per product, for all sections (team_product_owners). Taken from the last person who closed an
--        item on it; a product with no owner gets one the first time somebody is given an item on it.
--      * a new item on an owned product goes to its owner, even over their capacity: then it is marked urgent
--        (the problem came back on their product). Owner on leave → someone else covers it (cover_for), the
--        ownership stays.
--      * a section can hand its items out itself (team_sections.distribute): its employees in order, each with a
--        daily cap; «order» fills the first, then the next; «even» splits by cap. What doesn't fit waits for tomorrow.
--      * «المنتجات الراكدة» is a section with automatic items like rejection and content.
--   2. Short and long sections (team_sections.term)
--      * short: Noon confirms within review_days (default 2) → closed; no answer from Noon → «اتقفلت بدون مراجعة».
--      * long (stagnant, liquidation, ads, conversion): after the submit, a waiting period (wait_days, default 7),
--        then sales are compared: improved when it sold one piece (if it sold nothing before) or sales rose by
--        min_lift_pct (if it was selling). Not improved → closed «ما اتحسّنتش» and, if still stagnant, a new item for
--        the same person to try another step.
--   3. Did the employee really work?
--      * content / images: the engine fingerprints the product's content on Noon (noon_content_prints). A submit where
--        the content on Noon is the same as when the item was given goes back by itself: «المنتج ما اتغيّرش على نون».
--      * every week the manager reviews a random 10 % of the closed items (the unreviewed ones included); a bad one
--        goes back to the employee and counts against them.
--   4. KPI from items closed with evidence, never from a pressed button: achievement, quality, on time, impact,
--      attendance (from HR). Daily numbers to follow; a monthly score out of 100, frozen on the 1st of the month.
--      Weights 25 / 25 / 15 / 25 / 10 (the owner gave impact more). Not tied to pay. The ranking: managers only.
--   5. Two dashboards: the employee's (theirs only) and the manager's (everyone), reading HR, not copying it.
-- =====================================================================

-- ---------------------------------------------------------------------
-- sections: short / long, the days, how a long one counts as improved, and how it hands out its items
-- ---------------------------------------------------------------------
alter table public.team_sections drop constraint if exists team_sections_check_kind_check;
alter table public.team_sections add constraint team_sections_check_kind_check
  check (check_kind in ('listing', 'content', 'images', 'price', 'buybox', 'restock', 'liquidation', 'cost', 'human', 'sales'));
alter table public.team_sections
  add column term        text not null default 'short' check (term in ('short', 'long')),
  add column review_days int check (review_days between 1 and 30),          -- short: days Noon has to confirm (null = the general setting)
  add column wait_days   int not null default 7 check (wait_days between 1 and 90),   -- long: the waiting period after the submit
  add column success     jsonb not null default '{"min_units": 1, "min_lift_pct": 20}',
  add column fill_mode   text not null default 'order' check (fill_mode in ('order', 'even')),
  add column distribute  boolean not null default false;                   -- hands its new items to its employees by their daily caps

alter table public.team_section_members
  add column sort      int not null default 0,
  add column daily_cap int check (daily_cap between 1 and 10000);

-- the long sections (3 work days to deliver = 24 work hours)
update public.team_sections set term = 'long', sla_hours = greatest(sla_hours, 24) where code in ('liquidation', 'ads', 'conversion');
update public.team_sections set check_kind = 'sales' where code = 'liquidation';
insert into public.team_sections (code, name, check_kind, term, sla_hours, sort, steps, reasons)
values ('stagnant', 'المنتجات الراكدة', 'sales', 'long', 24, 12,
        array['راجعت السعر قصاد المنافسين', 'راجعت العنوان والصور', 'عملت عرض أو إعلان أو خصم'],
        array['لسه مباعش', 'الخطوة مش مناسبة للمنتج'])
on conflict (code) do nothing;

-- ---------------------------------------------------------------------
-- items: outcome, before / after, on time, bounced submits, cover, the waiting period, the weekly sample
-- ---------------------------------------------------------------------
alter table public.team_work_items drop constraint if exists team_work_items_status_check;
alter table public.team_work_items add constraint team_work_items_status_check
  check (status in ('queue', 'todo', 'doing', 'hold', 'checking', 'waiting', 'review', 'confirmed', 'closed'));
alter table public.team_work_items
  add column outcome      text check (outcome in ('verified', 'unreviewed', 'approved', 'improved', 'not_improved', 'closed')),
  add column after        jsonb,             -- the product when the employee pressed «سلّمت»
  add column on_time      boolean,           -- the last submit was inside the deadline
  add column bounces      int not null default 0,   -- submits sent back because nothing changed on Noon
  add column cover_for    uuid references public.profiles (id),   -- doing it while the product's owner is away
  add column wait_until   timestamptz,       -- long: the waiting period ends
  add column sales_before int,               -- long: pieces sold in the same number of days before the submit
  add column sales_after  int,               -- long: pieces sold in the waiting period
  add column audit        text check (audit in ('ok', 'bad'));   -- the weekly sample's verdict
create index team_work_items_waiting_idx on public.team_work_items (wait_until) where status = 'waiting';

-- what was already closed keeps an outcome (for the KPI history)
update public.team_work_items i set outcome = case
    when i.status = 'closed' then 'closed'
    when exists (select 1 from public.team_work_events e where e.item_id = i.id and e.kind = 'approve') then 'approved'
    else 'verified' end
 where i.status in ('confirmed', 'closed') and i.outcome is null;

-- ---------------------------------------------------------------------
-- the product's owner (one for all sections)
-- ---------------------------------------------------------------------
create table public.team_product_owners (
  product_id bigint primary key references public.products (id) on delete cascade,
  user_id    uuid not null references public.profiles (id) on delete cascade,
  since      timestamptz not null default now(),
  source     text not null default 'assign' check (source in ('assign', 'closed', 'manual'))
);
create index team_product_owners_user_idx on public.team_product_owners (user_id);

-- from the last person who closed an item on the product
insert into public.team_product_owners (product_id, user_id, since, source)
select distinct on (i.product_id) i.product_id, i.assignee, coalesce(i.confirmed_at, now()), 'closed'
  from public.team_work_items i join public.profiles p on p.id = i.assignee and p.active
 where i.status = 'confirmed' and i.assignee is not null
 order by i.product_id, i.confirmed_at desc nulls last
on conflict (product_id) do nothing;

-- ---------------------------------------------------------------------
-- Noon content fingerprints (written by the engine; one row per unchanged stretch)
-- ---------------------------------------------------------------------
create table public.noon_content_prints (
  id          bigint generated always as identity primary key,
  sku         text not null,
  partner_sku text,
  print       text not null,          -- hash of the title, description, attributes and pictures as Noon has them
  title       text,
  image_count int,
  attr_count  int,
  first_at    timestamptz not null default now(),   -- first read with this content
  last_at     timestamptz not null default now()    -- last read with this content
);
create index noon_content_prints_sku_idx on public.noon_content_prints (upper(sku), first_at desc);

-- ---------------------------------------------------------------------
-- the weekly sample and the frozen monthly KPI
-- ---------------------------------------------------------------------
create table public.team_audit_samples (
  id          bigint generated always as identity primary key,
  week        date not null,                -- the Saturday the sample was picked
  item_id     bigint not null unique references public.team_work_items (id) on delete cascade,
  picked_at   timestamptz not null default now(),
  verdict     text check (verdict in ('ok', 'bad')),
  note        text check (length(note) <= 1000),
  reviewed_by uuid references public.profiles (id),
  reviewed_at timestamptz
);
create index team_audit_samples_week_idx on public.team_audit_samples (week);

create table public.team_kpi_months (
  month     date not null,                  -- the first day of the month
  user_id   uuid not null references public.profiles (id) on delete cascade,
  score     numeric(5,1),
  data      jsonb not null,
  frozen_at timestamptz not null default now(),
  primary key (month, user_id)
);

do $$
declare t text;
begin
  foreach t in array array['team_product_owners', 'noon_content_prints', 'team_audit_samples'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
    execute format('create policy members_read on public.%I for select to authenticated '
                   'using ((select app_private.is_active_member()))', t);
  end loop;
end $$;
-- the monthly scores: each one reads their own rows; managers read everyone through the functions below
alter table public.team_kpi_months enable row level security;
revoke all on public.team_kpi_months from anon, authenticated;
grant select on public.team_kpi_months to authenticated;
create policy own_rows on public.team_kpi_months for select to authenticated
  using (user_id = (select auth.uid()));

insert into public.app_settings (key, value) values ('team_kpi', jsonb_build_object(
  'weights', jsonb_build_object('achievement', 25, 'quality', 25, 'on_time', 15, 'impact', 25, 'attendance', 10),
  'absence_penalty', 10, 'late_penalty', 3, 'sample_pct', 10, 'absence_alert', 2, 'late_alert', 3, 'rank_for_all', false))
on conflict (key) do nothing;

-- =====================================================================
-- helpers
-- =====================================================================
create or replace function app_private.team_kpi_opts()
returns jsonb language sql stable security definer set search_path = public as $$
  select '{"weights": {"achievement": 25, "quality": 25, "on_time": 15, "impact": 25, "attendance": 10},
           "absence_penalty": 10, "late_penalty": 3, "sample_pct": 10, "absence_alert": 2, "late_alert": 3,
           "rank_for_all": false}'::jsonb
         || coalesce((select value from public.app_settings where key = 'team_kpi'), '{}')
$$;
revoke all on function app_private.team_kpi_opts() from public, anon, authenticated;

create or replace function app_private.cairo_today()
returns date language sql stable set search_path = '' as $$ select (now() at time zone 'Africa/Cairo')::date $$;

-- off on that day: not active, «في إجازة» in the team (today), or an approved leave / mission in HR
create or replace function app_private.team_off(p uuid, p_day date)
returns boolean language sql stable security definer set search_path = public, app_private as $$
  select exists (select 1 from public.profiles x where x.id = p
                  and (not x.active or (x.team_away and p_day = app_private.cairo_today())))
      or exists (select 1 from public.hr_requests r join public.hr_employees e on e.id = r.employee_id
                  where e.profile_id = p and r.status = 'approved'
                    and r.type in ('annual', 'casual', 'sick', 'unpaid', 'mission')
                    and p_day between r.start_date and r.end_date)
$$;
revoke all on function app_private.team_off(uuid, date) from public, anon, authenticated;

-- the product's owner, when they are an active member who can be given items
create or replace function app_private.team_owner(p_product bigint)
returns uuid language sql stable security definer set search_path = public as $$
  select o.user_id from public.team_product_owners o join public.profiles p on p.id = o.user_id
   where o.product_id = p_product and p.active and p.role in ('admin', 'editor')
$$;
revoke all on function app_private.team_owner(bigint) from public, anon, authenticated;

-- pieces sold (Noon's gross units) in (p_from, p_to]
create or replace function app_private.team_units(p_sku text, p_from date, p_to date)
returns int language sql stable security definer set search_path = public as $$
  select coalesce(sum(s.gross_units), 0)::int from public.noon_daily_sales s where s.sku = p_sku and s.day > p_from and s.day <= p_to
$$;
revoke all on function app_private.team_units(text, date, date) from public, anon, authenticated;

-- =====================================================================
-- triggers on the items: the submit (on time, after, long → waiting), cover, outcome, the owner
-- =====================================================================
create or replace function app_private.team_items_flow()
returns trigger language plpgsql security definer set search_path = public, app_private as $$
declare s public.team_sections; v_ms bigint; v_day date; v_owner uuid;
begin
  -- given to someone who isn't the product's owner while the owner is away: covering for them
  if new.assignee is not null and (tg_op = 'INSERT' or new.assignee is distinct from old.assignee) then
    v_owner := app_private.team_owner(new.product_id);
    new.cover_for := case when v_owner is not null and v_owner <> new.assignee
                               and app_private.team_off(v_owner, app_private.cairo_today()) then v_owner end;
  elsif new.assignee is null then
    new.cover_for := null;
  end if;
  if tg_op = 'INSERT' then return new; end if;

  -- «سلّمت»: was it on time, the product as it is now, and a long section starts its waiting period
  if new.submitted_at is not null and new.submitted_at is distinct from old.submitted_at and new.status in ('checking', 'review') then
    select * into s from public.team_sections where id = new.section_id;
    v_ms := greatest(app_private.work_ms(coalesce(new.cycle_start, new.assigned_at, new.created_at), new.submitted_at)
                     - coalesce(new.held_ms, 0), 0);
    new.on_time := case when new.due_at is not null
                        then new.submitted_at <= new.due_at + make_interval(secs => coalesce(new.held_ms, 0) / 1000.0)
                        else v_ms <= s.sla_hours::bigint * 3600000 end;
    new.after := coalesce(app_private.team_snapshot(new.product_id), '{}');
    if s.term = 'long' and s.check_kind = 'sales' then
      v_day := (new.submitted_at at time zone 'Africa/Cairo')::date;
      new.status := 'waiting';
      new.wait_until := new.submitted_at + make_interval(days => s.wait_days);
      new.sales_before := app_private.team_units(new.sku, v_day - s.wait_days, v_day);
      new.sales_after := null;
    end if;
  end if;
  if new.status not in ('confirmed', 'closed') and old.status in ('confirmed', 'closed') then
    new.outcome := null;
  end if;
  if new.status = 'closed' and old.status <> 'closed' and new.outcome is null then
    new.outcome := 'closed';
  end if;
  return new;
end $$;
revoke all on function app_private.team_items_flow() from public, anon, authenticated;
create trigger team_work_items_flow before insert or update on public.team_work_items
  for each row execute function app_private.team_items_flow();

-- a product with no (active) owner gets one: the first person given an item on it (not someone covering)
create or replace function app_private.team_items_owner()
returns trigger language plpgsql security definer set search_path = public, app_private as $$
begin
  if new.assignee is not null and new.cover_for is null
     and (tg_op = 'INSERT' or new.assignee is distinct from old.assignee or (new.status = 'confirmed' and old.status <> 'confirmed'))
     and exists (select 1 from public.profiles p where p.id = new.assignee and p.active and p.role in ('admin', 'editor')) then
    insert into public.team_product_owners as o (product_id, user_id, source)
    values (new.product_id, new.assignee, case when new.status = 'confirmed' then 'closed' else 'assign' end)
    on conflict (product_id) do update set user_id = excluded.user_id, since = now(), source = excluded.source
      where not exists (select 1 from public.profiles x where x.id = o.user_id and x.active and x.role in ('admin', 'editor'));
  end if;
  return null;
end $$;
revoke all on function app_private.team_items_owner() from public, anon, authenticated;
create trigger team_work_items_owner after insert or update of assignee, status on public.team_work_items
  for each row execute function app_private.team_items_owner();

-- closing with evidence: verified (Noon), unreviewed (no answer in time), approved (a person), improved (sales)
drop function if exists app_private.team_confirm(bigint, text, uuid, smallint);
create or replace function app_private.team_confirm(p_id bigint, p_msg text, p_actor uuid, p_quality smallint default null,
                                                    p_outcome text default null)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare i public.team_work_items; v_out text := coalesce(p_outcome, case when p_actor is null then 'verified' else 'approved' end);
begin
  update public.team_work_items set status = 'confirmed', confirmed_at = now(), checked_at = now(), result = left(p_msg, 1000),
                                    escalated = false, quality = coalesce(p_quality, quality), outcome = v_out, updated_at = now()
   where id = p_id returning * into i;
  perform app_private.team_event(i, p_actor, case when v_out in ('unreviewed', 'improved') then v_out
                                                  when p_actor is null then 'confirmed' else 'approve' end, p_msg, null,
                                 case when p_quality is not null then jsonb_build_object('quality', p_quality) end);
end $$;
revoke all on function app_private.team_confirm(bigint, text, uuid, smallint, text) from public, anon, authenticated;

-- =====================================================================
-- automatic assignment: the owner first, then the sections that hand out their own items, then the rules
-- =====================================================================
create or replace function app_private.team_apply_rules(p_ids bigint[], p_trigger text, p_dry boolean default false,
                                                        p_rule bigint default null)
returns table (item_id bigint, user_id uuid, rule_id bigint)
language plpgsql volatile security definer set search_path = public, app_private as $$
declare r public.team_assign_rules; s public.team_sections; x record; m record;
        v_open jsonb; v_today jsonb; v_sec jsonb; v_given jsonb; v_targets jsonb; v_items bigint[];
        v_it bigint; v_pick uuid; v_best numeric; v_score numeric; t jsonb; u uuid; v_share numeric; v_cap int; v_left int;
        v_full boolean; v_key text;
        v_day date := app_private.cairo_today();
        v_day_start timestamptz := (app_private.cairo_today() + time '00:00') at time zone 'Africa/Cairo';
begin
  create temp table if not exists _team_route (item_id bigint primary key, user_id uuid, rule_id bigint, via text, urgent boolean)
    on commit drop;
  truncate _team_route;
  select coalesce(jsonb_object_agg(a, n), '{}') into v_open
    from (select assignee::text a, count(*) n from public.team_work_items
           where assignee is not null and status in ('todo', 'doing', 'hold') group by 1) z;
  select coalesce(jsonb_object_agg(a, n), '{}') into v_today
    from (select assignee::text a, count(*) n from public.team_work_items
           where assignee is not null and assigned_at >= v_day_start group by 1) z;
  select coalesce(jsonb_object_agg(k, n), '{}') into v_sec      -- given today, per section and person
    from (select section_id || ':' || assignee k, count(*) n from public.team_work_items
           where assignee is not null and assigned_at >= v_day_start group by 1) z;

  if p_rule is null then
    -- 1. the product's owner: theirs even when full (then urgent); away → the others below cover it
    for x in select i.id, i.section_id, o.user_id as owner_id, pr.team_capacity as cap
               from public.team_work_items i
               join public.team_product_owners o on o.product_id = i.product_id
               join public.profiles pr on pr.id = o.user_id and pr.active and pr.role in ('admin', 'editor')
              where i.status = 'queue' and i.assignee is null and (p_ids is null or i.id = any (p_ids))
              order by i.urgent desc, coalesce((i.before->>'value')::numeric, 0) desc, i.id loop
      continue when not app_private.team_works_in(x.owner_id, x.section_id) or app_private.team_off(x.owner_id, v_day);
      select sm.daily_cap into v_cap from public.team_section_members sm where sm.section_id = x.section_id and sm.user_id = x.owner_id;
      v_key := x.section_id || ':' || x.owner_id;
      v_full := coalesce((v_open->>x.owner_id::text)::int, 0) >= x.cap
                or (v_cap is not null and coalesce((v_sec->>v_key)::int, 0) >= v_cap);
      insert into _team_route values (x.id, x.owner_id, null, 'owner', v_full);
      v_open  := jsonb_set(v_open,  array[x.owner_id::text], to_jsonb(coalesce((v_open->>x.owner_id::text)::int, 0) + 1));
      v_today := jsonb_set(v_today, array[x.owner_id::text], to_jsonb(coalesce((v_today->>x.owner_id::text)::int, 0) + 1));
      v_sec   := jsonb_set(v_sec,   array[v_key], to_jsonb(coalesce((v_sec->>v_key)::int, 0) + 1));
    end loop;

    -- 2. sections that hand out their own items: employees in order, each up to their daily cap
    for s in select * from public.team_sections where active and distribute order by sort, id loop
      for x in select i.id from public.team_work_items i
                where i.section_id = s.id and i.status = 'queue' and i.assignee is null and (p_ids is null or i.id = any (p_ids))
                  and not exists (select 1 from _team_route a where a.item_id = i.id)
                order by i.urgent desc, coalesce((i.before->>'value')::numeric, 0) desc, i.id loop
        v_pick := null; v_best := null;
        for m in select sm.user_id, sm.daily_cap from public.team_section_members sm
                   join public.profiles pr on pr.id = sm.user_id and pr.active and pr.role in ('admin', 'editor')
                  where sm.section_id = s.id and sm.role = 'employee' and sm.daily_cap is not null
                  order by sm.sort, coalesce(nullif(btrim(pr.full_name), ''), pr.email) loop
          continue when not app_private.team_can(m.user_id, 'team_work') or app_private.team_off(m.user_id, v_day);
          v_key := s.id || ':' || m.user_id;
          v_left := m.daily_cap - coalesce((v_sec->>v_key)::int, 0);
          continue when v_left <= 0;
          if s.fill_mode = 'order' then v_pick := m.user_id; exit; end if;
          v_score := coalesce((v_sec->>v_key)::numeric, 0) / m.daily_cap;    -- even: the one with the most room left
          if v_best is null or v_score < v_best then v_best := v_score; v_pick := m.user_id; end if;
        end loop;
        exit when v_pick is null;                                           -- everyone is full: the rest wait for tomorrow
        insert into _team_route values (x.id, v_pick, null, 'section', false);
        v_key := s.id || ':' || v_pick;
        v_open  := jsonb_set(v_open,  array[v_pick::text], to_jsonb(coalesce((v_open->>v_pick::text)::int, 0) + 1));
        v_today := jsonb_set(v_today, array[v_pick::text], to_jsonb(coalesce((v_today->>v_pick::text)::int, 0) + 1));
        v_sec   := jsonb_set(v_sec,   array[v_key], to_jsonb(coalesce((v_sec->>v_key)::int, 0) + 1));
      end loop;
    end loop;
  end if;

  -- 3. the rules (0050), top to bottom, for what is left
  for r in select * from public.team_assign_rules z
            where (p_rule is not null and z.id = p_rule)
               or (p_rule is null and z.active and (p_trigger = 'daily' or z.trigger = 'instant'))
            order by z.sort, z.id loop
    v_items := array(
      select i.id from public.team_work_items i
        left join public.product_movement mv on mv.product_id = i.product_id
        left join public.noon_offers o on o.sku = i.sku
       where i.status = 'queue' and i.assignee is null
         and (p_ids is null or i.id = any (p_ids))
         and not exists (select 1 from _team_route a where a.item_id = i.id)
         and (r.section_id is null or i.section_id = r.section_id)
         and (jsonb_typeof(r.filters->'stag') is distinct from 'array' or jsonb_array_length(r.filters->'stag') = 0
              or mv.stag_status in (select jsonb_array_elements_text(r.filters->'stag')))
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
        continue when not exists (select 1 from public.profiles z where z.id = u and z.active) or app_private.team_off(u, v_day);
        continue when not app_private.team_works_in(u, (select section_id from public.team_work_items where id = v_it));
        continue when r.open_cap is not null and coalesce((v_open->>u::text)::int, 0) >= r.open_cap;
        continue when r.daily_cap is not null and coalesce((v_today->>u::text)::int, 0) >= r.daily_cap;
        if r.mode = 'capacity' then
          select team_capacity into v_cap from public.profiles where id = u;
          continue when coalesce((v_open->>u::text)::int, 0) >= v_cap;
          v_score := coalesce((v_open->>u::text)::numeric, 0) / v_cap;
        else
          v_share := case when r.mode = 'ratio' or r.mode = 'threshold'
                          then greatest(coalesce(nullif(t->>'share', '')::numeric, 1), 0.01) else 1 end;
          v_score := (coalesce((v_given->>u::text)::numeric, 0) + 1) / v_share;
        end if;
        if v_best is null or v_score < v_best then v_best := v_score; v_pick := u; end if;
      end loop;
      continue when v_pick is null;
      insert into _team_route values (v_it, v_pick, r.id, 'rule', false);
      v_open  := jsonb_set(v_open,  array[v_pick::text], to_jsonb(coalesce((v_open->>v_pick::text)::int, 0) + 1));
      v_today := jsonb_set(v_today, array[v_pick::text], to_jsonb(coalesce((v_today->>v_pick::text)::int, 0) + 1));
      v_given := jsonb_set(v_given, array[v_pick::text], to_jsonb(coalesce((v_given->>v_pick::text)::int, 0) + 1));
    end loop;
  end loop;

  if not p_dry then
    with u as (
      update public.team_work_items i set assignee = a.user_id, status = 'todo', assigned_at = now(), cycle_start = now(),
                                          held_ms = 0, rule_id = a.rule_id, urgent = i.urgent or a.urgent, updated_at = now()
        from _team_route a where i.id = a.item_id and i.status = 'queue'
      returning i.id, i.attempt, a.user_id, a.rule_id, a.via, a.urgent, i.cover_for)
    insert into public.team_work_events (item_id, actor, kind, body, to_user, attempt, data)
    select u.id, null, 'auto_assign',
           case u.via when 'owner' then 'صاحب المنتج' || case when u.urgent then ' — عاجل، فوق سعته' else '' end
                      when 'section' then 'توزيع القسم'
                      else (select name from public.team_assign_rules where id = u.rule_id) end
             || case when u.cover_for is not null then ' (بدل ' || app_private.team_name(u.cover_for) || ')' else '' end,
           u.user_id, u.attempt,
           jsonb_strip_nulls(jsonb_build_object('rule', u.rule_id, 'via', u.via, 'urgent', u.urgent, 'cover_for', u.cover_for))
      from u;
  end if;
  return query select a.item_id, a.user_id, a.rule_id from _team_route a;
end $$;
revoke all on function app_private.team_apply_rules(bigint[], text, boolean, bigint) from public, anon, authenticated;

-- =====================================================================
-- did the product change on Noon? (content / images; only products whose content Noon gives us)
-- =====================================================================
-- true only when sure: the content read after the submit is the same as the last read before the item was given
create or replace function app_private.team_print_unchanged(i public.team_work_items)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((
    select b.print = a.print
      from (select x.print from public.noon_content_prints x
             where upper(x.sku) = upper(i.sku) and x.first_at <= coalesce(i.cycle_start, i.assigned_at, i.created_at)
             order by x.first_at desc, x.id desc limit 1) b,
           (select x.print from public.noon_content_prints x
             where upper(x.sku) = upper(i.sku) and x.last_at > i.submitted_at
             order by x.first_at desc, x.id desc limit 1) a), false)
$$;
revoke all on function app_private.team_print_unchanged(public.team_work_items) from public, anon, authenticated;

-- the submit goes back to the employee: nothing changed on Noon
create or replace function app_private.team_bounce(p_id bigint)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare i public.team_work_items; v_msg text := 'المنتج ما اتغيّرش على نون من ساعة ما اتبعتلك — اتأكد إنك عدّلته وحفظته على نون وسلّم تاني';
begin
  update public.team_work_items set status = case when started_at is null then 'todo' else 'doing' end, bounces = bounces + 1,
                                    returned = true, result = v_msg, checked_at = now(), updated_at = now()
   where id = p_id returning * into i;
  perform app_private.team_event(i, null, 'bounced', v_msg, i.assignee);
end $$;
revoke all on function app_private.team_bounce(bigint) from public, anon, authenticated;

-- the engine: the products to read from Noon's Content API first (submitted content / images items not read since)
create or replace function public.team_print_wanted()
returns table (sku text, partner_sku text, noon_sku text)
language plpgsql stable security definer set search_path = public, app_private as $$
begin
  perform app_private.require_system();
  return query
    select distinct p.sku, btrim(p.partner_sku), n.noon_sku
      from public.team_work_items i
      join public.team_sections s on s.id = i.section_id and s.check_kind in ('content', 'images')
      join public.products p on p.id = i.product_id
      left join lateral (select l.noon_sku from public.noon_listing_status l where upper(l.sku) = upper(p.sku)
                          order by l.checked_at desc nulls last limit 1) n on true
     where coalesce(btrim(p.partner_sku), '') <> ''
       and ((i.status = 'checking' and not exists (select 1 from public.noon_content_prints x
                                                    where upper(x.sku) = upper(p.sku) and x.last_at > i.submitted_at))
            or (i.status = 'queue' and not exists (select 1 from public.noon_content_prints x where upper(x.sku) = upper(p.sku))))
     limit 500;
end $$;
revoke all on function public.team_print_wanted() from public, anon, authenticated;
grant execute on function public.team_print_wanted() to service_role;

-- the engine writes what it read: [{sku, partner_sku, print, title, image_count, attr_count}]
create or replace function public.apply_noon_content_prints(p_rows jsonb)
returns integer language plpgsql security definer set search_path = public, app_private as $$
declare r jsonb; v_last public.noon_content_prints; n int := 0;
begin
  perform app_private.require_system();
  for r in select * from jsonb_array_elements(coalesce(p_rows, '[]')) loop
    continue when coalesce(btrim(r->>'sku'), '') = '' or coalesce(btrim(r->>'print'), '') = '';
    select * into v_last from public.noon_content_prints where upper(sku) = upper(btrim(r->>'sku')) order by first_at desc, id desc limit 1;
    if found and v_last.print = btrim(r->>'print') then
      update public.noon_content_prints set last_at = now() where id = v_last.id;
    else
      insert into public.noon_content_prints (sku, partner_sku, print, title, image_count, attr_count)
      values (btrim(r->>'sku'), nullif(btrim(r->>'partner_sku'), ''), btrim(r->>'print'), left(r->>'title', 300),
              nullif(r->>'image_count', '')::int, nullif(r->>'attr_count', '')::int);
    end if;
    n := n + 1;
  end loop;
  return n;
end $$;
revoke all on function public.apply_noon_content_prints(jsonb) from public, anon, authenticated;
grant execute on function public.apply_noon_content_prints(jsonb) to service_role;

-- =====================================================================
-- the nightly check: short (Noon) and long (sales)
-- =====================================================================
-- a long item's waiting period is over: did it sell?
create or replace function app_private.team_long_eval(p_id bigint)
returns text language plpgsql volatile security definer set search_path = public, app_private as $$
declare i public.team_work_items; s public.team_sections; v_from date; v_to date; v_last date; v_after int; v_before int;
        v_units int; v_lift numeric; v_ok boolean; v_msg text; v_new bigint;
begin
  select * into i from public.team_work_items where id = p_id;
  select * into s from public.team_sections where id = i.section_id;
  v_from := (i.submitted_at at time zone 'Africa/Cairo')::date;
  v_to := v_from + s.wait_days;
  select max(day) into v_last from public.noon_daily_sales;
  -- Noon's sales report comes a day or two late: wait for it (at most 3 days more)
  if coalesce(v_last, date '1900-01-01') < v_to and now() < i.wait_until + interval '3 days' then return null; end if;
  v_after := app_private.team_units(i.sku, v_from, v_to);
  v_before := coalesce(i.sales_before, 0);
  v_units := coalesce(nullif(s.success->>'min_units', '')::int, 1);
  v_lift := coalesce(nullif(s.success->>'min_lift_pct', '')::numeric, 20);
  -- it sold nothing before → one piece is enough; it was selling → sales must rise by the percentage
  v_ok := case when v_before = 0 then v_after >= v_units else v_after >= v_before * (1 + v_lift / 100.0) end;
  v_msg := format('باع %s قطعة في %s أيام بعد التسليم (قبلها %s)', v_after, s.wait_days, v_before);
  update public.team_work_items set sales_after = v_after where id = p_id;
  if v_ok then
    perform app_private.team_confirm(p_id, 'اتحسّن: ' || v_msg, null, null, 'improved');
    return 'improved';
  end if;
  update public.team_work_items set status = 'closed', closed_at = now(), checked_at = now(), outcome = 'not_improved',
                                    result = 'ما اتحسّنش: ' || v_msg, updated_at = now()
   where id = p_id returning * into i;
  perform app_private.team_event(i, null, 'not_improved', 'ما اتحسّنش: ' || v_msg);
  -- still stagnant → back to the same person with another plan
  if exists (select 1 from public.product_movement mv where mv.product_id = i.product_id and mv.stag_status in ('high', 'medium', 'mild')) then
    v_new := app_private.team_add_item(s.id, i.product_id,
               'المرة اللي فاتت ما اتحسّنش (' || v_msg || '). جرّب خطوة مختلفة: السعر، الصور، أو إعلان',
               '{}', null, null,
               case when i.assignee is not null and app_private.team_works_in(i.assignee, s.id)
                         and not app_private.team_off(i.assignee, app_private.cairo_today()) then i.assignee end,
               false, null);
    if v_new is not null and (select assignee from public.team_work_items where id = v_new) is null then
      perform app_private.team_apply_rules(array[v_new], 'instant');
    end if;
  end if;
  return 'not_improved';
end $$;
revoke all on function app_private.team_long_eval(bigint) from public, anon, authenticated;

create or replace function app_private.team_work_check()
returns jsonb language plpgsql volatile security definer set search_path = public, app_private as $$
declare i public.team_work_items; s public.team_sections; c record; o jsonb := app_private.team_opts(); v_new bigint; v_r text;
        v_grace interval;
        v_bbdays interval := make_interval(days => coalesce((o->>'buybox_days')::int, 3));
        n_ok int := 0; n_back int := 0; n_human int := 0; n_bounce int := 0; n_unrev int := 0; n_better int := 0; n_worse int := 0;
begin
  for i in select * from public.team_work_items where status = 'checking' order by id for update skip locked loop
    select * into s from public.team_sections where id = i.section_id;
    v_grace := make_interval(days => coalesce(s.review_days, (o->>'grace_days')::int, 2));
    -- pressed «سلّمت» but the content on Noon is exactly as it was: back to the employee
    if s.check_kind in ('content', 'images') and app_private.team_print_unchanged(i) then
      perform app_private.team_bounce(i.id);
      n_bounce := n_bounce + 1;
      continue;
    end if;
    c := app_private.team_check_item(i);
    -- Noon's listing / content must have been read after the submit to count as verified
    if c.ok and (c.fresh or s.check_kind not in ('listing', 'content', 'images')) then
      perform app_private.team_confirm(i.id, c.msg, null, null, 'verified');
      n_ok := n_ok + 1;
      if c.spawn is not null then   -- fixed, but Noon now shows another kind of problem: a new item there
        v_new := app_private.team_add_item((select id from public.team_sections where code = c.spawn and active), i.product_id,
                                           'ظهرت بعد ما «' || s.name || '» اتأكد', '{}', null, null, null, i.urgent, null);
        if v_new is not null then perform app_private.team_apply_rules(array[v_new], 'instant'); end if;
      end if;
    elsif s.check_kind = 'buybox' and now() - i.submitted_at >= v_bbdays then
      update public.team_work_items set status = 'review', result = c.msg, checked_at = now(), updated_at = now()
       where id = i.id returning * into i;
      perform app_private.team_event(i, null, 'to_review', 'الـ Buy Box مارجعش 100% في ' || extract(day from v_bbdays) || ' أيام: ' || c.msg);
      n_human := n_human + 1;
    elsif c.fresh and now() - i.submitted_at >= v_grace then
      perform app_private.team_return(i.id, c.msg, null);
      n_back := n_back + 1;
    elsif s.check_kind = 'restock' and not c.fresh then
      update public.team_work_items set status = 'review', result = c.msg, checked_at = now(), updated_at = now()
       where id = i.id returning * into i;
      perform app_private.team_event(i, null, 'to_review', 'الموقع مقدرش يتأكد لوحده: ' || coalesce(c.msg, ''));
      n_human := n_human + 1;
    elsif not c.fresh and now() - i.submitted_at >= v_grace then
      -- Noon didn't answer in time (or doesn't give us this product): closed, counted, marked as not reviewed
      perform app_private.team_confirm(i.id, 'اتقفلت بدون مراجعة: نون مارجّعش نتيجة في ' || extract(day from v_grace) || ' يوم'
                                             || coalesce(' (' || c.msg || ')', ''), null, null, 'unreviewed');
      n_unrev := n_unrev + 1;
    elsif c.msg is distinct from i.result then
      update public.team_work_items set result = c.msg, checked_at = now() where id = i.id;
    end if;
  end loop;

  for i in select * from public.team_work_items where status = 'waiting' and wait_until <= now() order by id for update skip locked loop
    v_r := app_private.team_long_eval(i.id);
    if v_r = 'improved' then n_better := n_better + 1; elsif v_r = 'not_improved' then n_worse := n_worse + 1; end if;
  end loop;
  return jsonb_build_object('confirmed', n_ok, 'returned', n_back, 'to_review', n_human, 'bounced', n_bounce,
                            'unreviewed', n_unrev, 'improved', n_better, 'not_improved', n_worse);
end $$;
revoke all on function app_private.team_work_check() from public, anon, authenticated;

-- liquidation is long now: what was waiting for its price check waits for its sales instead
update public.team_work_items i
   set status = 'waiting', wait_until = i.submitted_at + interval '7 days',
       sales_before = app_private.team_units(i.sku, (i.submitted_at at time zone 'Africa/Cairo')::date - 7,
                                             (i.submitted_at at time zone 'Africa/Cairo')::date)
  from public.team_sections s
 where s.id = i.section_id and s.code = 'liquidation' and i.status = 'checking' and i.submitted_at is not null;

-- =====================================================================
-- automatic items: + the stagnant products
-- =====================================================================
create or replace function app_private.team_auto_create()
returns int language plpgsql volatile security definer set search_path = public, app_private as $$
declare s public.team_sections; r record; v_batch bigint; v_id bigint; v_n int := 0;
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
         where s.code = 'price' and pp.margin_now < app_private.loss_margin()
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
        union all
        -- stagnant with stock on Noon (high / medium); not again for 14 days after one that improved
        select p.id, format('%s — مباعش من %s يوم، والمخزون على نون %s', app_private.movement_label('stag', mv.stag_status),
                            coalesce(mv.days_no_sale::text, '؟'), coalesce(n.net_stock, o.stock_fbn_net)), '{}'
          from public.product_movement mv join public.products p on p.id = mv.product_id
          join public.noon_offers o on o.sku = p.sku and o.listed
          left join lateral (select y.net_stock from public.noon_listing_status y where upper(y.sku) = upper(p.sku)
                              order by y.checked_at desc nulls last limit 1) n on true
         where s.code = 'stagnant' and mv.stag_status in ('high', 'medium') and coalesce(n.net_stock, o.stock_fbn_net, 0) > 0
           and not exists (select 1 from public.team_work_items w where w.section_id = s.id and w.product_id = p.id
                             and w.confirmed_at > now() - interval '14 days')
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
      if v_id is not null then v_n := v_n + 1; end if;
    end loop;
  end loop;
  return v_n;
end $$;
revoke all on function app_private.team_auto_create() from public, anon, authenticated;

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
           auto_create = case when code in ('rejection', 'content', 'images', 'price', 'buybox', 'cost', 'stagnant')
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

-- the cycle of a section: {term, review_days, wait_days, min_units, min_lift_pct, fill_mode, distribute}
create or replace function public.team_section_cycle_save(p_id bigint, p jsonb)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare s public.team_sections;
begin
  perform app_private.team_require_manager();
  select * into s from public.team_sections where id = p_id;
  if not found then raise exception 'القسم مش موجود' using errcode = 'P0002'; end if;
  if p ? 'term' and p->>'term' not in ('short', 'long') then raise exception 'نوع القسم قصير أو طويل' using errcode = '22023'; end if;
  if coalesce(p->>'review_days', '') ~ '^[0-9]+$' and (p->>'review_days')::int not between 1 and 30 then
    raise exception 'مدة مراجعة نون من 1 لـ 30 يوم' using errcode = '22023';
  end if;
  if coalesce(p->>'wait_days', '') ~ '^[0-9]+$' and (p->>'wait_days')::int not between 1 and 90 then
    raise exception 'فترة الانتظار من 1 لـ 90 يوم' using errcode = '22023';
  end if;
  if coalesce(p->>'min_lift_pct', '') ~ '^[0-9.]+$' and (p->>'min_lift_pct')::numeric not between 0 and 1000 then
    raise exception 'نسبة الزيادة من 0 لـ 1000%%' using errcode = '22023';
  end if;
  if p ? 'fill_mode' and p->>'fill_mode' not in ('order', 'even') then raise exception 'الطريقة بالترتيب أو بالتساوي' using errcode = '22023'; end if;
  update public.team_sections set
    term = coalesce(nullif(p->>'term', ''), term),
    review_days = case when p ? 'review_days' then nullif(p->>'review_days', '')::int else review_days end,
    wait_days = coalesce(nullif(p->>'wait_days', '')::int, wait_days),
    success = success || jsonb_strip_nulls(jsonb_build_object(
      'min_units', case when coalesce(p->>'min_units', '') ~ '^[0-9]+$' then greatest((p->>'min_units')::int, 1) end,
      'min_lift_pct', case when coalesce(p->>'min_lift_pct', '') ~ '^[0-9.]+$' then (p->>'min_lift_pct')::numeric end)),
    fill_mode = coalesce(nullif(p->>'fill_mode', ''), fill_mode),
    distribute = coalesce((p->>'distribute')::boolean, distribute)
   where id = p_id;
end $$;
revoke all on function public.team_section_cycle_save(bigint, jsonb) from public, anon;
grant execute on function public.team_section_cycle_save(bigint, jsonb) to authenticated;

-- an employee's place in the section's order and their daily cap there (null = not handed out by the section)
create or replace function public.team_section_member_cap(p_section bigint, p_user uuid, p_sort int, p_daily_cap int)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
begin
  perform app_private.team_require_manager();
  if p_daily_cap is not null and p_daily_cap not between 1 and 10000 then
    raise exception 'السعة اليومية من 1 لـ 10000' using errcode = '22023';
  end if;
  update public.team_section_members set sort = coalesce(p_sort, sort), daily_cap = p_daily_cap
   where section_id = p_section and user_id = p_user;
  if not found then raise exception 'الشخص ده مش في القسم — ضيفه الأول' using errcode = 'P0002'; end if;
end $$;
revoke all on function public.team_section_member_cap(bigint, uuid, int, int) from public, anon;
grant execute on function public.team_section_member_cap(bigint, uuid, int, int) to authenticated;

-- managers: give products to another owner (null = no owner)
create or replace function public.team_owner_set(p_skus text[], p_user uuid)
returns int language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_n int;
begin
  perform app_private.team_require_manager();
  if p_user is not null and not app_private.team_can(p_user, 'team_work') then
    raise exception 'الشخص ده مش معاه صلاحية يستلم مهام' using errcode = '22023';
  end if;
  if p_user is null then
    delete from public.team_product_owners o using public.products p
     where p.id = o.product_id and (upper(p.sku) = any (select upper(btrim(x)) from unnest(p_skus) x)
                                    or upper(btrim(p.partner_sku)) = any (select upper(btrim(x)) from unnest(p_skus) x));
  else
    insert into public.team_product_owners (product_id, user_id, source)
    select p.id, p_user, 'manual' from public.products p
     where upper(p.sku) = any (select upper(btrim(x)) from unnest(p_skus) x)
        or upper(btrim(p.partner_sku)) = any (select upper(btrim(x)) from unnest(p_skus) x)
    on conflict (product_id) do update set user_id = excluded.user_id, since = now(), source = 'manual';
  end if;
  get diagnostics v_n = row_count;
  return v_n;
end $$;
revoke all on function public.team_owner_set(text[], uuid) from public, anon;
grant execute on function public.team_owner_set(text[], uuid) to authenticated;

-- =====================================================================
-- reads: sections (+ order, caps, the KPI settings) and the item row (+ outcome, owner …)
-- =====================================================================
create or replace function public.team_sections_info()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.team_actor(false);
begin
  return jsonb_build_object(
    'sections', coalesce((select jsonb_agg(to_jsonb(s) || jsonb_build_object(
        'members', coalesce((select jsonb_agg(jsonb_build_object('user', m.user_id, 'role', m.role, 'sort', m.sort, 'daily_cap', m.daily_cap)
                                              order by m.sort, m.user_id)
                               from public.team_section_members m where m.section_id = s.id), '[]'),
        'open', (select count(*) from public.team_work_items i where i.section_id = s.id and i.status not in ('confirmed', 'closed')),
        'queue', (select count(*) from public.team_work_items i where i.section_id = s.id and i.status = 'queue'))
        order by s.sort, s.id) from public.team_sections s), '[]'),
    'team', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', coalesce(nullif(btrim(p.full_name), ''), p.email),
                                                         'away', p.team_away, 'off', app_private.team_off(p.id, app_private.cairo_today()),
                                                         'capacity', p.team_capacity,
                                                         'can_work', app_private.team_can(p.id, 'team_work'),
                                                         'manager', app_private.team_can(p.id, 'team_manage'),
                                                         'owns', (select count(*) from public.team_product_owners o where o.user_id = p.id))
                                      order by coalesce(nullif(btrim(p.full_name), ''), p.email))
                        from public.profiles p where p.active and p.role <> 'viewer'), '[]'),
    'opts', app_private.team_opts(),
    'kpi', app_private.team_kpi_opts(),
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
returns jsonb language sql stable security definer set search_path = public, app_private as $$
  select jsonb_build_object('id', i.id, 'batch_id', i.batch_id, 'section_id', i.section_id, 'product_id', i.product_id,
           'sku', i.sku, 'product_name', p.product_name, 'partner_sku', p.partner_sku, 'reason', i.reason, 'target', i.target,
           'before', i.before, 'after', i.after, 'status', i.status, 'assignee', i.assignee, 'rule_id', i.rule_id, 'urgent', i.urgent,
           'due_at', i.due_at, 'attempt', i.attempt, 'returns', i.returns, 'returned', i.returned, 'escalated', i.escalated,
           'result', i.result, 'hold_reason', i.hold_reason, 'hold_at', i.hold_at, 'held_ms', i.held_ms,
           'cycle_start', i.cycle_start, 'assigned_at', i.assigned_at, 'started_at', i.started_at,
           'submitted_at', i.submitted_at, 'checked_at', i.checked_at, 'confirmed_at', i.confirmed_at,
           'closed_at', i.closed_at, 'quality', i.quality, 'created_by', i.created_by, 'created_at', i.created_at,
           'outcome', i.outcome, 'on_time', i.on_time, 'bounces', i.bounces, 'cover_for', i.cover_for,
           'wait_until', i.wait_until, 'sales_before', i.sales_before, 'sales_after', i.sales_after, 'audit', i.audit,
           'owner', (select o.user_id from public.team_product_owners o where o.product_id = i.product_id),
           'note', b.note, 'section_name', (select s.name from public.team_sections s where s.id = i.section_id))
    from public.products p left join public.team_work_batches b on b.id = i.batch_id
   where p.id = i.product_id
$$;
revoke all on function app_private.team_item_row(public.team_work_items) from public, anon, authenticated;

-- =====================================================================
-- the weekly sample (the manager reviews it for every section)
-- =====================================================================
-- picked on the first run of the week (Saturday): pct % of last week's closed items, the unreviewed ones on their own
create or replace function app_private.team_audit_pick(p_force boolean default false)
returns int language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_today date := app_private.cairo_today(); v_week date; v_pct numeric; v_n int;
begin
  v_week := v_today - ((extract(dow from v_today)::int + 1) % 7);    -- the last Saturday (or today)
  if not p_force and exists (select 1 from public.team_audit_samples where week = v_week) then return 0; end if;
  v_pct := greatest(least(coalesce((app_private.team_kpi_opts()->>'sample_pct')::numeric, 10), 100), 1) / 100;
  with pool as (
    select i.id, (i.outcome = 'unreviewed') unrev
      from public.team_work_items i
     where i.outcome in ('verified', 'unreviewed', 'approved', 'improved', 'not_improved') and i.assignee is not null
       and coalesce(i.confirmed_at, i.closed_at) >= (v_week - 7 + time '00:00') at time zone 'Africa/Cairo'
       and coalesce(i.confirmed_at, i.closed_at) < (v_week + time '00:00') at time zone 'Africa/Cairo'
       and not exists (select 1 from public.team_audit_samples a where a.item_id = i.id)),
  ranked as (select id, unrev, row_number() over (partition by unrev order by random()) rn,
                    count(*) over (partition by unrev) total from pool)
  insert into public.team_audit_samples (week, item_id)
  select v_week, id from ranked where rn <= ceil(total * v_pct)
  on conflict (item_id) do nothing;
  get diagnostics v_n = row_count;
  return v_n;
end $$;
revoke all on function app_private.team_audit_pick(boolean) from public, anon, authenticated;

create or replace function public.team_audit_list(p_weeks int default 4)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
begin
  perform app_private.team_require_manager();
  return coalesce((
    select jsonb_agg(app_private.team_item_row(i) || jsonb_build_object(
             'sample_id', a.id, 'week', a.week, 'verdict', a.verdict, 'sample_note', a.note, 'reviewed_at', a.reviewed_at,
             'reviewed_by', a.reviewed_by) order by (a.verdict is null) desc, a.week desc, a.id)
      from public.team_audit_samples a join public.team_work_items i on i.id = a.item_id
     where a.week >= app_private.cairo_today() - greatest(coalesce(p_weeks, 4), 1) * 7 or a.verdict is null), '[]');
end $$;
revoke all on function public.team_audit_list(int) from public, anon;
grant execute on function public.team_audit_list(int) to authenticated;

-- ok, or bad: the item goes back to the employee and counts against them (a written reason is required)
create or replace function public.team_audit_decide(p_sample bigint, p_ok boolean, p_note text default null)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.team_require_manager(); a public.team_audit_samples; i public.team_work_items;
        v_note text := nullif(btrim(coalesce(p_note, '')), '');
begin
  select * into a from public.team_audit_samples where id = p_sample for update;
  if not found then raise exception 'العينة مش موجودة' using errcode = 'P0002'; end if;
  if not p_ok and v_note is null then raise exception 'اكتب إيه اللي مش مظبوط' using errcode = '22023'; end if;
  update public.team_audit_samples set verdict = case when p_ok then 'ok' else 'bad' end, note = left(v_note, 1000),
                                       reviewed_by = v_me, reviewed_at = now() where id = p_sample;
  update public.team_work_items set audit = case when p_ok then 'ok' else 'bad' end where id = a.item_id returning * into i;
  perform app_private.team_event(i, v_me, case when p_ok then 'audit_ok' else 'audit_bad' end, v_note);
  -- bad: back to the employee (unless the same product is already open in that section)
  if not p_ok and i.status in ('confirmed', 'closed')
     and not exists (select 1 from public.team_work_items x where x.section_id = i.section_id and x.product_id = i.product_id
                       and x.status not in ('confirmed', 'closed')) then
    update public.team_work_items set status = 'checking', confirmed_at = null, closed_at = null where id = i.id;
    perform app_private.team_return(i.id, 'مراجعة العينة: ' || v_note, v_me);
  end if;
end $$;
revoke all on function public.team_audit_decide(bigint, boolean, text) from public, anon;
grant execute on function public.team_audit_decide(bigint, boolean, text) to authenticated;

-- =====================================================================
-- KPI
-- =====================================================================
-- attendance from HR for one person between two days (only days that are over): absent and late days → a score
create or replace function app_private.team_attendance(p uuid, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare e public.hr_employees; sh public.hr_shifts; st public.hr_settings; k jsonb := app_private.team_kpi_opts();
        v_start time; v_grace int; v_days int[]; d date; v_pin text; v_first timestamp;
        n_work int := 0; n_abs int := 0; n_late int := 0; v_to date := least(p_to, app_private.cairo_today() - 1);
begin
  select * into e from public.hr_employees where profile_id = p and active;
  if not found then return null; end if;
  select * into sh from public.hr_shifts where id = e.shift_id;
  select * into st from public.hr_settings where id = 1;
  v_start := coalesce(e.custom_start, sh.start_time, time '09:00');
  v_grace := coalesce(e.custom_grace, sh.grace_minutes, 15);
  v_days := coalesce(nullif(e.custom_work_days, '{}'), nullif(sh.work_days, '{}'),
                     array(select x from unnest(array[0, 1, 2, 3, 4, 5, 6]) x where not x = any (coalesce(st.weekend_days, '{5}'))));
  v_pin := coalesce(nullif(btrim(e.device_user_id), ''), e.code);
  for d in select g::date from generate_series(greatest(p_from, coalesce(e.hire_date, p_from)), v_to, interval '1 day') g loop
    continue when not extract(dow from d)::int = any (v_days);
    continue when exists (select 1 from public.hr_holidays h where h.day = d);
    continue when exists (select 1 from public.hr_requests r where r.employee_id = e.id and r.status = 'approved'
                            and r.type not in ('late', 'early') and d between r.start_date and r.end_date);
    continue when exists (select 1 from public.hr_exceptions x where x.employee_id = e.id and x.day = d);
    n_work := n_work + 1;
    select min(pu.punched_at) into v_first from public.hr_punches pu
     where pu.device_user_id = v_pin and (e.device_sn is null or pu.device_sn = e.device_sn)
       and pu.punched_at >= d and pu.punched_at < d + 1;
    if v_first is null then
      n_abs := n_abs + 1;
    elsif v_first::time > v_start + make_interval(mins => v_grace)
          and not exists (select 1 from public.hr_requests r where r.employee_id = e.id and r.status = 'approved'
                            and r.type = 'late' and d between r.start_date and r.end_date) then
      n_late := n_late + 1;
    end if;
  end loop;
  return jsonb_build_object('work_days', n_work, 'absent', n_abs, 'late', n_late,
    'score', case when n_work = 0 then null
                  else greatest(0, 100 - n_abs * coalesce((k->>'absence_penalty')::numeric, 10)
                                       - n_late * coalesce((k->>'late_penalty')::numeric, 3)) end);
end $$;
revoke all on function app_private.team_attendance(uuid, date, date) from public, anon, authenticated;

-- one person's KPI between two days (Cairo), from the items closed with evidence
create or replace function app_private.team_kpi_calc(p uuid, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare k jsonb := app_private.team_kpi_opts(); w jsonb; v_a timestamptz; v_b timestamptz; v_cap int; v_days int;
        n_success int; n_unrev int; n_closed_q int; n_first int; n_sub int; n_ontime int; n_better int; n_worse int;
        n_bounced int; n_back int; n_audit_bad int;
        c_ach numeric; c_q numeric; c_t numeric; c_imp numeric; c_att numeric; v_att jsonb; v_sum numeric := 0; v_wsum numeric := 0;
        v_last date := least(p_to, app_private.cairo_today());
begin
  w := k->'weights';
  v_a := (p_from + time '00:00') at time zone 'Africa/Cairo';
  v_b := (p_to + 1 + time '00:00') at time zone 'Africa/Cairo';
  v_cap := coalesce((select sum(m.daily_cap) from public.team_section_members m where m.user_id = p and m.daily_cap is not null),
                    (select team_capacity from public.profiles where id = p), 8);
  -- work days the person could work: the company's calendar, minus official holidays and their own leave
  select count(*) into v_days
    from generate_series(p_from, v_last, interval '1 day') g
   where (app_private.work_hours()->'days') @> to_jsonb(extract(dow from g)::int)
     and not exists (select 1 from public.hr_holidays h where h.day = g::date)
     and not exists (select 1 from public.hr_requests r join public.hr_employees e on e.id = r.employee_id
                      where e.profile_id = p and r.status = 'approved' and r.type in ('annual', 'casual', 'sick', 'unpaid', 'mission')
                        and g::date between r.start_date and r.end_date);
  with done as (
    select i.* from public.team_work_items i
     where i.assignee = p and i.outcome in ('verified', 'unreviewed', 'approved', 'improved', 'not_improved')
       and coalesce(i.confirmed_at, i.closed_at) >= v_a and coalesce(i.confirmed_at, i.closed_at) < v_b)
  select count(*) filter (where outcome in ('verified', 'unreviewed', 'approved', 'improved')),
         count(*) filter (where outcome = 'unreviewed'),
         count(*) filter (where outcome <> 'unreviewed'),
         count(*) filter (where outcome <> 'unreviewed' and returns = 0 and bounces = 0 and audit is distinct from 'bad'),
         count(*) filter (where outcome = 'improved'), count(*) filter (where outcome = 'not_improved'),
         count(*) filter (where audit = 'bad')
    into n_success, n_unrev, n_closed_q, n_first, n_better, n_worse, n_audit_bad from done;
  select count(*), count(*) filter (where on_time) into n_sub, n_ontime from public.team_work_items
   where assignee = p and submitted_at >= v_a and submitted_at < v_b and on_time is not null;
  select count(*) filter (where e.kind = 'bounced'), count(*) filter (where e.kind in ('return', 'escalated'))
    into n_bounced, n_back
    from public.team_work_events e join public.team_work_items i on i.id = e.item_id
   where i.assignee = p and e.created_at >= v_a and e.created_at < v_b;

  c_ach := case when v_days > 0 then least(100, round(n_success * 100.0 / (v_cap * v_days), 1)) end;
  c_q   := case when n_closed_q > 0 then round(n_first * 100.0 / n_closed_q, 1) end;
  c_t   := case when n_sub > 0 then round(n_ontime * 100.0 / n_sub, 1) end;
  c_imp := case when n_better + n_worse > 0 then round(n_better * 100.0 / (n_better + n_worse), 1) end;
  v_att := app_private.team_attendance(p, p_from, p_to);
  c_att := (v_att->>'score')::numeric;
  -- the score: weighted average of the parts that have data
  if c_ach is not null then v_sum := v_sum + c_ach * (w->>'achievement')::numeric; v_wsum := v_wsum + (w->>'achievement')::numeric; end if;
  if c_q   is not null then v_sum := v_sum + c_q   * (w->>'quality')::numeric;     v_wsum := v_wsum + (w->>'quality')::numeric; end if;
  if c_t   is not null then v_sum := v_sum + c_t   * (w->>'on_time')::numeric;     v_wsum := v_wsum + (w->>'on_time')::numeric; end if;
  if c_imp is not null then v_sum := v_sum + c_imp * (w->>'impact')::numeric;      v_wsum := v_wsum + (w->>'impact')::numeric; end if;
  if c_att is not null then v_sum := v_sum + c_att * (w->>'attendance')::numeric;  v_wsum := v_wsum + (w->>'attendance')::numeric; end if;
  return jsonb_build_object(
    'from', p_from, 'to', p_to, 'capacity', v_cap, 'work_days', v_days,
    'achievement', c_ach, 'quality', c_q, 'on_time', c_t, 'impact', c_imp, 'attendance', c_att,
    'score', case when v_wsum > 0 then round(v_sum / v_wsum, 1) end,
    'counts', jsonb_build_object('success', n_success, 'unreviewed', n_unrev, 'first_ok', n_first, 'judged', n_closed_q,
                                 'submitted', n_sub, 'on_time', n_ontime, 'improved', n_better, 'not_improved', n_worse,
                                 'bounced', n_bounced, 'returned', n_back, 'audit_bad', n_audit_bad),
    'hr', v_att);
end $$;
revoke all on function app_private.team_kpi_calc(uuid, date, date) from public, anon, authenticated;

-- today's numbers (no score): what was closed, submitted, returned, what is open and late now
create or replace function app_private.team_kpi_today(p uuid)
returns jsonb language sql stable security definer set search_path = public, app_private as $$
  with b as (select (app_private.cairo_today() + time '00:00') at time zone 'Africa/Cairo' a)
  select jsonb_build_object(
    'closed', (select count(*) from public.team_work_items i, b where i.assignee = p and i.confirmed_at >= b.a
                 and i.outcome in ('verified', 'unreviewed', 'approved', 'improved')),
    'submitted', (select count(*) from public.team_work_items i, b where i.assignee = p and i.submitted_at >= b.a),
    'returned', (select count(*) from public.team_work_events e join public.team_work_items i on i.id = e.item_id, b
                  where i.assignee = p and e.created_at >= b.a and e.kind in ('return', 'escalated', 'bounced')),
    'open', (select count(*) from public.team_work_items i where i.assignee = p and i.status in ('todo', 'doing', 'hold')),
    'waiting', (select count(*) from public.team_work_items i where i.assignee = p and i.status in ('checking', 'waiting', 'review')),
    'late', (select count(*) from public.team_work_items i join public.team_sections s on s.id = i.section_id
              where i.assignee = p and i.status in ('todo', 'doing')
                and case when i.due_at is not null then now() > i.due_at + make_interval(secs => i.held_ms / 1000.0)
                         else app_private.work_ms(coalesce(i.cycle_start, i.assigned_at, i.created_at), now()) - i.held_ms
                              > s.sla_hours::bigint * 3600000 end),
    'capacity', coalesce((select sum(m.daily_cap) from public.team_section_members m where m.user_id = p and m.daily_cap is not null),
                         (select team_capacity from public.profiles where id = p)))
$$;
revoke all on function app_private.team_kpi_today(uuid) from public, anon, authenticated;

-- who gets a KPI: active, may work on items
create or replace function app_private.team_kpi_people()
returns table (id uuid, name text) language sql stable security definer set search_path = public, app_private as $$
  select p.id, coalesce(nullif(btrim(p.full_name), ''), p.email) from public.profiles p
   where p.active and app_private.team_can(p.id, 'team_work')
   order by 2
$$;
revoke all on function app_private.team_kpi_people() from public, anon, authenticated;

-- freeze last month (the first run of a month); p_month = any day of the month to freeze
create or replace function app_private.team_kpi_freeze(p_month date default null)
returns int language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_m date := date_trunc('month', coalesce(p_month, app_private.cairo_today() - interval '1 month'))::date; v_n int;
begin
  if exists (select 1 from public.team_kpi_months where month = v_m) then return 0; end if;
  insert into public.team_kpi_months (month, user_id, score, data)
  select v_m, x.id, (c->>'score')::numeric, c
    from app_private.team_kpi_people() x
   cross join lateral (select app_private.team_kpi_calc(x.id, v_m, (v_m + interval '1 month')::date - 1) c) k
   where exists (select 1 from public.team_work_items i where i.assignee = x.id
                   and (i.assigned_at < (v_m + interval '1 month') or i.created_at < (v_m + interval '1 month')));
  get diagnostics v_n = row_count;
  return v_n;
end $$;
revoke all on function app_private.team_kpi_freeze(date) from public, anon, authenticated;

-- mine: today, this month, the months before
create or replace function public.team_kpi_me()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.team_actor(false); v_m date := date_trunc('month', app_private.cairo_today())::date;
begin
  return jsonb_build_object(
    'today', app_private.team_kpi_today(v_me),
    'month', app_private.team_kpi_calc(v_me, v_m, app_private.cairo_today()),
    'months', coalesce((select jsonb_agg(jsonb_build_object('month', k.month, 'score', k.score, 'data', k.data) order by k.month desc)
                          from (select * from public.team_kpi_months where user_id = v_me order by month desc limit 12) k), '[]'),
    'weights', app_private.team_kpi_opts()->'weights',
    'rank', case when coalesce((app_private.team_kpi_opts()->>'rank_for_all')::boolean, false) then (
      select x.rn from (select y.id, row_number() over (order by (app_private.team_kpi_calc(y.id, v_m, app_private.cairo_today())->>'score')::numeric desc nulls last) rn
                          from app_private.team_kpi_people() y) x where x.id = v_me) end);
end $$;
revoke all on function public.team_kpi_me() from public, anon;
grant execute on function public.team_kpi_me() to authenticated;

-- the team's KPI for a month (managers): this month live, a past month as it was frozen
create or replace function public.team_kpi_team(p_month date default null)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_m date := date_trunc('month', coalesce(p_month, app_private.cairo_today()))::date; v_live boolean;
begin
  perform app_private.team_require_manager();
  v_live := v_m = date_trunc('month', app_private.cairo_today())::date
            or not exists (select 1 from public.team_kpi_months where month = v_m);
  return jsonb_build_object('month', v_m, 'live', v_live, 'weights', app_private.team_kpi_opts()->'weights',
    'people', coalesce((
      select jsonb_agg(r order by (r->>'score')::numeric desc nulls last, r->>'name')
        from (select jsonb_build_object('user', x.id, 'name', x.name, 'today', app_private.team_kpi_today(x.id))
                     || case when v_live then app_private.team_kpi_calc(x.id, v_m, least((v_m + interval '1 month')::date - 1, app_private.cairo_today()))
                             else coalesce((select k.data from public.team_kpi_months k where k.month = v_m and k.user_id = x.id), '{}') end
                     || jsonb_build_object('trend', coalesce((
                          select jsonb_agg(jsonb_build_object('month', k.month, 'score', k.score) order by k.month)
                            from (select * from public.team_kpi_months k2 where k2.user_id = x.id and k2.month < v_m
                                   order by k2.month desc limit 6) k), '[]')) r
                from app_private.team_kpi_people() x) z), '[]'));
end $$;
revoke all on function public.team_kpi_team(date) from public, anon;
grant execute on function public.team_kpi_team(date) to authenticated;

create or replace function public.team_kpi_settings_save(p jsonb)
returns jsonb language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.team_require_manager(); v jsonb := app_private.team_kpi_opts(); w jsonb; k text; v_sum numeric := 0;
begin
  if jsonb_typeof(p->'weights') = 'object' then
    w := v->'weights';
    foreach k in array array['achievement', 'quality', 'on_time', 'impact', 'attendance'] loop
      if coalesce(p->'weights'->>k, '') ~ '^[0-9]+(\.[0-9]+)?$' then w := w || jsonb_build_object(k, (p->'weights'->>k)::numeric); end if;
      v_sum := v_sum + (w->>k)::numeric;
    end loop;
    if v_sum <> 100 then raise exception 'مجموع الأوزان لازم يكون 100 (دلوقتي %)', v_sum using errcode = '22023'; end if;
    v := v || jsonb_build_object('weights', w);
  end if;
  foreach k in array array['absence_penalty', 'late_penalty', 'sample_pct', 'absence_alert', 'late_alert'] loop
    if coalesce(p->>k, '') ~ '^[0-9]+(\.[0-9]+)?$' then
      if (p->>k)::numeric > 100 then raise exception 'القيمة لازم تكون 100 أو أقل' using errcode = '22023'; end if;
      v := v || jsonb_build_object(k, (p->>k)::numeric);
    end if;
  end loop;
  if jsonb_typeof(p->'rank_for_all') = 'boolean' then v := v || jsonb_build_object('rank_for_all', p->'rank_for_all'); end if;
  insert into public.app_settings (key, value, updated_by) values ('team_kpi', v, v_me)
  on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
  return v;
end $$;
revoke all on function public.team_kpi_settings_save(jsonb) from public, anon;
grant execute on function public.team_kpi_settings_save(jsonb) to authenticated;

-- =====================================================================
-- the manager's dashboard: tasks by section, late, waiting for the manager, attendance alerts, HR waiting
-- =====================================================================
create or replace function public.team_manager_board()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.team_require_manager(); k jsonb := app_private.team_kpi_opts();
        v_m date := date_trunc('month', app_private.cairo_today())::date;
begin
  return jsonb_build_object(
    'sections', coalesce((
      select jsonb_agg(to_jsonb(z) - 'sort' order by z.sort, z.id) from (
        select s.id, s.name, s.term, s.distribute, s.sort,
               count(*) filter (where i.status = 'queue') queue,
               count(*) filter (where i.status in ('todo', 'doing', 'hold')) open,
               count(*) filter (where i.status = 'checking') checking,
               count(*) filter (where i.status = 'waiting') waiting,
               count(*) filter (where i.status = 'review') review,
               count(*) filter (where i.status = 'review' and i.escalated) escalated,
               count(*) filter (where i.status in ('todo', 'doing') and
                          case when i.due_at is not null then now() > i.due_at + make_interval(secs => i.held_ms / 1000.0)
                               else app_private.work_ms(coalesce(i.cycle_start, i.assigned_at, i.created_at), now()) - i.held_ms
                                    > s.sla_hours::bigint * 3600000 end) late,
               (select count(*) from public.team_work_items x where x.section_id = s.id
                  and x.outcome in ('verified', 'unreviewed', 'approved', 'improved') and x.confirmed_at > now() - interval '30 days') closed_30
          from public.team_sections s
          left join public.team_work_items i on i.section_id = s.id and i.status not in ('confirmed', 'closed')
         where s.active group by s.id) z), '[]'),
    'audit_pending', (select count(*) from public.team_audit_samples where verdict is null),
    'attendance', coalesce((
      select jsonb_agg(jsonb_build_object('user', x.id, 'name', x.name) || a
                       || jsonb_build_object('alert', coalesce((a->>'absent')::int, 0) >= coalesce((k->>'absence_alert')::int, 2)
                                                      or coalesce((a->>'late')::int, 0) >= coalesce((k->>'late_alert')::int, 3))
                       order by coalesce((a->>'absent')::int, 0) desc, coalesce((a->>'late')::int, 0) desc)
        from app_private.team_kpi_people() x
       cross join lateral (select app_private.team_attendance(x.id, v_m, app_private.cairo_today()) a) z
       where a is not null), '[]'),
    'hr_pending', case when app_private.hr_is_manager() then (select count(*) from public.hr_requests where status = 'pending') end,
    'owners', (select count(*) from public.team_product_owners));
end $$;
revoke all on function public.team_manager_board() from public, anon;
grant execute on function public.team_manager_board() to authenticated;

-- =====================================================================
-- once a day: items, assignment, the weekly sample, last month's KPI
-- =====================================================================
create or replace function app_private.team_daily(p_force boolean default false)
returns jsonb language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_today date := app_private.cairo_today(); v_created int; v_assigned int; v_sample int; v_frozen int;
begin
  perform app_private.team_leave_sync();   -- 0096: every tick, a leave that starts, ends or gets approved shows at once
  if not p_force and coalesce((select value #>> '{}' from public.app_settings where key = 'team_daily_last'), '') = v_today::text then
    return null;
  end if;
  insert into public.app_settings (key, value) values ('team_daily_last', to_jsonb(v_today::text))
  on conflict (key) do update set value = excluded.value, updated_at = now();
  v_created := app_private.team_auto_create();
  select count(*) into v_assigned from app_private.team_apply_rules(null, 'daily');
  v_sample := app_private.team_audit_pick();
  v_frozen := app_private.team_kpi_freeze();
  return jsonb_build_object('created', v_created, 'assigned', v_assigned, 'sampled', v_sample, 'kpi_frozen', v_frozen);
end $$;
revoke all on function app_private.team_daily(boolean) from public, anon, authenticated;
