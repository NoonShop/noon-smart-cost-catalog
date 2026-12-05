-- =====================================================================
-- Noon Smart Cost Catalog — 0024: is each product live on Noon, and if not, why (read only)
--
-- Owner request (2026-11-30): every product, not only the live ones; the site must say which products have a
-- problem on Noon and why — stock, brand, content … exactly as Noon explains it. The daily sync now asks Noon
-- for every product of the site (by Partner SKU):
--   * Offer API (GET /offer/v1/product/{partner_sku}): live or not in Saudi + Noon's reasons
--     (offer_issues: reason / subreason / description), active flag, net stock, price;
--   * Content API (POST /content/v1/product/content/get), only for products that are not live: QC status and
--     rejection reasons, missing / invalid attributes, content errors (e.g. INVALID_BRAND), image issues.
-- Noon's texts are stored as Noon wrote them. Changes (live ↔ not live, the reasons) go into the product history.
-- =====================================================================

create table public.noon_listing_status (
  partner_sku  text primary key,
  sku          text,                     -- the site's SKU (products.sku) when the product is on the site
  noon_sku     text,                     -- "sku" in Noon's answer (the product's parent SKU on Noon)
  title        text,
  brand        text,
  live         boolean,                  -- Saudi offer live on noon.com
  is_active    boolean,
  net_stock    integer,
  price        numeric(14,2),
  issues       jsonb not null default '[]',   -- Noon's offer_issues for Saudi: [{reason, subreason, description}]
  content      jsonb,                    -- summary of the content check (only when not live)
  error        text,                     -- Noon's answer when it could not be read (e.g. not found on Noon)
  checked_at   timestamptz,
  last_run_id  bigint references public.noon_sync_runs (id)
);
create index noon_listing_status_usku_idx on public.noon_listing_status (upper(sku));
create index noon_listing_status_upsku_idx on public.noon_listing_status (upper(partner_sku));

alter table public.noon_listing_status enable row level security;
create policy members_read on public.noon_listing_status for select to authenticated using ((select app_private.is_active_member()));
revoke all on public.noon_listing_status from anon, authenticated;
grant select on public.noon_listing_status to authenticated;

-- Noon's reasons as one line of text (offer issues first, then content / QC / brand errors)
create or replace function app_private.noon_issue_text(p_issues jsonb, p_content jsonb)
returns text language sql immutable as $$
  select nullif(concat_ws(' | ',
    (select string_agg(concat_ws(' — ', nullif(i->>'reason', ''), nullif(i->>'subreason', '')), ' | ')
       from jsonb_array_elements(case when jsonb_typeof(p_issues) = 'array' then p_issues else '[]' end) i),
    (select string_agg(distinct e, ' | ')
       from jsonb_array_elements_text(case when jsonb_typeof(p_content->'problems') = 'array' then p_content->'problems' else '[]' end) e)
  ), '')
$$;

-- p_rows: [{partner_sku, sku, noon_sku, title, brand, live, is_active, net_stock, price, issues[], content{}, error}]
-- First time a product is checked: stored without history lines. Later: "live" and the reasons are logged when they change.
create or replace function public.apply_noon_listing(p_run bigint, p_day date, p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare r jsonb; o public.noon_listing_status; v_new int := 0; v_live int := 0; v_not int := 0; v_err int := 0;
        v_rows int := 0; v_key text; v_issues jsonb; v_old_txt text; v_new_txt text;
begin
  perform app_private.require_system();
  for r in select * from jsonb_array_elements(coalesce(p_rows, '[]')) loop
    continue when coalesce(btrim(r->>'partner_sku'), '') = '';
    v_rows := v_rows + 1;
    v_issues := case when jsonb_typeof(r->'issues') = 'array' then r->'issues' else '[]' end;
    select * into o from public.noon_listing_status where upper(partner_sku) = upper(btrim(r->>'partner_sku'));
    v_key := coalesce(nullif(btrim(r->>'sku'), ''), o.sku, btrim(r->>'partner_sku'));
    if nullif(r->>'error', '') is not null then
      v_err := v_err + 1;
    elsif noon_bool(r->'live') then
      v_live := v_live + 1;
    else
      v_not := v_not + 1;
    end if;
    if found and nullif(r->>'error', '') is null and o.error is null then
      perform log_noon_change(p_run, v_key, p_day, 'live', o.live::text, noon_bool(r->'live')::text);
      v_old_txt := noon_issue_text(o.issues, o.content);
      v_new_txt := noon_issue_text(v_issues, r->'content');
      perform log_noon_change(p_run, v_key, p_day, 'noon_issues', v_old_txt, v_new_txt);
    elsif not found then
      v_new := v_new + 1;
    end if;
    insert into public.noon_listing_status as s (partner_sku, sku, noon_sku, title, brand, live, is_active, net_stock, price,
                                                 issues, content, error, checked_at, last_run_id)
    values (btrim(r->>'partner_sku'), nullif(btrim(r->>'sku'), ''), nullif(r->>'noon_sku', ''), nullif(r->>'title', ''),
            nullif(r->>'brand', ''), noon_bool(r->'live'), noon_bool(r->'is_active'), noon_num(r->'net_stock')::int,
            noon_num(r->'price'), v_issues, case when jsonb_typeof(r->'content') = 'object' then r->'content' end,
            nullif(r->>'error', ''), now(), p_run)
    on conflict (partner_sku) do update
       set sku = coalesce(excluded.sku, s.sku), noon_sku = coalesce(excluded.noon_sku, s.noon_sku),
           title = coalesce(excluded.title, s.title), brand = coalesce(excluded.brand, s.brand),
           live = case when excluded.error is null then excluded.live else s.live end,
           is_active = case when excluded.error is null then excluded.is_active else s.is_active end,
           net_stock = case when excluded.error is null then excluded.net_stock else s.net_stock end,
           price = case when excluded.error is null then excluded.price else s.price end,
           issues = case when excluded.error is null then excluded.issues else s.issues end,
           content = case when excluded.error is null then excluded.content else s.content end,
           error = excluded.error, checked_at = now(), last_run_id = p_run;
  end loop;
  return jsonb_build_object('rows', v_rows, 'new', v_new, 'live', v_live, 'not_live', v_not, 'errors', v_err);
end $$;
revoke all on function public.apply_noon_listing(bigint, date, jsonb) from public, anon, authenticated;

-- ---------------------------------------------------------------------------- catalog search: + live on Noon and why
drop function if exists public.search_products(jsonb, integer, integer, text);

-- p_filters keys (all optional, combinable):
--   q, categories[], statuses[], problems[] (any of them), has_problem (bool), cost ('with'|'without'),
--   cost_source ('team'|'outside'|'manual'|'none'), added_from, added_to, cost_updated_from, cost_updated_to,
--   noon_listing ('listed'|'unlisted'|'not_on_noon'|'not_live' = not live on Noon or Noon can't find it (with the reason)|'not_checked'), noon_sales ('none'|'selling'|'up'|'down'),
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
  noon_live boolean, noon_issues text, noon_checked_at timestamptz,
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
           n.buy_box_pct as n_bb_pct, n.buy_box_state as n_bb_state, n.stock_qty as n_stock,
           case when l.error is not null then false else l.live end as l_live,
           coalesce(l.error, app_private.noon_issue_text(l.issues, l.content)) as l_issues, l.checked_at as l_checked
      from base b
      cross join f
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
  )
  select x.id, x.sku, x.partner_sku, x.product_name, x.barcode, x.category, x.noon_url, x.noon_price, x.noon_price_source, x.quantity,
         x.discount_value, x.discount_type, x.unit_price, x.uom_name, x.gross_cost, x.final_cost, x.match_status,
         x.review_reason, x.cost_locked, x.cost_source_po, x.cost_vendor_name, x.cost_buyer_name, x.cost_po_qty,
         x.cost_order_date, x.odoo_product_ref, x.cost_updated_at, x.created_at, x.probs,
         x.n_listed, x.n_active_price, x.n_sale_price, x.n_status, x.n_units_30, x.n_units_prev_30, x.n_revenue_30,
         x.n_visitors_30, x.n_last_sale_day, x.n_bb_pct, x.n_bb_state, x.n_stock,
         x.l_live, x.l_issues, x.l_checked,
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

-- ---------------------------------------------------------------------------- product page: + live on Noon and why
create or replace function public.noon_product(p_sku text)
returns jsonb language sql stable security invoker set search_path = public as $$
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
$$;
revoke all on function public.noon_product(text) from public, anon;
grant execute on function public.noon_product(text) to authenticated;
