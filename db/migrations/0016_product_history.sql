-- =====================================================================
-- Noon Smart Cost Catalog — 0016: full product history, combined filters, problem flags
--
-- Owner decisions (2026-11-30):
--   * Product History is the top priority: for every product, who added it, who changed what,
--     old value → new value, date/time, and the source (Noon / Odoo / a user of the system).
--   * The barcode is no longer taken from Noon (Noon's barcodes are not reliable). Odoo matching keeps
--     using the barcode stored in the site or typed in by hand. (Setting app_settings.import_barcode_from_noon)
--
-- How it works: one append-only table, product_events, written by a trigger on products for every
-- insert/update of a tracked field. The calling function tells the trigger where the change comes from
-- (transaction-local settings app.change_source / app.import_run_id / app.cost_run_id); otherwise a
-- signed-in user = 'user', no user = 'system'. Older records (imports, edits, cost and price history)
-- are copied in once (backfilled = true) so each product's history starts from its first day.
-- Nothing is deleted; the older log tables stay as they are.
-- =====================================================================

create table public.product_events (
  id             bigint generated always as identity primary key,
  product_id     bigint not null references public.products (id),
  sku            text not null,
  event          text not null check (event in ('created', 'changed')),
  changes        jsonb not null default '{}',        -- {field: {old, new}}
  source         text not null check (source in ('user', 'noon_file', 'noon_api', 'odoo', 'system')),
  actor          uuid,                                -- the signed-in user (null for automatic jobs)
  import_run_id  bigint references public.import_runs (id),
  cost_run_id    bigint references public.cost_runs (id),
  note           text,
  backfilled     boolean not null default false,
  created_at     timestamptz not null default now()
);
create index product_events_product_idx on public.product_events (product_id, created_at desc, id desc);
create index product_events_time_idx    on public.product_events (created_at desc, id desc);
create index product_events_actor_idx   on public.product_events (actor, created_at desc);
create index product_events_changes_idx on public.product_events using gin (changes);
-- Append-only, with one exception: while the same action (transaction) is still running, its own event
-- may be completed (one action that touches a product twice = one line in its history).
create or replace function app_private.product_events_guard()
returns trigger language plpgsql set search_path = '' as $$
begin
  if tg_op = 'UPDATE' and old.created_at = now() and new.created_at = old.created_at
     and new.id = old.id and new.product_id = old.product_id and new.source = old.source
     and new.actor is not distinct from old.actor and new.event = old.event and not old.backfilled then
    return new;
  end if;
  raise exception 'سجل تدقيق: غير مسموح بـ % على الجدول %', tg_op, tg_table_name using errcode = '42501';
end $$;
create trigger product_events_append_only before update or delete on public.product_events
  for each row execute function app_private.product_events_guard();
create trigger product_events_no_truncate before truncate on public.product_events
  for each statement execute function app_private.forbid_change();
alter table public.product_events enable row level security;
create policy members_read on public.product_events for select to authenticated
  using (app_private.is_active_member());
revoke all on public.product_events from anon, authenticated;
grant select on public.product_events to authenticated;

create or replace function app_private.tracked_product_fields()
returns text[] language sql immutable set search_path = '' as $$
  select array['product_name', 'partner_sku', 'barcode', 'category', 'noon_url', 'noon_price',
               'quantity', 'discount_value', 'discount_type', 'unit_price', 'uom_name', 'final_cost',
               'match_status', 'cost_locked', 'cost_source_po', 'cost_vendor_name', 'cost_buyer_name',
               'cost_po_qty', 'odoo_product_ref']
$$;

create or replace function app_private.log_product_event()
returns trigger language plpgsql security definer
set search_path = public, app_private as $$
declare
  v_new     jsonb := to_jsonb(new);
  v_old     jsonb;
  v_changes jsonb := '{}';
  f         text;
  v_source  text := nullif(current_setting('app.change_source', true), '');
  v_uid     uuid := auth.uid();
  v_import  bigint := nullif(current_setting('app.import_run_id', true), '')::bigint;
  v_cost    bigint := nullif(current_setting('app.cost_run_id', true), '')::bigint;
  v_prev    public.product_events;
  v_merged  jsonb;
begin
  if v_source is null then
    v_source := case when v_uid is not null then 'user' else 'system' end;
  end if;
  if v_source in ('odoo', 'system') then
    v_uid := null;                       -- automatic jobs; who asked for a sync is shown through its run
  end if;

  if tg_op = 'INSERT' then
    foreach f in array app_private.tracked_product_fields() loop
      if v_new -> f is not null and v_new -> f <> 'null'::jsonb and not (f = 'cost_locked' and v_new -> f = 'false'::jsonb) then
        v_changes := v_changes || jsonb_build_object(f, jsonb_build_object('old', null, 'new', v_new -> f));
      end if;
    end loop;
  else
    v_old := to_jsonb(old);
    foreach f in array app_private.tracked_product_fields() loop
      if (v_old -> f) is distinct from (v_new -> f) then
        v_changes := v_changes || jsonb_build_object(f, jsonb_build_object('old', v_old -> f, 'new', v_new -> f));
      end if;
    end loop;
    if v_changes = '{}'::jsonb then
      return null;                       -- only untracked columns changed (e.g. last_checked_at)
    end if;
  end if;

  if v_source in ('noon_file', 'noon_api') and v_import is null then
    -- the import run that is writing right now (created at the start of the same import)
    select id into v_import from public.import_runs where status = 'running' order by id desc limit 1;
    if v_import is not null then
      perform set_config('app.import_run_id', v_import::text, true);
    end if;
  end if;

  -- same action already wrote an event for this product → complete that one instead of adding a line
  select * into v_prev from public.product_events e
   where e.product_id = new.id and e.created_at = now() and e.source = v_source
     and e.actor is not distinct from v_uid and not e.backfilled
     and e.import_run_id is not distinct from v_import and e.cost_run_id is not distinct from v_cost
   order by e.id desc limit 1;
  if found then
    v_merged := v_prev.changes;
    for f in select jsonb_object_keys(v_changes) loop
      if v_merged ? f then
        v_merged := jsonb_set(v_merged, array[f, 'new'], v_changes -> f -> 'new');
      else
        v_merged := v_merged || jsonb_build_object(f, v_changes -> f);
      end if;
      -- back to where it started → not a change (except initial values of a new product)
      if v_prev.event = 'changed' and (v_merged -> f -> 'old') is not distinct from (v_merged -> f -> 'new') then
        v_merged := v_merged - f;
      end if;
    end loop;
    update public.product_events
       set changes = v_merged, sku = new.sku,
           import_run_id = coalesce(import_run_id, v_import), cost_run_id = coalesce(cost_run_id, v_cost)
     where id = v_prev.id;
    return null;
  end if;

  insert into public.product_events (product_id, sku, event, changes, source, actor, import_run_id, cost_run_id)
  values (new.id, new.sku, case tg_op when 'INSERT' then 'created' else 'changed' end,
          v_changes, v_source, v_uid, v_import, v_cost);
  return null;
end $$;
revoke all on function app_private.log_product_event() from public, anon, authenticated;

create trigger products_history after insert or update on public.products
  for each row execute function app_private.log_product_event();

-- ---------- every user action marks itself as 'user' (and clears any import / cost run of the same transaction) ----------
create or replace function app_private.require_permission(p_permission text)
returns uuid language plpgsql volatile security definer
set search_path = public, app_private as $$
declare
  v_uid uuid;
  p     public.profiles;
begin
  v_uid := app_private.require_role(array['admin', 'editor']::public.app_role[]);
  if v_uid is null then
    return null;
  end if;
  select * into p from public.profiles where id = v_uid;
  if p.role = 'editor' and not (p_permission = any (p.permissions)) then
    raise exception 'ليس لديك صلاحية: %', app_private.permission_label(p_permission) using errcode = '42501';
  end if;
  perform set_config('app.change_source', 'user', true);
  perform set_config('app.import_run_id', '', true);
  perform set_config('app.cost_run_id', '', true);
  return v_uid;
end $$;
revoke all on function app_private.require_permission(text) from public, anon, authenticated;

-- ---------- Noon import: no barcode from Noon (owner decision), source = Noon file ----------
insert into public.app_settings (key, value) values ('import_barcode_from_noon', 'false')
on conflict (key) do nothing;

create or replace function public.import_noon_catalog(p_source public.price_source, p_file_name text, p_file_path text,
                                                      p_column_mapping jsonb, p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare
  v_rows    jsonb := p_rows;
  v_mapping jsonb := p_column_mapping;
begin
  perform app_private.require_permission('import');
  if coalesce((select value #>> '{}' from public.app_settings where key = 'import_barcode_from_noon'), 'false') <> 'true' then
    if jsonb_typeof(p_rows) = 'array' then
      select coalesce(jsonb_agg(case when jsonb_typeof(r) = 'object' then r - 'barcode' else r end order by ord), '[]'::jsonb)
        into v_rows
        from jsonb_array_elements(p_rows) with ordinality as t(r, ord);
    end if;
    if jsonb_typeof(p_column_mapping) = 'object' then
      v_mapping := p_column_mapping - 'barcode';
    end if;
  end if;
  perform set_config('app.change_source', case when p_source = 'api' then 'noon_api' else 'noon_file' end, true);
  perform set_config('app.import_run_id', '', true);      -- the trigger picks up this import's own run
  return app_private.import_noon_catalog_core(p_source, p_file_name, p_file_path, v_mapping, v_rows);
end $$;

-- ---------- cost engine: source = Odoo, with its run ----------
create or replace function public.apply_cost_result(
  p_run_id           bigint,
  p_sku              text,
  p_outcome          public.match_status,
  p_reason           text        default null,
  p_unit_price       numeric     default null,
  p_uom_name         text        default null,
  p_po_name          text        default null,
  p_po_id            integer     default null,
  p_po_line_id       integer     default null,
  p_buyer_name       text        default null,
  p_buyer_odoo_id    integer     default null,
  p_order_date       timestamptz default null,
  p_odoo_product_id  integer     default null,
  p_odoo_product_ref text        default null,
  p_details          jsonb       default '{}',
  p_vendor_name      text        default null,
  p_vendor_odoo_id   integer     default null,
  p_po_qty           numeric     default null
) returns text language plpgsql security definer
set search_path = public, app_private as $$
declare p public.products; v_run public.run_status;
begin
  perform app_private.require_system();
  select status into v_run from public.cost_runs where id = p_run_id;
  if v_run is distinct from 'running' then
    raise exception 'عملية التحديث % غير موجودة أو منتهية', p_run_id using errcode = 'P0001';
  end if;
  if p_outcome = 'manual_cost' then
    raise exception 'نتيجة غير صالحة من المحرك: %', p_outcome using errcode = '22023';
  end if;
  perform set_config('app.change_source', 'odoo', true);
  perform set_config('app.cost_run_id', p_run_id::text, true);

  p := app_private.find_product(p_sku);
  if p.cost_locked then
    -- Manual cost is locked: Odoo never changes it. Record what Odoo said, for reference only.
    update public.products set last_checked_at = now() where id = p.id;
    insert into public.cost_run_results (cost_run_id, product_id, sku, outcome, result, reason, details)
    values (p_run_id, p.id, p.sku, 'manual_cost', 'skipped_locked',
            'تكلفة يدوية مثبتة — لم تتغير من Odoo',
            coalesce(p_details, '{}') || jsonb_build_object('odoo_outcome', p_outcome, 'odoo_unit_price', p_unit_price,
                                                           'odoo_po', p_po_name, 'odoo_vendor', p_vendor_name));
    return 'skipped_locked';
  end if;

  return app_private.apply_cost_result_core(
    p_run_id, p_sku, p_outcome, p_reason, p_unit_price, p_uom_name, p_po_name, p_po_id, p_po_line_id,
    p_buyer_name, p_buyer_odoo_id, p_order_date, p_odoo_product_id, p_odoo_product_ref, p_details,
    p_vendor_name, p_vendor_odoo_id, p_po_qty);
end $$;

-- ---------- history from the first day: copy older records once ----------
-- 1) who added each product (the import that created it)
insert into public.product_events (product_id, sku, event, changes, source, actor, import_run_id, note, backfilled, created_at)
select p.id, p.sku, 'created', '{}'::jsonb,
       case when r.id is null then 'system' when r.source = 'api' then 'noon_api' else 'noon_file' end,
       r.started_by, r.id,
       case when r.id is not null then 'أُضيف من ملف ' || coalesce(r.file_name, 'Noon') end,
       true, p.created_at
  from public.products p
  left join lateral (
    select ir.id, ir.started_by, ir.file_name, ir.source
      from public.import_row_results rr
      join public.import_runs ir on ir.id = rr.import_run_id
     where upper(rr.sku) = upper(p.sku) and rr.action = 'new'
     order by rr.id limit 1) r on true;

-- 2) changes made by later imports (field, old, new)
insert into public.product_events (product_id, sku, event, changes, source, actor, import_run_id, note, backfilled, created_at)
select p.id, p.sku, 'changed', rr.changes,
       case when ir.source = 'api' then 'noon_api' else 'noon_file' end,
       ir.started_by, ir.id, 'ملف ' || coalesce(ir.file_name, 'Noon'), true, rr.created_at
  from public.import_row_results rr
  join public.import_runs ir on ir.id = rr.import_run_id
  join public.products p on upper(p.sku) = upper(rr.sku)
 where rr.action = 'updated' and rr.changes is not null and rr.changes <> '{}'::jsonb;

-- 3) manual edits of product details
insert into public.product_events (product_id, sku, event, changes, source, actor, backfilled, created_at)
select e.product_id, e.sku, 'changed', e.changes, 'user', e.changed_by, true, e.created_at
  from public.product_edits e;

-- 4) cost changes (Odoo refresh, manual quantity / discount / cost)
insert into public.product_events (product_id, sku, event, changes, source, actor, cost_run_id, note, backfilled, created_at)
select h.product_id, h.sku, 'changed',
       jsonb_strip_nulls(jsonb_build_object(
         'unit_price', case when h.previous_unit_price is distinct from h.new_unit_price
                            then jsonb_build_object('old', h.previous_unit_price, 'new', h.new_unit_price) end,
         'final_cost', case when h.previous_final_cost is distinct from h.new_final_cost
                            then jsonb_build_object('old', h.previous_final_cost, 'new', h.new_final_cost) end,
         'quantity', case when h.previous_quantity is distinct from h.quantity
                          then jsonb_build_object('old', h.previous_quantity, 'new', h.quantity) end,
         'discount_value', case when h.previous_discount_value is distinct from h.discount_value
                                then jsonb_build_object('old', h.previous_discount_value, 'new', h.discount_value) end,
         'discount_type', case when h.previous_discount_type is distinct from h.discount_type
                               then jsonb_build_object('old', h.previous_discount_type, 'new', h.discount_type) end,
         'cost_source_po', case when h.change_type = 'odoo_refresh' and h.source_po is not null
                                then jsonb_build_object('old', null, 'new', h.source_po) end,
         'cost_vendor_name', case when h.vendor_name is not null
                                  then jsonb_build_object('old', null, 'new', h.vendor_name) end,
         'cost_buyer_name', case when h.change_type = 'odoo_refresh' and h.buyer_name is not null
                                 then jsonb_build_object('old', null, 'new', h.buyer_name) end
       )),
       case when h.change_type = 'odoo_refresh' then 'odoo' else 'user' end,
       h.changed_by, h.cost_run_id, h.note, true, h.created_at
  from public.cost_history h;

-- 5) Noon price changed by hand or from the Noon API (file imports are already in 2)
insert into public.product_events (product_id, sku, event, changes, source, actor, import_run_id, backfilled, created_at)
select n.product_id, n.sku, 'changed',
       jsonb_build_object('noon_price', jsonb_build_object('old', n.previous_price, 'new', n.new_price)),
       case n.source when 'api' then 'noon_api' else 'user' end,
       n.changed_by, n.import_run_id, true, n.created_at
  from public.noon_price_history n
 where n.source <> 'excel';

-- ---------- problems of a product (for filters and the problems report) ----------
create or replace function public.product_problems(p public.products)
returns text[] language sql stable set search_path = public, app_private as $$
  select array_remove(array[
    case when public.is_review_status(p.match_status) then 'review' end,
    case when p.final_cost is null then 'no_cost' end,
    case when p.barcode is null then 'no_barcode' end,
    case when p.noon_price is null then 'no_noon_price' end,
    case when p.final_cost is not null and p.noon_price is not null and p.final_cost >= p.noon_price
         then 'cost_at_or_above_price' end
  ], null)
$$;
grant execute on function public.product_problems(public.products) to authenticated;

-- ---------- combined product search (catalog filters + exports use the same filters) ----------
-- p_filters keys (all optional, combinable):
--   q, categories[], statuses[], problems[] (any of them), has_problem (bool), cost ('with'|'without'),
--   cost_source ('team'|'outside'|'manual'|'none'), added_from, added_to,
--   changed_from, changed_to, changed_by (uuid), change_source, changed_field
create or replace function public.search_products(p_filters jsonb default '{}', p_limit integer default 50,
                                                  p_offset integer default 0, p_sort text default 'sku')
returns table (
  id bigint, sku text, partner_sku text, product_name text, barcode text, category text, noon_url text,
  noon_price numeric, quantity integer, discount_value numeric, discount_type public.discount_type,
  unit_price numeric, uom_name text, gross_cost numeric, final_cost numeric,
  match_status public.match_status, review_reason text, cost_locked boolean,
  cost_source_po text, cost_vendor_name text, cost_buyer_name text, cost_order_date timestamptz,
  odoo_product_ref text, cost_updated_at timestamptz, created_at timestamptz,
  last_change_at timestamptz, last_change_source text, problems text[], total_count bigint)
language sql stable security invoker set search_path = public, app_private as $$
  with f as (select coalesce(p_filters, '{}'::jsonb) as j),
  base as (
    select p.*, public.product_problems(p) as probs, lc.created_at as lc_at, lc.source as lc_source
      from public.products p
      cross join f
      left join lateral (select e.created_at, e.source from public.product_events e
                          where e.product_id = p.id order by e.created_at desc, e.id desc limit 1) lc on true
     where (f.j->>'q' is null or f.j->>'q' = '' or
            p.sku ilike '%' || (f.j->>'q') || '%' or p.product_name ilike '%' || (f.j->>'q') || '%' or
            p.barcode ilike '%' || (f.j->>'q') || '%' or p.partner_sku ilike '%' || (f.j->>'q') || '%')
       and (jsonb_array_length(coalesce(f.j->'categories', '[]')) = 0
            or p.category in (select jsonb_array_elements_text(f.j->'categories')))
       and (jsonb_array_length(coalesce(f.j->'statuses', '[]')) = 0
            or p.match_status::text in (select jsonb_array_elements_text(f.j->'statuses')))
       and (f.j->>'cost' is null or (f.j->>'cost' = 'with' and p.final_cost is not null)
            or (f.j->>'cost' = 'without' and p.final_cost is null))
       and (f.j->>'cost_source' is null
            or (f.j->>'cost_source' = 'manual' and p.cost_locked)
            or (f.j->>'cost_source' = 'outside' and not p.cost_locked and p.match_status = 'matched_outside_team')
            or (f.j->>'cost_source' = 'team' and not p.cost_locked and p.cost_source_po is not null
                and p.match_status <> 'matched_outside_team')
            or (f.j->>'cost_source' = 'none' and p.unit_price is null))
       and (f.j->>'added_from' is null or p.created_at >= (f.j->>'added_from')::date)
       and (f.j->>'added_to' is null or p.created_at < (f.j->>'added_to')::date + 1)
       and (f.j->>'changed_from' is null and f.j->>'changed_to' is null and f.j->>'changed_by' is null
            and f.j->>'change_source' is null and f.j->>'changed_field' is null
            or exists (select 1 from public.product_events e
                        where e.product_id = p.id
                          and (f.j->>'changed_from' is null or e.created_at >= (f.j->>'changed_from')::date)
                          and (f.j->>'changed_to' is null or e.created_at < (f.j->>'changed_to')::date + 1)
                          and (f.j->>'changed_by' is null or e.actor = (f.j->>'changed_by')::uuid)
                          and (f.j->>'change_source' is null or e.source = f.j->>'change_source')
                          and (f.j->>'changed_field' is null or e.changes ? (f.j->>'changed_field'))))
  ),
  filtered as (
    select b.* from base b cross join f
     where (coalesce((f.j->>'has_problem')::boolean, false) = false or cardinality(b.probs) > 0)
       and (jsonb_array_length(coalesce(f.j->'problems', '[]')) = 0
            or b.probs && array(select jsonb_array_elements_text(f.j->'problems')))
  )
  select x.id, x.sku, x.partner_sku, x.product_name, x.barcode, x.category, x.noon_url, x.noon_price, x.quantity,
         x.discount_value, x.discount_type, x.unit_price, x.uom_name, x.gross_cost, x.final_cost, x.match_status,
         x.review_reason, x.cost_locked, x.cost_source_po, x.cost_vendor_name, x.cost_buyer_name, x.cost_order_date,
         x.odoo_product_ref, x.cost_updated_at, x.created_at, x.lc_at, x.lc_source, x.probs,
         count(*) over () as total_count
    from filtered x
   order by
     case when p_sort = 'recent_change' then x.lc_at end desc nulls last,
     case when p_sort = 'added' then x.created_at end desc,
     case when p_sort = 'final_cost' then x.final_cost end desc nulls last,
     x.sku
   limit greatest(coalesce(p_limit, 50), 1) offset greatest(coalesce(p_offset, 0), 0)
$$;
revoke all on function public.search_products(jsonb, integer, integer, text) from public, anon;
grant execute on function public.search_products(jsonb, integer, integer, text) to authenticated;

-- ---------- edit-history report (all products or one), filterable ----------
-- p_filters: q (SKU / name), product_id, from, to, changed_by, source, field, event
create or replace function public.search_product_events(p_filters jsonb default '{}', p_limit integer default 100,
                                                        p_offset integer default 0)
returns table (
  id bigint, created_at timestamptz, product_id bigint, sku text, product_name text, event text, source text,
  actor uuid, actor_name text, requested_by_name text, import_file text, cost_run_id bigint,
  changes jsonb, note text, backfilled boolean, total_count bigint)
language plpgsql stable security definer set search_path = public, app_private as $$
begin
  if not app_private.is_active_member() then
    raise exception 'ليس لديك صلاحية لهذه العملية' using errcode = '42501';
  end if;
  return query
    with f as (select coalesce(p_filters, '{}'::jsonb) as j)
    select e.id, e.created_at, e.product_id, e.sku, p.product_name, e.event, e.source, e.actor,
           coalesce(a.full_name, a.email), coalesce(rq.full_name, sr.requester), ir.file_name, e.cost_run_id,
           e.changes, e.note, e.backfilled, count(*) over ()
      from public.product_events e
      cross join f
      join public.products p on p.id = e.product_id
      left join public.profiles a on a.id = e.actor
      left join public.import_runs ir on ir.id = e.import_run_id
      left join public.cost_runs cr on cr.id = e.cost_run_id
      left join public.sync_requests sr on sr.id = cr.sync_request_id
      left join public.profiles rq on rq.id = sr.requested_by
     where (f.j->>'product_id' is null or e.product_id = (f.j->>'product_id')::bigint)
       and (f.j->>'q' is null or f.j->>'q' = '' or e.sku ilike '%' || (f.j->>'q') || '%'
            or p.product_name ilike '%' || (f.j->>'q') || '%')
       and (f.j->>'from' is null or e.created_at >= (f.j->>'from')::date)
       and (f.j->>'to' is null or e.created_at < (f.j->>'to')::date + 1)
       and (f.j->>'changed_by' is null or e.actor = (f.j->>'changed_by')::uuid)
       and (f.j->>'source' is null or e.source = f.j->>'source')
       and (f.j->>'field' is null or e.changes ? (f.j->>'field'))
       and (f.j->>'event' is null or e.event = f.j->>'event')
     order by e.created_at desc, e.id desc
     limit greatest(coalesce(p_limit, 100), 1) offset greatest(coalesce(p_offset, 0), 0);
end $$;
revoke all on function public.search_product_events(jsonb, integer, integer) from public, anon;
grant execute on function public.search_product_events(jsonb, integer, integer) to authenticated;

-- names of the team (for "changed by" filters); no emails
create or replace function public.team_members()
returns table (id uuid, full_name text, role public.app_role, active boolean)
language plpgsql stable security definer set search_path = public, app_private as $$
begin
  if not app_private.is_active_member() then
    raise exception 'ليس لديك صلاحية لهذه العملية' using errcode = '42501';
  end if;
  return query select p.id, coalesce(p.full_name, split_part(p.email, '@', 1)), p.role, p.active
                 from public.profiles p order by p.full_name;
end $$;
revoke all on function public.team_members() from public, anon;
grant execute on function public.team_members() to authenticated;
