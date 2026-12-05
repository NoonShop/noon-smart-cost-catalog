-- =====================================================================
-- Noon Smart Cost Catalog — 0002: business rules
-- Every cost / discount / import rule lives here, in one place.
-- The Python engine and the web UI call these functions; they never
-- recompute costs themselves.
-- =====================================================================

create schema if not exists app_private;

-- ---------------------------------------------------------------------
-- Generic triggers
-- ---------------------------------------------------------------------
create or replace function app_private.touch_updated_at()
returns trigger language plpgsql as $$
begin
  new.updated_at := now();
  return new;
end $$;

create trigger products_touch        before update on public.products        for each row execute function app_private.touch_updated_at();
create trigger profiles_touch        before update on public.profiles        for each row execute function app_private.touch_updated_at();
create trigger noon_buyers_touch     before update on public.noon_buyers     for each row execute function app_private.touch_updated_at();
create trigger column_mappings_touch before update on public.column_mappings for each row execute function app_private.touch_updated_at();
create trigger app_settings_touch    before update on public.app_settings    for each row execute function app_private.touch_updated_at();

-- Audit tables are append-only; products are never deleted.
create or replace function app_private.forbid_change()
returns trigger language plpgsql as $$
begin
  raise exception 'سجل تدقيق: غير مسموح بـ % على الجدول %', tg_op, tg_table_name
    using errcode = 'P0001';
end $$;

create trigger cost_history_append_only        before update or delete on public.cost_history        for each row execute function app_private.forbid_change();
create trigger noon_price_history_append_only  before update or delete on public.noon_price_history  for each row execute function app_private.forbid_change();
create trigger import_row_results_append_only  before update or delete on public.import_row_results  for each row execute function app_private.forbid_change();
create trigger cost_run_results_append_only    before update or delete on public.cost_run_results    for each row execute function app_private.forbid_change();
create trigger products_no_delete              before delete on public.products                      for each row execute function app_private.forbid_change();

create trigger cost_history_no_truncate        before truncate on public.cost_history        for each statement execute function app_private.forbid_change();
create trigger noon_price_history_no_truncate  before truncate on public.noon_price_history  for each statement execute function app_private.forbid_change();
create trigger products_no_truncate            before truncate on public.products            for each statement execute function app_private.forbid_change();

-- ---------------------------------------------------------------------
-- Cost calculation (single source of truth)
--   gross = unit_price × quantity
--   percent: final = gross × (1 − d/100)        0 ≤ d ≤ 100
--   fixed:   final = gross − d                  d ≤ gross
-- error_code: invalid_quantity | invalid_discount | percent_out_of_range | discount_exceeds_cost
-- ---------------------------------------------------------------------
create or replace function public.calc_final_cost(
  p_unit_price     numeric,
  p_quantity       integer,
  p_discount_value numeric,
  p_discount_type  public.discount_type,
  out gross_cost   numeric,
  out final_cost   numeric,
  out error_code   text
) language plpgsql immutable as $$
begin
  gross_cost := null; final_cost := null; error_code := null;

  if p_quantity is null or p_quantity < 1 then
    error_code := 'invalid_quantity'; return;
  end if;
  if (p_discount_value is null) <> (p_discount_type is null)
     or (p_discount_value is not null and p_discount_value < 0) then
    error_code := 'invalid_discount'; return;
  end if;
  if p_discount_type = 'percent' and p_discount_value > 100 then
    error_code := 'percent_out_of_range'; return;
  end if;
  if p_unit_price is null then
    return;  -- no cost yet: nothing to compute, not an error
  end if;

  gross_cost := round(p_unit_price * p_quantity, 4);

  if p_discount_type is null then
    final_cost := gross_cost;
  elsif p_discount_type = 'percent' then
    final_cost := round(gross_cost * (1 - p_discount_value / 100), 4);
  else
    if p_discount_value > gross_cost then
      error_code := 'discount_exceeds_cost'; final_cost := null; return;
    end if;
    final_cost := round(gross_cost - p_discount_value, 4);
  end if;
end $$;

-- Arabic text for each status (used when no specific reason is given)
create or replace function app_private.status_reason(p_status public.match_status)
returns text language sql immutable as $$
  select case p_status
    when 'no_barcode'             then 'المنتج ليس له باركود — لا يمكن البحث عنه في Odoo'
    when 'barcode_not_in_odoo'    then 'الباركود غير موجود في منتجات Odoo'
    when 'multiple_odoo_products' then 'الباركود مرتبط بأكثر من منتج في Odoo — يحتاج اختيار يدوي'
    when 'no_team_po'             then 'لا يوجد طلب شراء لهذا المنتج من مشتري فريق Noon'
    when 'ambiguous_po_lines'     then 'أحدث طلب شراء فيه أكثر من سطر/سعر لنفس المنتج — يحتاج مراجعة'
    when 'discount_exceeds_cost'  then 'الخصم الثابت أكبر من إجمالي التكلفة بعد التحديث'
    when 'barcode_changed'        then 'تغيّر الباركود — التكلفة الحالية محفوظة لحد التحديث الجاي'
    when 'odoo_error'             then 'خطأ أثناء القراءة من Odoo'
    else null
  end
$$;

-- Statuses that appear on the Cost Review page
create or replace function public.is_review_status(p_status public.match_status)
returns boolean language sql immutable as $$
  select p_status not in ('matched'::public.match_status, 'not_checked'::public.match_status)
$$;

-- ---------------------------------------------------------------------
-- Caller identity / roles
--   * No JWT role (direct DB connection by the engine) or service_role → system (returns null).
--   * authenticated → must have an active profile with one of p_allowed roles.
--   * anything else → rejected.
-- ---------------------------------------------------------------------
create or replace function app_private.require_role(p_allowed public.app_role[])
returns uuid language plpgsql stable security definer
set search_path = public, app_private as $$
declare
  v_jwt_role text := auth.role();
  v_uid      uuid := auth.uid();
  v_role     public.app_role;
begin
  if v_jwt_role is null or v_jwt_role = 'service_role' then
    return null;
  end if;
  if v_jwt_role <> 'authenticated' or v_uid is null then
    raise exception 'غير مصرح' using errcode = '42501';
  end if;
  select role into v_role from public.profiles where id = v_uid and active;
  if v_role is null or not (v_role = any (p_allowed)) then
    raise exception 'ليس لديك صلاحية لهذه العملية' using errcode = '42501';
  end if;
  return v_uid;
end $$;

-- System-only operations (engine / scheduled jobs)
create or replace function app_private.require_system()
returns void language plpgsql stable as $$
begin
  perform app_private.require_role(array[]::public.app_role[]);
end $$;

create or replace function app_private.find_product(p_sku text)
returns public.products language plpgsql as $$
declare p public.products;
begin
  select * into p from public.products where upper(sku) = upper(btrim(p_sku)) for update;
  if not found then
    raise exception 'SKU غير موجود: %', p_sku using errcode = 'P0002';
  end if;
  return p;
end $$;

-- ---------------------------------------------------------------------
-- Noon selling price (never touches cost or cost history)
-- ---------------------------------------------------------------------
create or replace function app_private.record_noon_price(
  p_product_id bigint, p_price numeric, p_source public.price_source,
  p_import_run_id bigint, p_uid uuid
) returns boolean language plpgsql as $$
declare v_old numeric; v_sku text;
begin
  select noon_price, sku into v_old, v_sku from public.products where id = p_product_id;
  if p_price is not distinct from v_old then
    return false;
  end if;
  update public.products
     set noon_price = p_price, noon_price_source = p_source, noon_price_updated_at = now()
   where id = p_product_id;
  insert into public.noon_price_history (product_id, sku, previous_price, new_price, source, import_run_id, changed_by)
  values (p_product_id, v_sku, v_old, p_price, p_source, p_import_run_id, p_uid);
  return true;
end $$;

create or replace function public.set_noon_price(p_sku text, p_price numeric)
returns public.products language plpgsql security definer
set search_path = public, app_private as $$
declare v_uid uuid; p public.products;
begin
  v_uid := app_private.require_role(array['admin', 'editor']::public.app_role[]);
  if p_price is null or p_price < 0 then
    raise exception 'سعر Noon لازم يكون رقم موجب' using errcode = '22023';
  end if;
  p := app_private.find_product(p_sku);
  perform app_private.record_noon_price(p.id, round(p_price, 2), 'manual', null, v_uid);
  select * into p from public.products where id = p.id;
  return p;
end $$;

-- Noon Pricing API works by partner_sku. Applies only when it identifies exactly one product.
create or replace function public.apply_noon_api_price(p_partner_sku text, p_price numeric)
returns text language plpgsql security definer
set search_path = public, app_private as $$
declare v_ids bigint[];
begin
  perform app_private.require_system();
  if p_price is null or p_price < 0 then
    return 'invalid_price';
  end if;
  select array_agg(id) into v_ids from public.products where partner_sku = btrim(p_partner_sku);
  if v_ids is null then
    return 'not_found';
  elsif array_length(v_ids, 1) > 1 then
    return 'ambiguous_partner_sku';
  end if;
  if app_private.record_noon_price(v_ids[1], round(p_price, 2), 'api', null, null) then
    return 'updated';
  end if;
  return 'unchanged';
end $$;

-- ---------------------------------------------------------------------
-- Manual quantity / discount (logged in cost history; Odoo unit price untouched)
-- ---------------------------------------------------------------------
create or replace function app_private.apply_manual_change(
  p public.products, p_quantity integer, p_discount_value numeric,
  p_discount_type public.discount_type, p_change public.cost_change_type, p_uid uuid
) returns public.products language plpgsql as $$
declare c record; v_status public.match_status; v_reason text;
begin
  select * into c from public.calc_final_cost(p.unit_price, p_quantity, p_discount_value, p_discount_type);

  if c.error_code = 'invalid_quantity' then
    raise exception 'عدد القطع لازم يكون 1 أو أكثر' using errcode = '22023';
  elsif c.error_code = 'invalid_discount' then
    raise exception 'قيمة الخصم ونوعه لازم يتحددوا مع بعض، والقيمة مش سالبة' using errcode = '22023';
  elsif c.error_code = 'percent_out_of_range' then
    raise exception 'نسبة الخصم لازم تكون بين 0 و 100' using errcode = '22023';
  elsif c.error_code = 'discount_exceeds_cost' then
    raise exception 'الخصم الثابت (%) أكبر من إجمالي التكلفة (%)',
      p_discount_value, round(p.unit_price * p_quantity, 4) using errcode = '22023';
  end if;

  v_status := p.match_status;
  v_reason := p.review_reason;
  if p.match_status = 'discount_exceeds_cost' and c.final_cost is not null then
    v_status := 'matched'; v_reason := null;   -- the manual change resolved it
  end if;

  insert into public.cost_history (
    product_id, sku, change_type,
    previous_unit_price, new_unit_price, previous_final_cost, new_final_cost, gross_cost,
    previous_quantity, quantity, previous_discount_value, previous_discount_type, discount_value, discount_type,
    source_po, source_po_id, source_po_line_id, buyer_name, buyer_odoo_id, order_date,
    odoo_product_id, odoo_product_ref, uom_name, changed_by)
  values (
    p.id, p.sku, p_change,
    p.unit_price, p.unit_price, p.final_cost, c.final_cost, c.gross_cost,
    p.quantity, p_quantity, p.discount_value, p.discount_type, p_discount_value, p_discount_type,
    p.cost_source_po, p.cost_source_po_id, p.cost_source_po_line_id, p.cost_buyer_name, p.cost_buyer_odoo_id, p.cost_order_date,
    p.odoo_product_id, p.odoo_product_ref, p.uom_name, p_uid);

  update public.products
     set quantity = p_quantity, discount_value = p_discount_value, discount_type = p_discount_type,
         gross_cost = c.gross_cost, final_cost = c.final_cost,
         match_status = v_status, review_reason = v_reason
   where id = p.id
  returning * into p;
  return p;
end $$;

create or replace function public.set_product_quantity(p_sku text, p_quantity integer)
returns public.products language plpgsql security definer
set search_path = public, app_private as $$
declare v_uid uuid; p public.products;
begin
  v_uid := app_private.require_role(array['admin', 'editor']::public.app_role[]);
  p := app_private.find_product(p_sku);
  if p_quantity is not distinct from p.quantity then
    return p;
  end if;
  return app_private.apply_manual_change(p, p_quantity, p.discount_value, p.discount_type, 'manual_quantity', v_uid);
end $$;

-- Pass nulls for both to remove the discount.
create or replace function public.set_product_discount(p_sku text, p_discount_value numeric, p_discount_type public.discount_type)
returns public.products language plpgsql security definer
set search_path = public, app_private as $$
declare v_uid uuid; p public.products;
begin
  v_uid := app_private.require_role(array['admin', 'editor']::public.app_role[]);
  p := app_private.find_product(p_sku);
  if p_discount_value is not distinct from p.discount_value and p_discount_type is not distinct from p.discount_type then
    return p;
  end if;
  return app_private.apply_manual_change(p, p.quantity, p_discount_value, p_discount_type, 'manual_discount', v_uid);
end $$;

-- ---------------------------------------------------------------------
-- Cost refresh (called by the engine for every SKU in a run)
-- ---------------------------------------------------------------------
create or replace function public.start_cost_run(p_trigger public.run_trigger)
returns bigint language plpgsql security definer
set search_path = public, app_private as $$
declare v_id bigint;
begin
  perform app_private.require_system();
  insert into public.cost_runs (trigger) values (p_trigger) returning id into v_id;
  return v_id;
end $$;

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
  p_details          jsonb       default '{}'
) returns text language plpgsql security definer
set search_path = public, app_private as $$
declare
  p        public.products;
  c        record;
  v_status public.match_status;
  v_reason text;
  v_result text;
  v_run    public.run_status;
begin
  perform app_private.require_system();

  select status into v_run from public.cost_runs where id = p_run_id;
  if v_run is distinct from 'running' then
    raise exception 'عملية التحديث % غير موجودة أو منتهية', p_run_id using errcode = 'P0001';
  end if;
  if p_outcome in ('not_checked', 'barcode_changed', 'discount_exceeds_cost') then
    raise exception 'نتيجة غير صالحة من المحرك: %', p_outcome using errcode = '22023';
  end if;

  p := app_private.find_product(p_sku);

  if p_outcome = 'matched' then
    if p_unit_price is null or p_unit_price < 0 or p_po_line_id is null then
      raise exception 'نتيجة matched بدون سعر وحدة أو سطر طلب شراء (SKU %)', p_sku using errcode = '22023';
    end if;

    select * into c from public.calc_final_cost(p_unit_price, p.quantity, p.discount_value, p.discount_type);
    if c.error_code = 'discount_exceeds_cost' then
      v_status := 'discount_exceeds_cost';
      v_reason := format('الخصم الثابت (%s) أكبر من إجمالي التكلفة بعد التحديث (%s)',
                         p.discount_value, round(p_unit_price * p.quantity, 4));
    else
      v_status := 'matched';
      v_reason := null;
    end if;

    if p.cost_source_po_line_id is not distinct from p_po_line_id
       and p.unit_price is not distinct from p_unit_price
       and p.uom_name is not distinct from p_uom_name then
      -- Same PO line as last time: nothing new to log.
      update public.products
         set gross_cost = c.gross_cost, final_cost = c.final_cost,
             match_status = v_status, review_reason = v_reason, last_checked_at = now()
       where id = p.id;
      v_result := 'cost_unchanged';
    else
      -- A different (newer) PO line: always logged, even at the same price.
      insert into public.cost_history (
        product_id, sku, change_type,
        previous_unit_price, new_unit_price, previous_final_cost, new_final_cost, gross_cost,
        previous_quantity, quantity, previous_discount_value, previous_discount_type, discount_value, discount_type,
        source_po, source_po_id, source_po_line_id, buyer_name, buyer_odoo_id, order_date,
        odoo_product_id, odoo_product_ref, uom_name, note, cost_run_id)
      values (
        p.id, p.sku, 'odoo_refresh',
        p.unit_price, p_unit_price, p.final_cost, c.final_cost, c.gross_cost,
        p.quantity, p.quantity, p.discount_value, p.discount_type, p.discount_value, p.discount_type,
        p_po_name, p_po_id, p_po_line_id, p_buyer_name, p_buyer_odoo_id, p_order_date,
        p_odoo_product_id, p_odoo_product_ref, p_uom_name, v_reason, p_run_id);

      update public.products
         set unit_price = p_unit_price, uom_name = p_uom_name,
             gross_cost = c.gross_cost, final_cost = c.final_cost,
             cost_source_po = p_po_name, cost_source_po_id = p_po_id, cost_source_po_line_id = p_po_line_id,
             cost_buyer_name = p_buyer_name, cost_buyer_odoo_id = p_buyer_odoo_id, cost_order_date = p_order_date,
             odoo_product_id = p_odoo_product_id, odoo_product_ref = p_odoo_product_ref,
             cost_updated_at = now(), match_status = v_status, review_reason = v_reason, last_checked_at = now()
       where id = p.id;
      v_result := 'cost_updated';
    end if;
  else
    -- No reliable cost found: keep any existing cost, mark for review with the reason.
    v_status := p_outcome;
    v_reason := coalesce(nullif(btrim(p_reason), ''), app_private.status_reason(p_outcome));
    update public.products
       set match_status = v_status, review_reason = v_reason, last_checked_at = now()
     where id = p.id;
    v_result := 'review';
  end if;

  insert into public.cost_run_results (cost_run_id, product_id, sku, outcome, result, reason, details)
  values (p_run_id, p.id, p.sku, v_status, v_result, v_reason, coalesce(p_details, '{}'));

  return v_result;
end $$;

create or replace function public.finish_cost_run(p_run_id bigint, p_status public.run_status, p_error text default null)
returns jsonb language plpgsql security definer
set search_path = public, app_private as $$
declare v_counts jsonb;
begin
  perform app_private.require_system();
  if p_status = 'running' then
    raise exception 'الحالة النهائية لازم تكون completed أو failed' using errcode = '22023';
  end if;
  select jsonb_build_object(
           'total',          count(*),
           'cost_updated',   count(*) filter (where result = 'cost_updated'),
           'cost_unchanged', count(*) filter (where result = 'cost_unchanged'),
           'review',         count(*) filter (where result = 'review'),
           'by_outcome',     coalesce((select jsonb_object_agg(outcome, n) from (
                               select outcome, count(*) n from public.cost_run_results
                                where cost_run_id = p_run_id group by outcome) s), '{}'::jsonb))
    into v_counts
    from public.cost_run_results where cost_run_id = p_run_id;

  update public.cost_runs
     set status = p_status, counts = v_counts, error_message = p_error, finished_at = now()
   where id = p_run_id and status = 'running';
  if not found then
    raise exception 'عملية التحديث % غير موجودة أو منتهية', p_run_id using errcode = 'P0001';
  end if;
  return v_counts;
end $$;

-- ---------------------------------------------------------------------
-- Noon catalog import (Excel or API) — one transaction, SKU is the key.
--
-- p_rows: JSON array of objects, already mapped to system field names:
--   {"row_no": 2, "sku": "...", "partner_sku": "...", "product_name": "...",
--    "barcode": "...", "category": "...", "noon_url": "...", "noon_price": "..."}
-- Rules:
--   * new SKU → insert (quantity 1, no cost).
--   * existing SKU → update name / barcode / price / category / url / partner_sku only.
--   * cost, quantity, discount and cost history are never touched.
--   * SKUs missing from the file are not deleted.
--   * a field that is absent from the mapping, or an empty cell, does not overwrite the stored value.
--   * a SKU repeated inside the same file → every occurrence is rejected as an error.
--   * barcode changed on an existing SKU → status barcode_changed, cost kept.
-- ---------------------------------------------------------------------
create or replace function app_private.clean_text(p text)
returns text language sql immutable as $$
  select nullif(btrim(regexp_replace(coalesce(p, ''), '\s+', ' ', 'g')), '')
$$;

create or replace function app_private.clean_barcode(p text)
returns text language plpgsql immutable as $$
declare v text := nullif(regexp_replace(coalesce(p, ''), '\s', '', 'g'), '');
begin
  if v is null then return null; end if;
  if v ~ '^[0-9]+\.0+$' then
    v := split_part(v, '.', 1);            -- 6281234567890.0 → 6281234567890
  end if;
  if v ~* '^[0-9.]+e\+?[0-9]+$' then
    raise exception 'الباركود "%" مكتوب بصيغة علمية من Excel — لازم يتصدّر كنص', p using errcode = '22023';
  end if;
  return v;
end $$;

create or replace function app_private.parse_price(p text)
returns numeric language plpgsql immutable as $$
declare v text := nullif(replace(replace(btrim(coalesce(p, '')), ',', ''), 'SAR', ''), ''); n numeric;
begin
  if v is null then return null; end if;
  begin
    n := btrim(v)::numeric;
  exception when others then
    raise exception 'سعر غير صالح: "%"', p using errcode = '22023';
  end;
  if n < 0 then
    raise exception 'سعر سالب: "%"', p using errcode = '22023';
  end if;
  return round(n, 2);
end $$;

create or replace function public.import_noon_catalog(
  p_source         public.price_source,
  p_file_name      text,
  p_file_path      text,
  p_column_mapping jsonb,
  p_rows           jsonb
) returns jsonb language plpgsql security definer
set search_path = public, app_private as $$
declare
  v_uid       uuid;
  v_run       bigint;
  r           record;
  p           public.products;
  v_sku       text;
  v_partner   text; v_name text; v_barcode text; v_category text; v_url text; v_price numeric;
  v_changes   jsonb;
  v_dups      text[];
  v_new int := 0; v_upd int := 0; v_same int := 0; v_err int := 0; v_total int := 0; v_needs int := 0;
  v_touched   bigint[] := '{}';
  v_status    public.match_status;
  v_reason    text;
begin
  v_uid := app_private.require_role(array['admin', 'editor']::public.app_role[]);
  if p_source not in ('excel', 'api') then
    raise exception 'مصدر استيراد غير صالح: %', p_source using errcode = '22023';
  end if;
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' then
    raise exception 'بيانات الاستيراد لازم تكون قائمة صفوف' using errcode = '22023';
  end if;

  insert into public.import_runs (source, file_name, file_path, column_mapping, started_by)
  values (p_source, p_file_name, p_file_path, coalesce(p_column_mapping, '{}'), v_uid)
  returning id into v_run;

  -- SKUs repeated inside this file
  select coalesce(array_agg(k), '{}') into v_dups from (
    select upper(app_private.clean_text(e->>'sku')) k
      from jsonb_array_elements(p_rows) e
     where app_private.clean_text(e->>'sku') is not null
     group by 1 having count(*) > 1) d;

  for r in
    select e as val, ord from jsonb_array_elements(p_rows) with ordinality as t(e, ord)
  loop
    v_total := v_total + 1;
    v_sku := app_private.clean_text(r.val->>'sku');
    begin
      if v_sku is null then
        raise exception 'SKU فارغ' using errcode = '22023';
      end if;
      if upper(v_sku) = any (v_dups) then
        raise exception 'SKU مكرر داخل نفس الملف — لم يُعتمد أي من الصفوف المكررة' using errcode = '22023';
      end if;

      v_partner  := app_private.clean_text(r.val->>'partner_sku');
      v_name     := app_private.clean_text(r.val->>'product_name');
      v_barcode  := app_private.clean_barcode(r.val->>'barcode');
      v_category := app_private.clean_text(r.val->>'category');
      v_url      := app_private.clean_text(r.val->>'noon_url');
      v_price    := app_private.parse_price(r.val->>'noon_price');

      select * into p from public.products where upper(sku) = upper(v_sku) for update;

      if not found then
        v_status := case when v_barcode is null then 'no_barcode' else 'not_checked' end;
        insert into public.products (sku, partner_sku, product_name, barcode, category, noon_url, match_status, review_reason)
        values (v_sku, v_partner, v_name, v_barcode, v_category, v_url, v_status, app_private.status_reason(v_status))
        returning * into p;
        if v_price is not null then
          perform app_private.record_noon_price(p.id, v_price, p_source, v_run, v_uid);
        end if;
        insert into public.import_row_results (import_run_id, row_no, sku, action)
        values (v_run, coalesce((r.val->>'row_no')::int, r.ord::int), v_sku, 'new');
        v_new := v_new + 1;
      else
        v_changes := '{}';
        if v_partner  is not null and v_partner  is distinct from p.partner_sku  then v_changes := v_changes || jsonb_build_object('partner_sku',  jsonb_build_object('old', p.partner_sku,  'new', v_partner));  end if;
        if v_name     is not null and v_name     is distinct from p.product_name then v_changes := v_changes || jsonb_build_object('product_name', jsonb_build_object('old', p.product_name, 'new', v_name));     end if;
        if v_barcode  is not null and v_barcode  is distinct from p.barcode      then v_changes := v_changes || jsonb_build_object('barcode',      jsonb_build_object('old', p.barcode,      'new', v_barcode));  end if;
        if v_category is not null and v_category is distinct from p.category     then v_changes := v_changes || jsonb_build_object('category',     jsonb_build_object('old', p.category,     'new', v_category)); end if;
        if v_url      is not null and v_url      is distinct from p.noon_url     then v_changes := v_changes || jsonb_build_object('noon_url',     jsonb_build_object('old', p.noon_url,     'new', v_url));      end if;
        if v_price    is not null and v_price    is distinct from p.noon_price   then v_changes := v_changes || jsonb_build_object('noon_price',   jsonb_build_object('old', p.noon_price,   'new', v_price));    end if;

        if v_changes = '{}'::jsonb then
          insert into public.import_row_results (import_run_id, row_no, sku, action)
          values (v_run, coalesce((r.val->>'row_no')::int, r.ord::int), p.sku, 'unchanged');
          v_same := v_same + 1;
        else
          v_status := p.match_status;
          v_reason := p.review_reason;
          if v_changes ? 'barcode' then
            if p.barcode is not null then
              v_status := 'barcode_changed';
              v_reason := format('تغيّر الباركود من %s إلى %s — التكلفة الحالية محفوظة لحد التحديث الجاي', p.barcode, v_barcode);
            elsif p.match_status = 'no_barcode' then
              v_status := 'not_checked';
              v_reason := null;
            end if;
          end if;

          update public.products
             set partner_sku  = coalesce(v_partner,  partner_sku),
                 product_name = coalesce(v_name,     product_name),
                 barcode      = coalesce(v_barcode,  barcode),
                 category     = coalesce(v_category, category),
                 noon_url     = coalesce(v_url,      noon_url),
                 match_status = v_status,
                 review_reason = v_reason
           where id = p.id;
          if v_changes ? 'noon_price' then
            perform app_private.record_noon_price(p.id, v_price, p_source, v_run, v_uid);
          end if;

          insert into public.import_row_results (import_run_id, row_no, sku, action, changes)
          values (v_run, coalesce((r.val->>'row_no')::int, r.ord::int), p.sku, 'updated', v_changes);
          v_upd := v_upd + 1;
        end if;
      end if;
      v_touched := v_touched || p.id;
    exception when sqlstate '22023' or sqlstate '22P02' or sqlstate '22003' then
      insert into public.import_row_results (import_run_id, row_no, sku, action, error)
      values (v_run, coalesce((r.val->>'row_no')::int, r.ord::int), v_sku, 'error', sqlerrm);
      v_err := v_err + 1;
    end;
  end loop;

  select count(*) into v_needs from public.products where id = any (v_touched) and unit_price is null;

  update public.import_runs
     set status = 'completed', total_rows = v_total, new_count = v_new, updated_count = v_upd,
         unchanged_count = v_same, error_count = v_err, needs_cost_count = v_needs, finished_at = now()
   where id = v_run;

  return jsonb_build_object(
    'import_run_id', v_run, 'total', v_total, 'new', v_new, 'updated', v_upd,
    'unchanged', v_same, 'errors', v_err, 'needs_cost', v_needs);
end $$;

-- ---------------------------------------------------------------------
-- Read helpers for the UI (run with the caller's permissions)
-- ---------------------------------------------------------------------
create or replace function public.dashboard_stats()
returns jsonb language sql stable security invoker
set search_path = public, app_private as $$
  select jsonb_build_object(
    'total_products',        (select count(*) from public.products),
    'with_cost',             (select count(*) from public.products where unit_price is not null),
    'without_cost',          (select count(*) from public.products where unit_price is null),
    'needing_review',        (select count(*) from public.products where public.is_review_status(match_status)),
    'last_import_at',        (select max(finished_at) from public.import_runs where status = 'completed'),
    'last_cost_update_at',   (select max(cost_updated_at) from public.products),
    'last_cost_run_at',      (select max(finished_at) from public.cost_runs where status = 'completed')
  )
$$;

create view public.v_review_products with (security_invoker = true) as
  select id, sku, partner_sku, product_name, barcode, category, match_status, review_reason,
         unit_price, final_cost, cost_source_po, cost_updated_at, last_checked_at
    from public.products
   where public.is_review_status(match_status);
