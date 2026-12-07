-- =====================================================================
-- Noon Smart Cost Catalog — 0036: the catalog and a product's Noon page read with their indexes (fix timeouts)
--
-- Timed on the live database 2026-12-07 as a signed-in member: the product's Noon page took 8.1 s and the
-- catalog's first page 6.2 s (Supabase stops a member's query at 8 s). The plans showed full scans of the daily
-- sales, stock, orders (≈694k rows) and fees (≈714k rows): with row-level security on, PostgreSQL may not use
-- an index on upper(sku) before the row check, because upper() is not "leakproof".
-- Fix: both functions check membership themselves and run as the owner (security definer), so the per-product
-- lookups use their indexes. Same results, same rule (active members only; anon has no access).
-- =====================================================================

create or replace function public.search_products(p_filters jsonb default '{}', p_limit integer default 50,
                                       p_offset integer default 0, p_sort text default 'sku')
returns table (
  id bigint, sku text, partner_sku text, product_name text, barcode text, category text, noon_url text,
  noon_price numeric, noon_price_source public.price_source, quantity integer, discount_value numeric, discount_type public.discount_type,
  unit_price numeric, uom_name text, gross_cost numeric, final_cost numeric,
  match_status public.match_status, review_reason text, cost_locked boolean,
  cost_source_po text, cost_vendor_name text, cost_buyer_name text, cost_po_qty numeric, cost_order_date timestamptz,
  odoo_product_ref text, cost_updated_at timestamptz, created_at timestamptz, problems text[],
  noon_listed boolean, noon_active_price numeric, noon_sale_price numeric, noon_status text,
  units_30 integer, units_prev_30 integer, revenue_30 numeric, visitors_30 integer, last_sale_day date,
  buy_box_pct numeric, buy_box_state text, stock_qty integer,
  noon_live boolean, noon_issues text, noon_checked_at timestamptz,
  price_category text, price_base numeric, price_display numeric, price_current numeric,
  price_margin_now numeric, price_profit_now numeric,
  growth_status text, growth_pct numeric, below_usual boolean, stag_status text, cover_days numeric,
  days_since_in integer, last_in_day date, movement_action text,
  total_count bigint)
language sql stable security definer set search_path = public, app_private as $$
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
            or (f.j->>'fbn_stock' = 'out' and n.listed and coalesce(n.stock_qty, 0) = 0)
            or (f.j->>'fbn_stock' = 'in' and n.stock_qty > 0))
       and (f.j->>'pricing' is null
            or (f.j->>'pricing' = 'below_target' and pp.margin_now < st.t - 0.00005)
            or (f.j->>'pricing' = 'loss' and pp.profit_now < 0)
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
  select x.id, x.sku, x.partner_sku, x.product_name, x.barcode, x.category, x.noon_url, x.noon_price, x.noon_price_source, x.quantity,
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
$$;
revoke all on function public.search_products(jsonb, integer, integer, text) from public, anon;
grant execute on function public.search_products(jsonb, integer, integer, text) to authenticated;

create or replace function public.noon_product(p_sku text)
returns jsonb language sql stable security definer set search_path = public, app_private as $$
  with last as (select max(day) as d from public.noon_daily_sales),
  days as (select g::date as day from last, generate_series(last.d - 89, last.d, interval '1 day') g),
  stock_days as (select distinct day from public.noon_daily_stock where day >= (select d - 89 from last))
  select jsonb_build_object(
    'offer', (select to_jsonb(o) from public.noon_offers o where upper(o.sku) = upper(p_sku)),
    'listing', (select to_jsonb(s) from public.noon_listing_status s
                 where upper(s.sku) = upper(p_sku) order by s.checked_at desc nulls last limit 1),
    'stats', (select to_jsonb(s) from public.v_noon_product_stats s where s.k = upper(p_sku)),
    'daily', coalesce((
      select jsonb_agg(jsonb_build_object(
               'day', days.day, 'units', s.gross_units, 'revenue', s.revenue_shipped, 'visitors', s.your_visitors,
               'total_visitors', s.total_visitors, 'buy_box_pct', s.buy_box_pct,
               'stock', case when sd.day is not null then coalesce(st.qty, 0) end) order by days.day)
        from days
        left join public.noon_daily_sales s on upper(s.sku) = upper(p_sku) and s.day = days.day
        left join stock_days sd on sd.day = days.day
        left join public.noon_daily_stock st on upper(st.sku) = upper(p_sku) and st.day = days.day), '[]'),
    'changes', coalesce((
      select jsonb_agg(to_jsonb(c) order by c.day desc, c.id desc)
        from (select id, day, field, old_value, new_value from public.noon_product_changes
               where upper(sku) = upper(p_sku) order by day desc, id desc limit 2000) c), '[]'),
    'orders_90', (
      select jsonb_build_object('items', count(*),
                                'cancelled', count(*) filter (where item_status ilike '%cancel%'),
                                'returned', count(*) filter (where item_status ilike '%return%'),
                                'last_order_at', max(order_placed_at))
        from public.noon_orders where upper(sku) = upper(p_sku) and order_placed_at > now() - interval '90 days'),
    'fees_90', (
      select jsonb_build_object('items', count(distinct item_nr), 'net_proceeds', sum(net_proceeds),
                                'referral_fee', sum(referral_fee), 'fulfillment_fee', sum(fulfillment_fee),
                                'total', sum(total))
        from public.noon_item_fees
       where upper(sku) = upper(p_sku) and coalesce(transaction_date, order_date) > current_date - 90)
  )
  where (select app_private.is_active_member())   -- members only (the function reads past row security)
$$;
revoke all on function public.noon_product(text) from public, anon;
grant execute on function public.noon_product(text) to authenticated;
