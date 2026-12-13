-- =====================================================================
-- Noon Smart Cost Catalog — 0062: a discount follows the barcode (2026-12-13)
-- A discount set (or removed) on one product is applied to every other SKU with the same barcode: the same Odoo
-- item, so the same supplier discount.
--   · percent: the same percent
--   · fixed amount: the same amount per piece — scaled by each SKU's pieces (a 2-piece SKU gets twice a 1-piece one's)
--   · removed: removed from the others too
-- Not touched: SKUs whose cost is pinned by hand (cost_locked), and barcodes that aren't real barcodes
-- (empty, "#N/A", fewer than 6 digits). Each change is logged in the cost history like a hand change.
-- =====================================================================

create or replace function app_private.real_barcode(b text)
returns text language sql immutable as $$
  select case when btrim(coalesce(b, '')) ~ '^[0-9]{6,}$' then btrim(b) end
$$;

create or replace function app_private.discount_to_siblings(p_src public.products, p_uid uuid)
returns integer language plpgsql security definer set search_path = public, app_private as $$
declare s public.products; v_val numeric; v_n int := 0;
begin
  if app_private.real_barcode(p_src.barcode) is null then return 0; end if;
  for s in select * from public.products x
            where app_private.real_barcode(x.barcode) = app_private.real_barcode(p_src.barcode)
              and x.id <> p_src.id and not coalesce(x.cost_locked, false)
  loop
    v_val := case when p_src.discount_type is null then null
                  when p_src.discount_type = 'percent' then p_src.discount_value
                  else round(p_src.discount_value / greatest(p_src.quantity, 1) * s.quantity, 4) end;
    continue when v_val is not distinct from s.discount_value and p_src.discount_type is not distinct from s.discount_type;
    perform app_private.apply_manual_change(s, s.quantity, v_val, p_src.discount_type, 'manual_discount', p_uid);
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;
revoke all on function app_private.discount_to_siblings(public.products, uuid) from public, anon, authenticated;

create or replace function public.set_product_discount(p_sku text, p_discount_value numeric, p_discount_type public.discount_type)
returns public.products language plpgsql security definer set search_path = public, app_private as $$
declare p public.products;
begin
  perform app_private.require_permission('edit_quantity_discount');
  p := app_private.set_product_discount_core(p_sku, p_discount_value, p_discount_type);
  perform app_private.discount_to_siblings(p, auth.uid());
  return p;
end $$;

-- the other SKUs on the same barcode, for the product page
create or replace function public.product_barcode_siblings(p_sku text)
returns table (sku text, product_name text, quantity integer, discount_value numeric, discount_type public.discount_type, cost_locked boolean)
language plpgsql stable security definer set search_path = public, app_private as $$
declare p public.products;
begin
  if not app_private.is_active_member() then raise exception 'ليس لديك صلاحية لهذه العملية' using errcode = '42501'; end if;
  p := app_private.find_product(p_sku);
  return query
    select x.sku, x.product_name, x.quantity, x.discount_value, x.discount_type, coalesce(x.cost_locked, false)
      from public.products x
     where app_private.real_barcode(p.barcode) is not null
       and app_private.real_barcode(x.barcode) = app_private.real_barcode(p.barcode) and x.id <> p.id
     order by x.sku;
end $$;
revoke all on function public.product_barcode_siblings(text) from public, anon;
grant execute on function public.product_barcode_siblings(text) to authenticated;
