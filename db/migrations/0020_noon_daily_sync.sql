-- =====================================================================
-- Noon Smart Cost Catalog — 0020: daily Noon sync (read-only from Noon)
--
-- Owner decisions (2026-11-30):
--   * Daily sync with Noon: every SKU, stock, sales of every product, Buy Box, account details.
--   * Never the barcode from Noon (the catalog part goes through import_noon_catalog('api', …), which drops it).
--   * Existing data is never lost: a product that already exists is not added again; only what differs is
--     recorded. Nothing is deleted.
--   * Each product's history (like Noon's "سجل المنتج"): what changed, old → new, when. Noon does not say
--     who changed it, so there is no person here.
--
-- Written by the engine only (direct DB connection, no JWT → require_system). Members can read.
-- =====================================================================

create table public.noon_sync_runs (
  id           bigint generated always as identity primary key,
  trigger      text not null default 'scheduled' check (trigger in ('scheduled', 'manual', 'backfill')),
  status       public.run_status not null default 'running',
  started_at   timestamptz not null default now(),
  finished_at  timestamptz,
  counts       jsonb not null default '{}',
  warnings     jsonb not null default '[]',
  error        text
);

-- current state of each product's offer on Noon (from the catalog report)
create table public.noon_offers (
  sku            text primary key,             -- Noon SKU, as in products.sku
  partner_sku    text,
  title          text,
  brand          text,
  family         text,
  price          numeric(14,2),
  sale_price     numeric(14,2),
  sale_start     date,
  sale_end       date,
  active_price   numeric(14,2),
  is_active      boolean,
  noon_status    text,
  stock_fbn_net  integer,
  listed         boolean not null default true,  -- false = no longer in Noon's live catalog report
  first_seen_at  timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  last_run_id    bigint references public.noon_sync_runs (id)
);

-- each product's history: one line per changed field (append-only)
create table public.noon_product_changes (
  id          bigint generated always as identity primary key,
  sku         text not null,
  product_id  bigint references public.products (id),
  day         date not null,                  -- the day the change was seen on Noon
  field       text not null,                  -- price, sale_price, sale_start, sale_end, is_active, noon_status,
                                              -- title, brand, family, listed, stock, buy_box
  old_value   text,
  new_value   text,
  run_id      bigint references public.noon_sync_runs (id),
  created_at  timestamptz not null default now()
);
create index noon_product_changes_sku_idx on public.noon_product_changes (upper(sku), day desc, id desc);
create index noon_product_changes_day_idx on public.noon_product_changes (day desc, id desc);
create trigger noon_product_changes_append_only before update or delete on public.noon_product_changes
  for each row execute function app_private.forbid_change();
create trigger noon_product_changes_no_truncate before truncate on public.noon_product_changes
  for each statement execute function app_private.forbid_change();

-- daily facts (one row per product per day; a re-read day replaces Noon's numbers for that day)
create table public.noon_daily_sales (
  sku              text not null,
  day              date not null,
  partner_sku      text,
  your_visitors    integer,
  total_visitors   integer,
  gross_units      integer,
  shipped_units    integer,
  cancelled_units  integer,
  revenue_shipped  numeric(14,2),
  buy_box_pct      numeric(6,2),
  conversion_pct   numeric(6,2),
  run_id           bigint references public.noon_sync_runs (id),
  primary key (sku, day)
);
create table public.noon_daily_stock (
  sku          text not null,
  day          date not null,
  qty          integer not null,
  warehouses   integer,
  run_id       bigint references public.noon_sync_runs (id),
  primary key (sku, day)
);
create table public.noon_orders (
  item_nr            text primary key,
  order_nr           text,
  sku                text,
  warehouse_code     text,
  item_status        text,
  order_placed_at    timestamptz,
  delivered_at       timestamptz,
  is_fbn             boolean,
  run_id             bigint references public.noon_sync_runs (id),
  updated_at         timestamptz not null default now()
);
create index noon_orders_sku_idx on public.noon_orders (upper(sku), order_placed_at desc);
create table public.noon_item_fees (
  reference_nr      text not null,
  item_nr           text not null,
  transaction_type  text not null,
  order_nr          text,
  sku               text,
  order_date        date,
  transaction_date  date,
  net_proceeds      numeric(14,2),
  referral_fee      numeric(14,2),
  fulfillment_fee   numeric(14,2),
  shipping_credits  numeric(14,2),
  other_order_fees  numeric(14,2),
  order_subsidies   numeric(14,2),
  non_order_fees    numeric(14,2),
  total             numeric(14,2),
  run_id            bigint references public.noon_sync_runs (id),
  primary key (reference_nr, item_nr, transaction_type)
);
create index noon_item_fees_sku_idx on public.noon_item_fees (upper(sku), transaction_date desc);
create index noon_daily_sales_day_idx on public.noon_daily_sales (day);
create index noon_daily_stock_day_idx on public.noon_daily_stock (day);

-- read access for active members; writes only through the functions below (engine)
do $$
declare t text;
begin
  foreach t in array array['noon_sync_runs', 'noon_offers', 'noon_product_changes', 'noon_daily_sales',
                           'noon_daily_stock', 'noon_orders', 'noon_item_fees'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('create policy members_read on public.%I for select to authenticated using (app_private.is_active_member())', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
  end loop;
end $$;

-- ---------------------------------------------------------------------------- helpers
create or replace function app_private.noon_num(v jsonb) returns numeric language sql immutable as $$
  select case when v is null or jsonb_typeof(v) = 'null' or btrim(v #>> '{}') = '' then null
              when (v #>> '{}') ~ '^\s*-?[0-9]+(\.[0-9]+)?\s*$' then (v #>> '{}')::numeric end
$$;
create or replace function app_private.noon_date(v jsonb) returns date language sql immutable as $$
  select case when (v #>> '{}') ~ '^\d{4}-\d{2}-\d{2}' then left(v #>> '{}', 10)::date end
$$;
create or replace function app_private.noon_bool(v jsonb) returns boolean language sql immutable as $$
  select case lower(btrim(coalesce(v #>> '{}', ''))) when 'true' then true when '1' then true when 'yes' then true
              when 'false' then false when '0' then false when 'no' then false end
$$;
create or replace function app_private.buy_box_state(p numeric) returns text language sql immutable as $$
  select case when p is null then null when p >= 100 then 'winning' when p <= 0 then 'lost' else 'partial' end
$$;

create or replace function app_private.log_noon_change(p_run bigint, p_sku text, p_day date, p_field text, p_old text, p_new text)
returns void language sql as $$
  insert into public.noon_product_changes (sku, product_id, day, field, old_value, new_value, run_id)
  select p_sku, (select id from public.products where upper(sku) = upper(p_sku) limit 1), p_day, p_field, p_old, p_new, p_run
   where p_old is distinct from p_new
     and not exists (select 1 from public.noon_product_changes c      -- same day read again → no duplicate line
                      where upper(c.sku) = upper(p_sku) and c.day = p_day and c.field = p_field
                        and c.old_value is not distinct from p_old and c.new_value is not distinct from p_new)
$$;

-- ---------------------------------------------------------------------------- runs
create or replace function public.start_noon_sync(p_trigger text default 'scheduled')
returns bigint language plpgsql security definer set search_path = public, app_private as $$
declare v_id bigint;
begin
  perform app_private.require_system();
  if exists (select 1 from public.noon_sync_runs where status = 'running' and started_at > now() - interval '3 hours') then
    raise exception 'فيه مزامنة Noon شغالة بالفعل' using errcode = 'P0001';
  end if;
  update public.noon_sync_runs set status = 'failed', finished_at = now(), error = 'اتقطعت (أكتر من 3 ساعات)'
   where status = 'running';
  insert into public.noon_sync_runs (trigger) values (p_trigger) returning id into v_id;
  return v_id;
end $$;

create or replace function public.finish_noon_sync(p_run bigint, p_status public.run_status, p_counts jsonb,
                                                   p_warnings jsonb default '[]', p_error text default null)
returns void language plpgsql security definer set search_path = public, app_private as $$
begin
  perform app_private.require_system();
  update public.noon_sync_runs
     set status = p_status, finished_at = now(), counts = coalesce(p_counts, '{}'),
         warnings = coalesce(p_warnings, '[]'), error = p_error
   where id = p_run;
end $$;

-- ---------------------------------------------------------------------------- catalog (offers)
-- p_rows: [{sku, partner_sku, title, brand, family, price, sale_price, sale_start, sale_end, active_price,
--           is_active, noon_status, stock_fbn_net}]
-- p_complete: the rows are the whole live catalog → products missing from it are marked "not listed".
-- First time a SKU is seen: stored without history lines (nothing changed yet).
create or replace function public.apply_noon_offers(p_run bigint, p_day date, p_rows jsonb, p_complete boolean default false)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare
  r jsonb; o public.noon_offers; n public.noon_offers;
  v_new int := 0; v_changed int := 0; v_unlisted int := 0; v_lines int := 0; v_before int;
  seen text[] := '{}';
begin
  perform app_private.require_system();
  select count(*) into v_before from public.noon_product_changes where run_id = p_run;
  for r in select * from jsonb_array_elements(coalesce(p_rows, '[]')) loop
    continue when coalesce(btrim(r->>'sku'), '') = '';
    n := null;
    n.sku := btrim(r->>'sku'); n.partner_sku := nullif(btrim(r->>'partner_sku'), '');
    n.title := nullif(btrim(r->>'title'), ''); n.brand := nullif(btrim(r->>'brand'), '');
    n.family := nullif(btrim(r->>'family'), '');
    n.price := noon_num(r->'price'); n.sale_price := noon_num(r->'sale_price');
    n.sale_start := noon_date(r->'sale_start'); n.sale_end := noon_date(r->'sale_end');
    n.active_price := noon_num(r->'active_price'); n.is_active := noon_bool(r->'is_active');
    n.noon_status := nullif(btrim(r->>'noon_status'), ''); n.stock_fbn_net := noon_num(r->'stock_fbn_net')::int;
    seen := seen || upper(n.sku);

    select * into o from public.noon_offers where upper(sku) = upper(n.sku);
    if not found then
      insert into public.noon_offers (sku, partner_sku, title, brand, family, price, sale_price, sale_start, sale_end,
                                      active_price, is_active, noon_status, stock_fbn_net, last_run_id)
      values (n.sku, n.partner_sku, n.title, n.brand, n.family, n.price, n.sale_price, n.sale_start, n.sale_end,
              n.active_price, n.is_active, n.noon_status, n.stock_fbn_net, p_run);
      v_new := v_new + 1;
      continue;
    end if;

    perform log_noon_change(p_run, o.sku, p_day, 'price', o.price::text, n.price::text);
    perform log_noon_change(p_run, o.sku, p_day, 'sale_price', o.sale_price::text, n.sale_price::text);
    perform log_noon_change(p_run, o.sku, p_day, 'sale_start', o.sale_start::text, n.sale_start::text);
    perform log_noon_change(p_run, o.sku, p_day, 'sale_end', o.sale_end::text, n.sale_end::text);
    perform log_noon_change(p_run, o.sku, p_day, 'is_active', o.is_active::text, n.is_active::text);
    perform log_noon_change(p_run, o.sku, p_day, 'noon_status', o.noon_status, n.noon_status);
    perform log_noon_change(p_run, o.sku, p_day, 'title', o.title, coalesce(n.title, o.title));
    perform log_noon_change(p_run, o.sku, p_day, 'brand', o.brand, coalesce(n.brand, o.brand));
    perform log_noon_change(p_run, o.sku, p_day, 'family', o.family, coalesce(n.family, o.family));
    if not o.listed then
      perform log_noon_change(p_run, o.sku, p_day, 'listed', 'false', 'true');
    end if;

    update public.noon_offers
       set partner_sku = coalesce(n.partner_sku, partner_sku), title = coalesce(n.title, title),
           brand = coalesce(n.brand, brand), family = coalesce(n.family, family),
           price = n.price, sale_price = n.sale_price, sale_start = n.sale_start, sale_end = n.sale_end,
           active_price = n.active_price, is_active = n.is_active, noon_status = n.noon_status,
           stock_fbn_net = n.stock_fbn_net, listed = true, updated_at = now(), last_run_id = p_run
     where sku = o.sku;
  end loop;

  if p_complete then
    for o in select * from public.noon_offers where listed and not (upper(sku) = any (seen)) loop
      perform log_noon_change(p_run, o.sku, p_day, 'listed', 'true', 'false');
      update public.noon_offers set listed = false, updated_at = now(), last_run_id = p_run where sku = o.sku;
      v_unlisted := v_unlisted + 1;
    end loop;
  end if;

  select count(*) - v_before into v_lines from public.noon_product_changes where run_id = p_run;
  select count(distinct upper(sku)) into v_changed from public.noon_product_changes
   where run_id = p_run and field in ('price', 'sale_price', 'sale_start', 'sale_end', 'is_active', 'noon_status',
                                      'title', 'brand', 'family');
  return jsonb_build_object('rows', jsonb_array_length(coalesce(p_rows, '[]')), 'new', v_new, 'changed', v_changed,
                            'unlisted', v_unlisted, 'history_lines', v_lines);
end $$;

-- ---------------------------------------------------------------------------- sales + Buy Box (daily)
-- p_rows: [{sku, day, partner_sku, your_visitors, total_visitors, gross_units, shipped_units, cancelled_units,
--           revenue_shipped, buy_box_pct, conversion_pct}]
-- p_log: write Buy Box changes into the history (daily sync yes; old history being read in: no).
create or replace function public.apply_noon_sales(p_run bigint, p_rows jsonb, p_log boolean default true)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare r jsonb; v_rows int := 0; prev numeric; v_day date; v_sku text; v_pct numeric;
begin
  perform app_private.require_system();
  for r in select * from jsonb_array_elements(coalesce(p_rows, '[]')) order by (value->>'day'), (value->>'sku') loop
    v_sku := btrim(r->>'sku'); v_day := noon_date(r->'day');
    continue when coalesce(v_sku, '') = '' or v_day is null;
    v_pct := noon_num(r->'buy_box_pct');
    if p_log then
      select s.buy_box_pct into prev from public.noon_daily_sales s
       where upper(s.sku) = upper(v_sku) and s.day < v_day order by s.day desc limit 1;
      if found and buy_box_state(prev) is not null and buy_box_state(v_pct) is not null then
        perform log_noon_change(p_run, v_sku, v_day, 'buy_box', buy_box_state(prev), buy_box_state(v_pct));
      end if;
    end if;
    insert into public.noon_daily_sales (sku, day, partner_sku, your_visitors, total_visitors, gross_units, shipped_units,
                                         cancelled_units, revenue_shipped, buy_box_pct, conversion_pct, run_id)
    values (v_sku, v_day, nullif(btrim(r->>'partner_sku'), ''), noon_num(r->'your_visitors'), noon_num(r->'total_visitors'),
            noon_num(r->'gross_units'), noon_num(r->'shipped_units'), noon_num(r->'cancelled_units'),
            noon_num(r->'revenue_shipped'), v_pct, noon_num(r->'conversion_pct'), p_run)
    on conflict (sku, day) do update
       set partner_sku = excluded.partner_sku, your_visitors = excluded.your_visitors,
           total_visitors = excluded.total_visitors, gross_units = excluded.gross_units,
           shipped_units = excluded.shipped_units, cancelled_units = excluded.cancelled_units,
           revenue_shipped = excluded.revenue_shipped, buy_box_pct = excluded.buy_box_pct,
           conversion_pct = excluded.conversion_pct, run_id = excluded.run_id;
    v_rows := v_rows + 1;
  end loop;
  return jsonb_build_object('rows', v_rows);
end $$;

-- ---------------------------------------------------------------------------- stock (daily, FBN)
-- p_rows: [{sku, qty, warehouses}] already summed per SKU for p_day
create or replace function public.apply_noon_stock(p_run bigint, p_day date, p_rows jsonb, p_log boolean default true)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare r jsonb; v_rows int := 0; prev int; v_sku text; v_qty int;
begin
  perform app_private.require_system();
  for r in select * from jsonb_array_elements(coalesce(p_rows, '[]')) loop
    v_sku := btrim(r->>'sku'); v_qty := coalesce(noon_num(r->'qty'), 0)::int;
    continue when coalesce(v_sku, '') = '';
    if p_log then
      select s.qty into prev from public.noon_daily_stock s
       where upper(s.sku) = upper(v_sku) and s.day < p_day order by s.day desc limit 1;
      if found and prev is distinct from v_qty then
        perform log_noon_change(p_run, v_sku, p_day, 'stock', prev::text, v_qty::text);
      end if;
    end if;
    insert into public.noon_daily_stock (sku, day, qty, warehouses, run_id)
    values (v_sku, p_day, v_qty, noon_num(r->'warehouses')::int, p_run)
    on conflict (sku, day) do update set qty = excluded.qty, warehouses = excluded.warehouses, run_id = excluded.run_id;
    v_rows := v_rows + 1;
  end loop;
  -- products that had stock the day before and are missing from today's report → 0
  if p_log then
    for v_sku, prev in
      select distinct on (upper(s.sku)) s.sku, s.qty from public.noon_daily_stock s
       where s.day < p_day and s.day >= p_day - 7
         and not exists (select 1 from public.noon_daily_stock t where upper(t.sku) = upper(s.sku) and t.day = p_day)
       order by upper(s.sku), s.day desc
    loop
      continue when prev = 0;
      perform log_noon_change(p_run, v_sku, p_day, 'stock', prev::text, '0');
      insert into public.noon_daily_stock (sku, day, qty, warehouses, run_id) values (v_sku, p_day, 0, 0, p_run)
      on conflict (sku, day) do nothing;
    end loop;
  end if;
  return jsonb_build_object('rows', v_rows);
end $$;

-- ---------------------------------------------------------------------------- orders + fees
create or replace function public.apply_noon_orders(p_run bigint, p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare r jsonb; v_rows int := 0;
begin
  perform app_private.require_system();
  for r in select * from jsonb_array_elements(coalesce(p_rows, '[]')) loop
    continue when coalesce(btrim(r->>'item_nr'), '') = '';
    insert into public.noon_orders (item_nr, order_nr, sku, warehouse_code, item_status, order_placed_at, delivered_at, is_fbn, run_id)
    values (btrim(r->>'item_nr'), r->>'order_nr', r->>'sku', r->>'warehouse_code', r->>'item_status',
            nullif(r->>'order_placed_at', '')::timestamptz, nullif(r->>'delivered_at', '')::timestamptz,
            noon_bool(r->'is_fulfilled_by_noon'), p_run)
    on conflict (item_nr) do update
       set item_status = excluded.item_status, delivered_at = coalesce(excluded.delivered_at, noon_orders.delivered_at),
           warehouse_code = excluded.warehouse_code, run_id = excluded.run_id, updated_at = now();
    v_rows := v_rows + 1;
  end loop;
  return jsonb_build_object('rows', v_rows);
end $$;

create or replace function public.apply_noon_fees(p_run bigint, p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare r jsonb; v_rows int := 0;
begin
  perform app_private.require_system();
  for r in select * from jsonb_array_elements(coalesce(p_rows, '[]')) loop
    continue when coalesce(btrim(r->>'reference_nr'), '') = '' or coalesce(btrim(r->>'item_nr'), '') = '';
    insert into public.noon_item_fees (reference_nr, item_nr, transaction_type, order_nr, sku, order_date, transaction_date,
                                       net_proceeds, referral_fee, fulfillment_fee, shipping_credits, other_order_fees,
                                       order_subsidies, non_order_fees, total, run_id)
    values (btrim(r->>'reference_nr'), btrim(r->>'item_nr'), coalesce(r->>'transaction_type', ''), r->>'order_nr', r->>'sku',
            noon_date(r->'order_date'), noon_date(r->'transaction_date'), noon_num(r->'net_proceeds'),
            noon_num(r->'referral_fee'), noon_num(r->'fulfillment_fee'), noon_num(r->'shipping_credits'),
            noon_num(r->'other_order_fees'), noon_num(r->'order_subsidies'), noon_num(r->'non_order_fees'),
            noon_num(r->'total'), p_run)
    on conflict (reference_nr, item_nr, transaction_type) do nothing;
    v_rows := v_rows + 1;
  end loop;
  return jsonb_build_object('rows', v_rows);
end $$;

revoke all on function public.start_noon_sync(text), public.finish_noon_sync(bigint, public.run_status, jsonb, jsonb, text),
  public.apply_noon_offers(bigint, date, jsonb, boolean), public.apply_noon_sales(bigint, jsonb, boolean),
  public.apply_noon_stock(bigint, date, jsonb, boolean), public.apply_noon_orders(bigint, jsonb),
  public.apply_noon_fees(bigint, jsonb) from public, anon, authenticated;
