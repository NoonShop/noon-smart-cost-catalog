-- =====================================================================
-- Noon Smart Cost Catalog — 0010: edit product details + manual (locked) cost
--
-- Owner decisions (2026-11-28):
--   * Any product's details can be edited from the UI (admin / editor).
--   * The Noon SKU itself is NOT editable (it is the key used by imports).
--   * A unit cost can be typed in by hand. It is locked: Odoo refreshes never
--     change it until someone removes the lock. Every change is logged.
-- =====================================================================

-- ---------- Lock flag ----------
alter table public.products add column cost_locked boolean not null default false;
comment on column public.products.unit_price is
  'Unit cost: from the Odoo PO line, or typed in by hand when cost_locked (manual cost).';

-- A locked product always shows the manual_cost status (whatever an import or edit tried to set)
create or replace function app_private.keep_manual_cost_status()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.cost_locked then
    new.match_status := 'manual_cost';
    new.review_reason := null;
  end if;
  return new;
end $$;
create trigger products_manual_cost_status before insert or update on public.products
  for each row execute function app_private.keep_manual_cost_status();

-- manual_cost is not a review status
create or replace function public.is_review_status(p_status public.match_status)
returns boolean language sql immutable set search_path = '' as $$
  select p_status::text not in ('matched', 'not_checked', 'manual_cost')
$$;

-- ---------- Product detail edits (audit log, append-only) ----------
create table public.product_edits (
  id          bigint generated always as identity primary key,
  product_id  bigint not null references public.products (id),
  sku         text not null,
  changes     jsonb not null,           -- {"field": {"old": ..., "new": ...}}
  changed_by  uuid,
  created_at  timestamptz not null default now()
);
create index product_edits_product_idx on public.product_edits (product_id, created_at desc);
create trigger product_edits_append_only before update or delete on public.product_edits
  for each row execute function app_private.forbid_change();
alter table public.product_edits enable row level security;
create policy members_read on public.product_edits for select to authenticated
  using (app_private.is_active_member());
revoke all on public.product_edits from anon, authenticated;
grant select on public.product_edits to authenticated;

-- Replaces name / partner SKU / barcode / category / URL with the given values
-- (empty → cleared). The SKU, cost, quantity and discount are not touched here.
create or replace function public.update_product_details(
  p_sku text, p_partner_sku text, p_product_name text, p_barcode text, p_category text, p_noon_url text
) returns public.products language plpgsql security definer
set search_path = public, app_private as $$
declare
  v_uid uuid; p public.products;
  v_partner text := app_private.clean_text(p_partner_sku);
  v_name    text := app_private.clean_text(p_product_name);
  v_barcode text := app_private.clean_barcode(p_barcode);
  v_cat     text := app_private.clean_text(p_category);
  v_url     text := app_private.clean_text(p_noon_url);
  v_changes jsonb := '{}';
  v_status  public.match_status; v_reason text;
begin
  v_uid := app_private.require_role(array['admin', 'editor']::public.app_role[]);
  p := app_private.find_product(p_sku);

  if v_url is not null and v_url !~* '^https?://' then
    raise exception 'رابط المنتج لازم يبدأ بـ http:// أو https://' using errcode = '22023';
  end if;

  if v_partner is distinct from p.partner_sku  then v_changes := v_changes || jsonb_build_object('partner_sku',  jsonb_build_object('old', p.partner_sku,  'new', v_partner)); end if;
  if v_name    is distinct from p.product_name then v_changes := v_changes || jsonb_build_object('product_name', jsonb_build_object('old', p.product_name, 'new', v_name));    end if;
  if v_barcode is distinct from p.barcode      then v_changes := v_changes || jsonb_build_object('barcode',      jsonb_build_object('old', p.barcode,      'new', v_barcode)); end if;
  if v_cat     is distinct from p.category     then v_changes := v_changes || jsonb_build_object('category',     jsonb_build_object('old', p.category,     'new', v_cat));     end if;
  if v_url     is distinct from p.noon_url     then v_changes := v_changes || jsonb_build_object('noon_url',     jsonb_build_object('old', p.noon_url,     'new', v_url));     end if;

  if v_changes = '{}'::jsonb then
    return p;
  end if;

  -- Barcode rules (same as the import): cost is kept, status tells what to do next.
  v_status := p.match_status; v_reason := p.review_reason;
  if v_changes ? 'barcode' then
    if v_barcode is null then
      v_status := 'no_barcode';
      v_reason := app_private.status_reason('no_barcode');
    elsif p.barcode is not null then
      v_status := 'barcode_changed';
      v_reason := format('تغيّر الباركود من %s إلى %s — التكلفة الحالية محفوظة لحد التحديث الجاي', p.barcode, v_barcode);
    else
      v_status := 'not_checked';
      v_reason := null;
    end if;
  end if;

  update public.products
     set partner_sku = v_partner, product_name = v_name, barcode = v_barcode,
         category = v_cat, noon_url = v_url, match_status = v_status, review_reason = v_reason
   where id = p.id
  returning * into p;

  insert into public.product_edits (product_id, sku, changes, changed_by)
  values (p.id, p.sku, v_changes, v_uid);
  return p;
end $$;

-- ---------- Manual cost (locked) ----------
create or replace function public.set_manual_cost(p_sku text, p_unit_price numeric, p_note text default null)
returns public.products language plpgsql security definer
set search_path = public, app_private as $$
declare v_uid uuid; p public.products; c record; v_price numeric;
begin
  v_uid := app_private.require_role(array['admin', 'editor']::public.app_role[]);
  p := app_private.find_product(p_sku);

  if p_unit_price is null or p_unit_price < 0 then
    raise exception 'تكلفة الوحدة لازم تكون رقم 0 أو أكبر' using errcode = '22023';
  end if;
  v_price := round(p_unit_price, 4);
  if p.cost_locked and p.unit_price is not distinct from v_price then
    return p;
  end if;

  select * into c from public.calc_final_cost(v_price, p.quantity, p.discount_value, p.discount_type);
  if c.error_code = 'discount_exceeds_cost' then
    raise exception 'الخصم الثابت (%) أكبر من إجمالي التكلفة (%) — عدّل الخصم الأول',
      p.discount_value, round(v_price * p.quantity, 4) using errcode = '22023';
  end if;

  insert into public.cost_history (
    product_id, sku, change_type,
    previous_unit_price, new_unit_price, previous_final_cost, new_final_cost, gross_cost,
    previous_quantity, quantity, previous_discount_value, previous_discount_type, discount_value, discount_type,
    odoo_product_id, odoo_product_ref, note, changed_by)
  values (
    p.id, p.sku, 'manual_cost',
    p.unit_price, v_price, p.final_cost, c.final_cost, c.gross_cost,
    p.quantity, p.quantity, p.discount_value, p.discount_type, p.discount_value, p.discount_type,
    p.odoo_product_id, p.odoo_product_ref, app_private.clean_text(p_note), v_uid);

  update public.products
     set unit_price = v_price, uom_name = null, gross_cost = c.gross_cost, final_cost = c.final_cost,
         cost_source_po = null, cost_source_po_id = null, cost_source_po_line_id = null,
         cost_buyer_name = null, cost_buyer_odoo_id = null, cost_order_date = null,
         cost_locked = true, cost_updated_at = now()
   where id = p.id
  returning * into p;
  return p;
end $$;

-- Removes the lock: the cost stays as it is until the next Odoo refresh replaces it.
create or replace function public.unlock_manual_cost(p_sku text)
returns public.products language plpgsql security definer
set search_path = public, app_private as $$
declare v_uid uuid; p public.products;
begin
  v_uid := app_private.require_role(array['admin', 'editor']::public.app_role[]);
  p := app_private.find_product(p_sku);
  if not p.cost_locked then
    return p;
  end if;

  insert into public.cost_history (
    product_id, sku, change_type,
    previous_unit_price, new_unit_price, previous_final_cost, new_final_cost, gross_cost,
    previous_quantity, quantity, previous_discount_value, previous_discount_type, discount_value, discount_type,
    odoo_product_id, odoo_product_ref, note, changed_by)
  values (
    p.id, p.sku, 'manual_cost_unlock',
    p.unit_price, p.unit_price, p.final_cost, p.final_cost, p.gross_cost,
    p.quantity, p.quantity, p.discount_value, p.discount_type, p.discount_value, p.discount_type,
    p.odoo_product_id, p.odoo_product_ref, 'إلغاء تثبيت التكلفة اليدوية', v_uid);

  update public.products
     set cost_locked = false, match_status = 'not_checked',
         review_reason = 'تم إلغاء تثبيت التكلفة اليدوية — هتتحدث من Odoo في المزامنة الجاية'
   where id = p.id
  returning * into p;
  return p;
end $$;

-- ---------- Cost refresh skips locked products ----------
alter table public.cost_run_results drop constraint cost_run_results_result_check;
alter table public.cost_run_results add constraint cost_run_results_result_check
  check (result in ('cost_updated', 'cost_unchanged', 'review', 'skipped_locked'));

alter function public.apply_cost_result(bigint, text, public.match_status, text, numeric, text, text,
  integer, integer, text, integer, timestamptz, integer, text, jsonb) rename to apply_cost_result_core;
alter function public.apply_cost_result_core(bigint, text, public.match_status, text, numeric, text, text,
  integer, integer, text, integer, timestamptz, integer, text, jsonb) set schema app_private;
revoke all on function app_private.apply_cost_result_core(bigint, text, public.match_status, text, numeric, text, text,
  integer, integer, text, integer, timestamptz, integer, text, jsonb) from public, anon, authenticated, service_role;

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
            coalesce(p_details, '{}') || jsonb_build_object('odoo_outcome', p_outcome, 'odoo_unit_price', p_unit_price, 'odoo_po', p_po_name));
    return 'skipped_locked';
  end if;

  return app_private.apply_cost_result_core(
    p_run_id, p_sku, p_outcome, p_reason, p_unit_price, p_uom_name, p_po_name, p_po_id, p_po_line_id,
    p_buyer_name, p_buyer_odoo_id, p_order_date, p_odoo_product_id, p_odoo_product_ref, p_details);
end $$;

-- ---------- Grants ----------
revoke all on function public.apply_cost_result(bigint, text, public.match_status, text, numeric, text, text,
  integer, integer, text, integer, timestamptz, integer, text, jsonb) from public, anon, authenticated;
grant execute on function public.apply_cost_result(bigint, text, public.match_status, text, numeric, text, text,
  integer, integer, text, integer, timestamptz, integer, text, jsonb) to service_role;

revoke all on function public.update_product_details(text, text, text, text, text, text) from public, anon;
revoke all on function public.set_manual_cost(text, numeric, text) from public, anon;
revoke all on function public.unlock_manual_cost(text) from public, anon;
revoke all on function app_private.keep_manual_cost_status() from public, anon, authenticated;
grant execute on function public.update_product_details(text, text, text, text, text, text) to authenticated;
grant execute on function public.set_manual_cost(text, numeric, text) to authenticated;
grant execute on function public.unlock_manual_cost(text) to authenticated;
