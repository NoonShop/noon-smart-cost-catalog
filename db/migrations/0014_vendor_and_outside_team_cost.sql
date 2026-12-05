-- =====================================================================
-- Noon Smart Cost Catalog — 0014: vendor (supplier) + fallback to a purchase order outside the team
--
-- Owner decisions (2026-11-29):
--   * The vendor of the purchase order (Odoo purchase.order.partner_id, "Vendor") is fetched on every
--     sync and shown with the cost source; it is also logged in the cost history.
--   * When no confirmed purchase order from the Noon team exists, the cost is taken from the latest
--     confirmed purchase order of anyone whose line quantity is greater than 20 pieces
--     (app_settings.outside_team_min_qty). It counts as a cost (not a review item) but carries a note:
--     status matched_outside_team.
-- Field names checked in the Odoo discovery report #2: purchase.order.partner_id (many2one res.partner,
-- "Vendor"), purchase.order.line.product_qty (float, "Quantity").
-- =====================================================================

alter table public.products
  add column cost_vendor_name    text,
  add column cost_vendor_odoo_id integer,
  add column cost_po_qty         numeric(14,4);
alter table public.cost_history
  add column vendor_name    text,
  add column vendor_odoo_id integer,
  add column po_qty         numeric(14,4);

create or replace function app_private.status_reason(p_status public.match_status)
returns text language sql immutable set search_path = '' as $$
  select case p_status::text
    when 'no_barcode'             then 'المنتج ليس له باركود — لا يمكن البحث عنه في Odoo'
    when 'barcode_not_in_odoo'    then 'الباركود غير موجود في منتجات Odoo'
    when 'multiple_odoo_products' then 'الباركود مرتبط بأكثر من منتج في Odoo — يحتاج اختيار يدوي'
    when 'no_team_po'             then 'لا يوجد طلب شراء لهذا المنتج من مشتري فريق Noon'
    when 'ambiguous_po_lines'     then 'أحدث طلب شراء فيه أكثر من سطر/سعر لنفس المنتج — يحتاج مراجعة'
    when 'discount_exceeds_cost'  then 'الخصم الثابت أكبر من إجمالي التكلفة بعد التحديث'
    when 'barcode_changed'        then 'تغيّر الباركود — التكلفة الحالية محفوظة لحد التحديث الجاي'
    when 'odoo_error'             then 'خطأ أثناء القراءة من Odoo'
    when 'matched_outside_team'   then 'مفيش طلب شراء من فريق Noon — التكلفة من آخر طلب شراء لمشتري من خارج الفريق بكمية كبيرة'
    else null
  end
$$;

-- a cost from outside the team is a cost with a note, not a review item
create or replace function public.is_review_status(p_status public.match_status)
returns boolean language sql immutable set search_path = '' as $$
  select p_status::text not in ('matched', 'not_checked', 'manual_cost', 'matched_outside_team')
$$;

-- Odoo field mapping: add the two checked fields to the approved mapping (only where a mapping was approved)
update public.app_settings
   set value = jsonb_set(jsonb_set(value,
         '{fields,order_vendor}', '{"model": "purchase.order", "name": "partner_id", "type": "many2one"}'),
         '{fields,line_qty}',     '{"model": "purchase.order.line", "name": "product_qty", "type": "float"}'),
       updated_at = now()
 where key = 'odoo_field_mapping' and value->'fields' ? 'order_buyers';

insert into public.app_settings (key, value) values ('outside_team_min_qty', '20')
on conflict (key) do nothing;

-- ---------- cost result: + vendor, + quantity, + matched_outside_team ----------
drop function public.apply_cost_result(bigint, text, public.match_status, text, numeric, text, text,
  integer, integer, text, integer, timestamptz, integer, text, jsonb);
drop function app_private.apply_cost_result_core(bigint, text, public.match_status, text, numeric, text, text,
  integer, integer, text, integer, timestamptz, integer, text, jsonb);

create function app_private.apply_cost_result_core(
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
  if p_outcome in ('not_checked', 'barcode_changed', 'discount_exceeds_cost', 'manual_cost') then
    raise exception 'نتيجة غير صالحة من المحرك: %', p_outcome using errcode = '22023';
  end if;

  p := app_private.find_product(p_sku);

  if p_outcome in ('matched', 'matched_outside_team') then
    if p_unit_price is null or p_unit_price < 0 or p_po_line_id is null then
      raise exception 'نتيجة % بدون سعر وحدة أو سطر طلب شراء (SKU %)', p_outcome, p_sku using errcode = '22023';
    end if;

    select * into c from public.calc_final_cost(p_unit_price, p.quantity, p.discount_value, p.discount_type);
    if c.error_code = 'discount_exceeds_cost' then
      v_status := 'discount_exceeds_cost';
      v_reason := format('الخصم الثابت (%s) أكبر من إجمالي التكلفة بعد التحديث (%s)',
                         p.discount_value, round(p_unit_price * p.quantity, 4));
    elsif p_outcome = 'matched_outside_team' then
      -- Owner decision 2026-11-29: no team PO → latest PO of anyone with a large enough quantity, with a note
      v_status := 'matched_outside_team';
      v_reason := coalesce(nullif(btrim(p_reason), ''), app_private.status_reason('matched_outside_team'));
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
             cost_vendor_name = coalesce(p_vendor_name, cost_vendor_name),
             cost_vendor_odoo_id = coalesce(p_vendor_odoo_id, cost_vendor_odoo_id),
             cost_po_qty = coalesce(p_po_qty, cost_po_qty),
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
        odoo_product_id, odoo_product_ref, uom_name, note, cost_run_id,
        vendor_name, vendor_odoo_id, po_qty)
      values (
        p.id, p.sku, 'odoo_refresh',
        p.unit_price, p_unit_price, p.final_cost, c.final_cost, c.gross_cost,
        p.quantity, p.quantity, p.discount_value, p.discount_type, p.discount_value, p.discount_type,
        p_po_name, p_po_id, p_po_line_id, p_buyer_name, p_buyer_odoo_id, p_order_date,
        p_odoo_product_id, p_odoo_product_ref, p_uom_name, v_reason, p_run_id,
        p_vendor_name, p_vendor_odoo_id, p_po_qty);

      update public.products
         set unit_price = p_unit_price, uom_name = p_uom_name,
             gross_cost = c.gross_cost, final_cost = c.final_cost,
             cost_source_po = p_po_name, cost_source_po_id = p_po_id, cost_source_po_line_id = p_po_line_id,
             cost_buyer_name = p_buyer_name, cost_buyer_odoo_id = p_buyer_odoo_id, cost_order_date = p_order_date,
             cost_vendor_name = p_vendor_name, cost_vendor_odoo_id = p_vendor_odoo_id, cost_po_qty = p_po_qty,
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

create function public.apply_cost_result(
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

revoke all on function app_private.apply_cost_result_core(bigint, text, public.match_status, text, numeric, text, text,
  integer, integer, text, integer, timestamptz, integer, text, jsonb, text, integer, numeric) from public, anon, authenticated, service_role;
revoke all on function public.apply_cost_result(bigint, text, public.match_status, text, numeric, text, text,
  integer, integer, text, integer, timestamptz, integer, text, jsonb, text, integer, numeric) from public, anon, authenticated;
grant execute on function public.apply_cost_result(bigint, text, public.match_status, text, numeric, text, text,
  integer, integer, text, integer, timestamptz, integer, text, jsonb, text, integer, numeric) to service_role;
