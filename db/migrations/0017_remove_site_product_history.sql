-- =====================================================================
-- Noon Smart Cost Catalog — 0017: no product history recorded by the site
--
-- Owner decision (2026-11-30): a product's history will come from Noon once the Noon link is built.
-- The history the site recorded itself (0016) is not wanted:
--   * the trigger that wrote public.product_events is removed (nothing is recorded any more);
--   * the table and what it already holds stay as they are (no data is deleted), unused;
--   * the catalog search no longer filters or sorts by that history. "Recently changed cost" uses the
--     product's own cost_updated_at, as before 0016.
-- Kept from 0016: combined filters, problem flags, Excel/CSV exports, barcode not taken from Noon.
-- =====================================================================

drop trigger if exists products_history on public.products;

-- the result columns change (no last-change columns) → drop and create again
drop function if exists public.search_products(jsonb, integer, integer, text);

-- p_filters keys (all optional, combinable):
--   q, categories[], statuses[], problems[] (any of them), has_problem (bool), cost ('with'|'without'),
--   cost_source ('team'|'outside'|'manual'|'none'), added_from, added_to, cost_updated_from, cost_updated_to
-- p_sort: sku | cost_updated | added | final_cost
create function public.search_products(p_filters jsonb default '{}', p_limit integer default 50,
                                       p_offset integer default 0, p_sort text default 'sku')
returns table (
  id bigint, sku text, partner_sku text, product_name text, barcode text, category text, noon_url text,
  noon_price numeric, noon_price_source public.price_source, quantity integer, discount_value numeric, discount_type public.discount_type,
  unit_price numeric, uom_name text, gross_cost numeric, final_cost numeric,
  match_status public.match_status, review_reason text, cost_locked boolean,
  cost_source_po text, cost_vendor_name text, cost_buyer_name text, cost_po_qty numeric, cost_order_date timestamptz,
  odoo_product_ref text, cost_updated_at timestamptz, created_at timestamptz, problems text[], total_count bigint)
language sql stable security invoker set search_path = public, app_private as $$
  with f as (select coalesce(p_filters, '{}'::jsonb) as j),
  base as (
    select p.*, public.product_problems(p) as probs
      from public.products p
      cross join f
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
       and (f.j->>'cost_updated_from' is null or p.cost_updated_at >= (f.j->>'cost_updated_from')::date)
       and (f.j->>'cost_updated_to' is null or p.cost_updated_at < (f.j->>'cost_updated_to')::date + 1)
  ),
  filtered as (
    select b.* from base b cross join f
     where (coalesce((f.j->>'has_problem')::boolean, false) = false or cardinality(b.probs) > 0)
       and (jsonb_array_length(coalesce(f.j->'problems', '[]')) = 0
            or b.probs && array(select jsonb_array_elements_text(f.j->'problems')))
  )
  select x.id, x.sku, x.partner_sku, x.product_name, x.barcode, x.category, x.noon_url, x.noon_price, x.noon_price_source, x.quantity,
         x.discount_value, x.discount_type, x.unit_price, x.uom_name, x.gross_cost, x.final_cost, x.match_status,
         x.review_reason, x.cost_locked, x.cost_source_po, x.cost_vendor_name, x.cost_buyer_name, x.cost_po_qty,
         x.cost_order_date, x.odoo_product_ref, x.cost_updated_at, x.created_at, x.probs,
         count(*) over () as total_count
    from filtered x
   order by
     case when p_sort = 'cost_updated' then x.cost_updated_at end desc nulls last,
     case when p_sort = 'added' then x.created_at end desc,
     case when p_sort = 'final_cost' then x.final_cost end desc nulls last,
     x.sku
   limit greatest(coalesce(p_limit, 50), 1) offset greatest(coalesce(p_offset, 0), 0)
$$;
revoke all on function public.search_products(jsonb, integer, integer, text) from public, anon;
grant execute on function public.search_products(jsonb, integer, integer, text) to authenticated;
