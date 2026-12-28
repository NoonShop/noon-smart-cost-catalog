-- Noon Smart Cost Catalog — 0135: the cost from Odoo is the average purchase price of the last 3 months
-- (owner, 2026-12-28) — weighted by quantity, whoever the buyer; orders of `outside_team_min_qty` (20) pieces or
-- fewer are left out unless they are all there is; nothing in 3 months → the latest order. The engine works the
-- average out (engine/noon_catalog/cost_refresh.py); here a matched cost now keeps how it was made as its note
-- (products.review_reason, cost_history.note), so the product page can show it.

CREATE OR REPLACE FUNCTION app_private.apply_cost_result_core(p_run_id bigint, p_sku text, p_outcome match_status, p_reason text DEFAULT NULL::text, p_unit_price numeric DEFAULT NULL::numeric, p_uom_name text DEFAULT NULL::text, p_po_name text DEFAULT NULL::text, p_po_id integer DEFAULT NULL::integer, p_po_line_id integer DEFAULT NULL::integer, p_buyer_name text DEFAULT NULL::text, p_buyer_odoo_id integer DEFAULT NULL::integer, p_order_date timestamp with time zone DEFAULT NULL::timestamp with time zone, p_odoo_product_id integer DEFAULT NULL::integer, p_odoo_product_ref text DEFAULT NULL::text, p_details jsonb DEFAULT '{}'::jsonb, p_vendor_name text DEFAULT NULL::text, p_vendor_odoo_id integer DEFAULT NULL::integer, p_po_qty numeric DEFAULT NULL::numeric)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'app_private'
AS $function$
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
      -- how the cost was made (e.g. «متوسط 3 سطر شراء في آخر 3 شهور…», 2026-12-28): kept with the product
      v_reason := nullif(btrim(p_reason), '');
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
end $function$;

revoke all on function app_private.apply_cost_result_core(bigint, text, public.match_status, text, numeric, text, text,
  integer, integer, text, integer, timestamptz, integer, text, jsonb, text, integer, numeric) from public, anon, authenticated;

select app_private.accounts_sync();
