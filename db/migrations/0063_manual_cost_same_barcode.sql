-- =====================================================================
-- Noon Smart Cost Catalog — 0063: a pinned cost follows the barcode too, and today's discounts are made to agree
-- (2026-12-13)
--   · set_manual_cost (pin a unit cost): the same unit cost is pinned on every other SKU with the same real barcode
--     (each SKU's own pieces and discount still apply on top). unlock_manual_cost: released on them too.
--     A sibling that can't take it (its fixed discount would be bigger than the cost) is skipped, not the whole save.
--   · discounts (0062) now also reach siblings whose cost is pinned: the pin is the unit cost, the discount still
--     applies on top — and with pins following the barcode, skipping them would skip whole groups.
--   · once: the 6 barcodes whose SKUs disagreed on the discount (one had it, another not) get the discount of the
--     SKU that has it — only where the SKUs that have one agree (per piece for fixed amounts).
-- =====================================================================

create or replace function app_private.discount_to_siblings(p_src public.products, p_uid uuid)
returns integer language plpgsql security definer set search_path = public, app_private as $$
declare s public.products; v_val numeric; v_n int := 0;
begin
  if app_private.real_barcode(p_src.barcode) is null then return 0; end if;
  for s in select * from public.products x
            where app_private.real_barcode(x.barcode) = app_private.real_barcode(p_src.barcode) and x.id <> p_src.id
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

create or replace function public.set_manual_cost(p_sku text, p_unit_price numeric, p_note text default null)
returns public.products language plpgsql security definer set search_path = public, app_private as $$
declare p public.products; s record;
begin
  perform app_private.require_permission('manual_cost');
  p := app_private.set_manual_cost_core(p_sku, p_unit_price, p_note);
  if app_private.real_barcode(p.barcode) is not null then
    for s in select x.sku from public.products x
              where app_private.real_barcode(x.barcode) = app_private.real_barcode(p.barcode) and x.id <> p.id
                and not (x.cost_locked and x.unit_price is not distinct from p.unit_price)
    loop
      begin
        perform app_private.set_manual_cost_core(s.sku, p.unit_price,
          coalesce(nullif(btrim(coalesce(p_note, '')), '') || ' — ', '') || 'نفس الباركود زي ' || p.sku);
      exception when sqlstate '22023' then null;   -- e.g. its fixed discount is bigger than the cost: leave it
      end;
    end loop;
  end if;
  return p;
end $$;

create or replace function public.unlock_manual_cost(p_sku text)
returns public.products language plpgsql security definer set search_path = public, app_private as $$
declare p public.products; s record;
begin
  perform app_private.require_permission('manual_cost');
  p := app_private.unlock_manual_cost_core(p_sku);
  if app_private.real_barcode(p.barcode) is not null then
    for s in select x.sku from public.products x
              where app_private.real_barcode(x.barcode) = app_private.real_barcode(p.barcode) and x.id <> p.id and x.cost_locked
    loop
      perform app_private.unlock_manual_cost_core(s.sku);
    end loop;
  end if;
  return p;
end $$;

-- once: make today's disagreeing discounts agree
do $$
declare g record; src public.products;
begin
  for g in
    with m as (
      select app_private.real_barcode(barcode) b, id, discount_type,
             case when discount_type = 'fixed' then round(discount_value / greatest(quantity, 1), 4) else discount_value end per_piece
        from public.products where app_private.real_barcode(barcode) is not null)
    select b, min(id) filter (where discount_type is not null) src_id
      from m group by b
     having count(*) > 1 and count(*) filter (where discount_type is not null) between 1 and count(*) - 1
        and count(distinct (discount_type::text, per_piece)) filter (where discount_type is not null) = 1
  loop
    select * into src from public.products where id = g.src_id;
    perform app_private.discount_to_siblings(src, null);
  end loop;
end $$;
