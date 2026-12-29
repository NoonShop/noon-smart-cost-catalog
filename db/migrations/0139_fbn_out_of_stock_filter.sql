-- Noon Smart Cost Catalog — 0139: «مخزون FBN خلص» (catalog filter, report, quick view) found nothing: it asked
-- for products in Noon's live catalog report with no stock — but Noon takes an offer out of that report once its
-- stock is gone (on 2026-12-29: 802 products at 0, none of them «listed»). Now: on Noon, 0 left, and listed or
-- sold in the last 90 days (an offer gone for months isn't a restock).

CREATE OR REPLACE FUNCTION public.search_products(p_filters jsonb DEFAULT '{}'::jsonb, p_limit integer DEFAULT 50, p_offset integer DEFAULT 0, p_sort text DEFAULT 'sku'::text)
 RETURNS TABLE(id bigint, sku text, partner_sku text, product_name text, barcode text, category text, noon_url text, noon_price numeric, noon_price_source price_source, quantity integer, quantity_source text, quantity_note text, discount_value numeric, discount_type discount_type, unit_price numeric, uom_name text, gross_cost numeric, final_cost numeric, match_status match_status, review_reason text, cost_locked boolean, cost_source_po text, cost_vendor_name text, cost_buyer_name text, cost_po_qty numeric, cost_order_date timestamp with time zone, odoo_product_ref text, cost_updated_at timestamp with time zone, created_at timestamp with time zone, problems text[], noon_listed boolean, noon_active_price numeric, noon_sale_price numeric, noon_status text, units_30 integer, units_prev_30 integer, revenue_30 numeric, visitors_30 integer, last_sale_day date, buy_box_pct numeric, buy_box_state text, stock_qty integer, noon_live boolean, noon_issues text, noon_checked_at timestamp with time zone, price_category text, price_base numeric, price_display numeric, price_current numeric, price_margin_now numeric, price_profit_now numeric, growth_status text, growth_pct numeric, below_usual boolean, stag_status text, cover_days numeric, days_since_in integer, last_in_day date, movement_action text, total_count bigint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'app_private'
AS $function$
  with f as (select coalesce(p_filters, '{}'::jsonb) as j),
  base as (
    select p.*, public.product_problems(p) as probs
      from public.products p
      cross join f
     where (select app_private.is_active_member())   -- members only (the function reads past row security)
       and (f.j->>'q' is null or f.j->>'q' = '' or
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
       and (f.j->>'qty_source' is null or p.quantity_source = f.j->>'qty_source')
       and (f.j->>'added_from' is null or p.created_at >= (f.j->>'added_from')::date)
       and (f.j->>'added_to' is null or p.created_at < (f.j->>'added_to')::date + 1)
       and (f.j->>'cost_updated_from' is null or p.cost_updated_at >= (f.j->>'cost_updated_from')::date)
       and (f.j->>'cost_updated_to' is null or p.cost_updated_at < (f.j->>'cost_updated_to')::date + 1)
  ),
  filtered as (
    select b.*, n.noon_sku, n.listed as n_listed, n.active_price as n_active_price, n.sale_price as n_sale_price,
           n.noon_status as n_status, n.units_30 as n_units_30, n.units_prev_30 as n_units_prev_30,
           n.revenue_30 as n_revenue_30, n.visitors_30 as n_visitors_30, n.last_sale_day as n_last_sale_day,
           n.buy_box_pct as n_bb_pct, n.buy_box_state as n_bb_state, n.stock_qty as n_stock,
           case when l.error is not null then false else l.live end as l_live,
           coalesce(l.error, app_private.noon_issue_text(l.issues, l.content)) as l_issues, l.checked_at as l_checked,
           pp.category_code as pp_cat, pp.base_price as pp_base, pp.display_price as pp_disp,
           pp.current_price as pp_now, pp.margin_now as pp_margin, pp.profit_now as pp_profit,
           mv.growth_status as mv_growth, mv.growth_pct as mv_pct, mv.below_usual as mv_below, mv.stag_status as mv_stag,
           mv.cover_days as mv_cover, mv.days_since_in as mv_days_in, mv.last_in_day as mv_last_in, mv.action as mv_action,
           case mv.stag_status when 'high' then 1 when 'medium' then 2 when 'mild' then 3 when 'resumed' then 4
                               when 'recent' then 5 when 'good' then 6 else 7 end as mv_stag_rank
      from base b
      cross join f
      cross join (select target_pct / 100 as t from public.pricing_settings where id = 1) st
      left join public.product_prices pp on pp.product_id = b.id
      left join public.product_movement mv on mv.product_id = b.id
      left join public.v_noon_product_stats n on n.k = upper(b.sku)
      left join lateral (select * from public.noon_listing_status s
                          where upper(s.sku) = upper(b.sku) order by s.checked_at desc nulls last limit 1) l on true
     where (coalesce((f.j->>'has_problem')::boolean, false) = false or cardinality(b.probs) > 0)
       and (jsonb_array_length(coalesce(f.j->'problems', '[]')) = 0
            or b.probs && array(select jsonb_array_elements_text(f.j->'problems')))
       and (f.j->>'noon_listing' is null
            or (f.j->>'noon_listing' = 'listed' and n.listed)
            or (f.j->>'noon_listing' = 'not_live' and (l.live = false or l.error is not null))
            or (f.j->>'noon_listing' = 'not_checked' and l.checked_at is null)
            or (f.j->>'noon_listing' = 'unlisted' and n.listed = false)
            or (f.j->>'noon_listing' = 'not_on_noon' and n.noon_sku is null and coalesce(l.live, false) = false))
       and (f.j->>'noon_sales' is null
            or (f.j->>'noon_sales' = 'none' and n.listed and coalesce(n.units_30, 0) = 0)
            or (f.j->>'noon_sales' = 'selling' and n.units_30 > 0)
            or (f.j->>'noon_sales' = 'up' and n.units_30 > n.units_prev_30)
            or (f.j->>'noon_sales' = 'down' and n.units_30 < n.units_prev_30))
       and (f.j->>'buy_box' is null
            or (f.j->>'buy_box' = 'none' and n.listed and n.buy_box_state = 'none')
            or (f.j->>'buy_box' = 'not_winning' and n.listed and n.buy_box_state <> 'winning')
            or (f.j->>'buy_box' in ('winning', 'partial') and n.buy_box_state = f.j->>'buy_box'))
       and (f.j->>'fbn_stock' is null
            -- out of FBN stock: on Noon, nothing left, and still selling or listed lately. Noon drops an offer
            -- from its live catalog report once its stock is gone, so «listed» alone never matched (0139)
            or (f.j->>'fbn_stock' = 'out' and n.noon_sku is not null and coalesce(n.stock_qty, 0) = 0
                and (n.listed or n.last_sale_day >= current_date - 90))
            or (f.j->>'fbn_stock' = 'in' and n.stock_qty > 0))
       and (f.j->>'pricing' is null
            or (f.j->>'pricing' = 'below_target' and pp.margin_now >= app_private.loss_margin() and pp.margin_now < st.t - 0.00005)
            or (f.j->>'pricing' = 'loss' and pp.margin_now < app_private.loss_margin())
            or (f.j->>'pricing' = 'at_target' and pp.margin_now >= st.t - 0.00005)
            or (f.j->>'pricing' = 'no_price' and (pp.base_price is null or pp.current_price is null)))
       -- movement (0028): one status, or a group: growing / declining / stagnant / judged
       and (f.j->>'growth' is null or mv.growth_status = f.j->>'growth'
            or (f.j->>'growth' = 'growing' and mv.growth_status in ('strong_growth', 'growth'))
            or (f.j->>'growth' = 'declining' and mv.growth_status in ('decline', 'strong_decline', 'stopped')))
       and (f.j->>'stagnation' is null or mv.stag_status = f.j->>'stagnation'
            or (f.j->>'stagnation' = 'stagnant' and mv.stag_status in ('mild', 'medium', 'high'))
            or (f.j->>'stagnation' = 'not_assessable' and mv.stag_status in ('no_transfer', 'no_barcode')))
       and (coalesce((f.j->>'below_usual')::boolean, false) = false or mv.below_usual)
  )
  select x.id, x.sku, x.partner_sku, x.product_name, x.barcode, x.category, x.noon_url, x.noon_price, x.noon_price_source, x.quantity, x.quantity_source, x.quantity_note,
         x.discount_value, x.discount_type, x.unit_price, x.uom_name, x.gross_cost, x.final_cost, x.match_status,
         x.review_reason, x.cost_locked, x.cost_source_po, x.cost_vendor_name, x.cost_buyer_name, x.cost_po_qty,
         x.cost_order_date, x.odoo_product_ref, x.cost_updated_at, x.created_at, x.probs,
         x.n_listed, x.n_active_price, x.n_sale_price, x.n_status, x.n_units_30, x.n_units_prev_30, x.n_revenue_30,
         x.n_visitors_30, x.n_last_sale_day, x.n_bb_pct, x.n_bb_state, x.n_stock,
         x.l_live, x.l_issues, x.l_checked,
         x.pp_cat, x.pp_base, x.pp_disp, x.pp_now, x.pp_margin, x.pp_profit,
         x.mv_growth, x.mv_pct, x.mv_below, x.mv_stag, x.mv_cover, x.mv_days_in, x.mv_last_in, x.mv_action,
         count(*) over () as total_count
    from filtered x
   order by
     -- a column header clicked in the catalog: '<column>:asc' / '<column>:desc' (empty values always last)
     case when split_part(p_sort, ':', 2) = 'asc' then (case split_part(p_sort, ':', 1)
          when 'unit_price' then x.unit_price when 'quantity' then x.quantity::numeric when 'discount' then x.discount_value
          when 'final_cost' then x.final_cost when 'noon_price' then coalesce(x.pp_now, x.noon_price) when 'price_base' then x.pp_base
          when 'profit' then x.pp_margin when 'units_30' then x.n_units_30::numeric when 'buy_box' then x.n_bb_pct
          when 'stock' then x.n_stock::numeric when 'growth' then x.mv_pct
          when 'stagnation' then (8 - x.mv_stag_rank)::numeric * 100000 + least(coalesce(x.mv_cover, 0), 99999)
          when 'cost_updated' then extract(epoch from x.cost_updated_at)::numeric
          when 'added' then extract(epoch from x.created_at)::numeric end) end asc nulls last,
     case when split_part(p_sort, ':', 2) = 'desc' then (case split_part(p_sort, ':', 1)
          when 'unit_price' then x.unit_price when 'quantity' then x.quantity::numeric when 'discount' then x.discount_value
          when 'final_cost' then x.final_cost when 'noon_price' then coalesce(x.pp_now, x.noon_price) when 'price_base' then x.pp_base
          when 'profit' then x.pp_margin when 'units_30' then x.n_units_30::numeric when 'buy_box' then x.n_bb_pct
          when 'stock' then x.n_stock::numeric when 'growth' then x.mv_pct
          when 'stagnation' then (8 - x.mv_stag_rank)::numeric * 100000 + least(coalesce(x.mv_cover, 0), 99999)
          when 'cost_updated' then extract(epoch from x.cost_updated_at)::numeric
          when 'added' then extract(epoch from x.created_at)::numeric end) end desc nulls last,
     case when split_part(p_sort, ':', 2) = 'asc' then (case split_part(p_sort, ':', 1)
          when 'sku' then x.sku when 'name' then x.product_name when 'status' then x.match_status::text
          when 'barcode' then x.barcode when 'discount_type' then x.discount_type::text when 'category' then x.category end) end asc nulls last,
     case when split_part(p_sort, ':', 2) = 'desc' then (case split_part(p_sort, ':', 1)
          when 'sku' then x.sku when 'name' then x.product_name when 'status' then x.match_status::text
          when 'barcode' then x.barcode when 'discount_type' then x.discount_type::text when 'category' then x.category end) end desc nulls last,
     case when p_sort = 'cost_updated' then x.cost_updated_at end desc nulls last,
     case when p_sort = 'added' then x.created_at end desc,
     case when p_sort = 'final_cost' then x.final_cost end desc nulls last,
     case when p_sort = 'units_30' then x.n_units_30 end desc nulls last,
     case when p_sort = 'units_change' then x.n_units_30 - x.n_units_prev_30 end desc nulls last,
     case when p_sort = 'buy_box' then x.n_bb_pct end asc nulls first,
     case when p_sort = 'stock' then x.n_stock end asc nulls last,
     case when p_sort = 'margin' then x.pp_margin end asc nulls last,
     case when p_sort = 'growth' then x.mv_pct end desc nulls last,
     case when p_sort = 'decline' then x.mv_pct end asc nulls last,
     case when p_sort = 'stagnation' then x.mv_stag_rank end asc,
     case when p_sort = 'stagnation' then x.mv_cover end desc nulls first,
     x.sku
   limit greatest(coalesce(p_limit, 50), 1) offset greatest(coalesce(p_offset, 0), 0)
$function$;

select app_private.accounts_sync();
