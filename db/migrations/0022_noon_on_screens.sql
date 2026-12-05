-- =====================================================================
-- Noon Smart Cost Catalog — 0022: Noon numbers on the screens (read only)
--
--   * v_noon_product_stats: per product — units / revenue / visitors in the last 30 days and the 30 before,
--     last day it sold, Buy Box (latest day in the last 7), FBN stock (latest stock day), offer on Noon.
--     "Last 30 days" counts back from the latest day Noon has given us (not from today), so a late report
--     doesn't make everything look unsold.
--   * search_products: + Noon columns, filters and sorts (all combinable with the existing ones).
--   * noon_product(sku): everything about one product on Noon for its page (history like "سجل المنتج",
--     the last 90 days day by day, orders and fees of the last 90 days).
--   * search_noon_changes: the Noon history of many products (reports / exports).
-- No stagnation / growth classes here: their rules are the owner's and are not set yet.
-- =====================================================================

create index if not exists noon_daily_sales_usku_idx on public.noon_daily_sales (upper(sku), day desc);
create index if not exists noon_daily_stock_usku_idx on public.noon_daily_stock (upper(sku), day desc);
create index if not exists noon_offers_usku_idx on public.noon_offers (upper(sku));
create index if not exists noon_item_fees_usku_date_idx on public.noon_item_fees (upper(sku), coalesce(transaction_date, order_date));

create view public.v_noon_product_stats with (security_invoker = true) as
with d as (select max(day) as last_day from public.noon_daily_sales),
sd as (select max(day) as stock_day from public.noon_daily_stock),
s as (
  select upper(x.sku) as k,
         sum(x.gross_units) filter (where x.day > d.last_day - 30) as units_30,
         sum(x.gross_units) filter (where x.day <= d.last_day - 30 and x.day > d.last_day - 60) as units_prev_30,
         sum(x.revenue_shipped) filter (where x.day > d.last_day - 30) as revenue_30,
         sum(x.your_visitors) filter (where x.day > d.last_day - 30) as visitors_30,
         max(x.day) filter (where x.gross_units > 0) as last_sale_day
    from public.noon_daily_sales x cross join d
   group by 1
),
bb as (
  select distinct on (upper(x.sku)) upper(x.sku) as k, x.buy_box_pct, x.day
    from public.noon_daily_sales x cross join d
   where x.day > d.last_day - 7 and x.buy_box_pct is not null
   order by upper(x.sku), x.day desc
),
st as (
  select upper(x.sku) as k, sum(x.qty)::int as qty
    from public.noon_daily_stock x cross join sd
   where x.day = sd.stock_day
   group by 1
),
keys as (
  select upper(sku) as k from public.noon_offers
  union select k from s
  union select k from st
)
select keys.k,
       o.sku as noon_sku, o.listed, o.is_active, o.noon_status, o.price, o.sale_price, o.sale_start, o.sale_end,
       o.active_price, o.first_seen_at,
       coalesce(s.units_30, 0)::int as units_30, coalesce(s.units_prev_30, 0)::int as units_prev_30,
       coalesce(s.revenue_30, 0) as revenue_30, coalesce(s.visitors_30, 0)::int as visitors_30, s.last_sale_day,
       bb.buy_box_pct, bb.day as buy_box_day,
       case when bb.buy_box_pct is null then 'none' when bb.buy_box_pct >= 100 then 'winning' else 'partial' end as buy_box_state,
       case when sd.stock_day is null then null else coalesce(st.qty, 0) end as stock_qty, sd.stock_day,
       (select last_day from d) as sales_last_day
  from keys
  cross join sd
  left join public.noon_offers o on upper(o.sku) = keys.k
  left join s on s.k = keys.k
  left join bb on bb.k = keys.k
  left join st on st.k = keys.k;

revoke all on public.v_noon_product_stats from anon;
grant select on public.v_noon_product_stats to authenticated;

-- ---------------------------------------------------------------------------- catalog search + Noon
drop function if exists public.search_products(jsonb, integer, integer, text);

-- p_filters keys (all optional, combinable):
--   q, categories[], statuses[], problems[] (any of them), has_problem (bool), cost ('with'|'without'),
--   cost_source ('team'|'outside'|'manual'|'none'), added_from, added_to, cost_updated_from, cost_updated_to,
--   noon_listing ('listed'|'unlisted'|'not_on_noon'), noon_sales ('none'|'selling'|'up'|'down'),
--   buy_box ('winning'|'partial'|'none'|'not_winning' = partial or none), fbn_stock ('out'|'in')
-- p_sort: sku | cost_updated | added | final_cost | units_30 | units_change | buy_box | stock
create function public.search_products(p_filters jsonb default '{}', p_limit integer default 50,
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
  total_count bigint)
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
    select b.*, n.noon_sku, n.listed as n_listed, n.active_price as n_active_price, n.sale_price as n_sale_price,
           n.noon_status as n_status, n.units_30 as n_units_30, n.units_prev_30 as n_units_prev_30,
           n.revenue_30 as n_revenue_30, n.visitors_30 as n_visitors_30, n.last_sale_day as n_last_sale_day,
           n.buy_box_pct as n_bb_pct, n.buy_box_state as n_bb_state, n.stock_qty as n_stock
      from base b
      cross join f
      left join public.v_noon_product_stats n on n.k = upper(b.sku)
     where (coalesce((f.j->>'has_problem')::boolean, false) = false or cardinality(b.probs) > 0)
       and (jsonb_array_length(coalesce(f.j->'problems', '[]')) = 0
            or b.probs && array(select jsonb_array_elements_text(f.j->'problems')))
       and (f.j->>'noon_listing' is null
            or (f.j->>'noon_listing' = 'listed' and n.listed)
            or (f.j->>'noon_listing' = 'unlisted' and n.listed = false)
            or (f.j->>'noon_listing' = 'not_on_noon' and n.noon_sku is null))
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
  )
  select x.id, x.sku, x.partner_sku, x.product_name, x.barcode, x.category, x.noon_url, x.noon_price, x.noon_price_source, x.quantity,
         x.discount_value, x.discount_type, x.unit_price, x.uom_name, x.gross_cost, x.final_cost, x.match_status,
         x.review_reason, x.cost_locked, x.cost_source_po, x.cost_vendor_name, x.cost_buyer_name, x.cost_po_qty,
         x.cost_order_date, x.odoo_product_ref, x.cost_updated_at, x.created_at, x.probs,
         x.n_listed, x.n_active_price, x.n_sale_price, x.n_status, x.n_units_30, x.n_units_prev_30, x.n_revenue_30,
         x.n_visitors_30, x.n_last_sale_day, x.n_bb_pct, x.n_bb_state, x.n_stock,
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
     x.sku
   limit greatest(coalesce(p_limit, 50), 1) offset greatest(coalesce(p_offset, 0), 0)
$$;
revoke all on function public.search_products(jsonb, integer, integer, text) from public, anon;
grant execute on function public.search_products(jsonb, integer, integer, text) to authenticated;

-- ---------------------------------------------------------------------------- one product on Noon
create function public.noon_product(p_sku text)
returns jsonb language sql stable security invoker set search_path = public as $$
  with last as (select max(day) as d from public.noon_daily_sales),
  days as (select g::date as day from last, generate_series(last.d - 89, last.d, interval '1 day') g),
  stock_days as (select distinct day from public.noon_daily_stock where day >= (select d - 89 from last))
  select jsonb_build_object(
    'offer', (select to_jsonb(o) from public.noon_offers o where upper(o.sku) = upper(p_sku)),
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
$$;
revoke all on function public.noon_product(text) from public, anon;
grant execute on function public.noon_product(text) to authenticated;

-- ---------------------------------------------------------------------------- Noon history of many products
-- p_filters: q (SKU / name), fields[], day_from, day_to
create function public.search_noon_changes(p_filters jsonb default '{}', p_limit integer default 1000, p_offset integer default 0)
returns table (id bigint, sku text, product_name text, day date, field text, old_value text, new_value text, total_count bigint)
language sql stable security invoker set search_path = public as $$
  with f as (select coalesce(p_filters, '{}'::jsonb) as j)
  select c.id, c.sku, p.product_name, c.day, c.field, c.old_value, c.new_value, count(*) over () as total_count
    from public.noon_product_changes c
    cross join f
    left join public.products p on p.id = c.product_id
   where (f.j->>'q' is null or f.j->>'q' = '' or c.sku ilike '%' || (f.j->>'q') || '%'
          or p.product_name ilike '%' || (f.j->>'q') || '%')
     and (jsonb_array_length(coalesce(f.j->'fields', '[]')) = 0
          or c.field in (select jsonb_array_elements_text(f.j->'fields')))
     and (f.j->>'day_from' is null or c.day >= (f.j->>'day_from')::date)
     and (f.j->>'day_to' is null or c.day <= (f.j->>'day_to')::date)
   order by c.day desc, c.id desc
   limit greatest(coalesce(p_limit, 1000), 1) offset greatest(coalesce(p_offset, 0), 0)
$$;
revoke all on function public.search_noon_changes(jsonb, integer, integer) from public, anon;
grant execute on function public.search_noon_changes(jsonb, integer, integer) to authenticated;
