-- =====================================================================
-- Noon Smart Cost Catalog — 0072: «العروض» — every product selling under its own price on Noon (2026-12-14)
--
-- For each product the site compares:
--   · its own price on Noon  = the catalog report's price (what the store set, before any sale or campaign);
--   · its final price         = «السعر النهائي» read from Noon every sync (0070) — what the customer pays now.
-- Status:
--   running  — the final price is under the own price: a sale the store set (its sale price and dates match),
--              or a campaign / Noon discount (no sale price behind it);
--   ended    — the report still shows a discount but the final price is back at the own price (the report lags);
--   upcoming — a sale price whose start date is still ahead.
-- With each: the discount %, the profit and margin at the final price (the pricing card's numbers), the target
-- price, the pieces sold in the last 7 days against the 7 before, Noon stock and whether it is live.
-- Open to every active member (the same numbers the catalog shows).
-- =====================================================================

create or replace function public.running_offers()
returns table (
  sku text, product_name text, category text, status text, kind text,
  own_price numeric, final_price numeric, discount_pct numeric, report_price numeric,
  sale_price numeric, sale_start date, sale_end date,
  profit numeric, margin numeric, target_price numeric, cost numeric,
  units_7 integer, units_prev_7 integer, live boolean, noon_stock integer, checked_at timestamptz
)
language sql stable security definer set search_path = public, app_private as $$
  with today as (select (now() at time zone 'Asia/Riyadh')::date as d),
  base as (
    select p.id, p.sku, p.product_name, p.category, p.final_cost,
           o.price as own, o.active_price, o.sale_price, o.sale_start, o.sale_end,
           case when p.noon_price_basis = 'live' and p.noon_price_checked_at > now() - interval '36 hours'
                then p.noon_price end as final,
           p.noon_price_checked_at
      from public.products p
      join public.noon_offers o on upper(o.sku) = upper(p.sku)
     where (select app_private.is_active_member()) and o.price > 0
  ),
  st as (
    select b.*,
           case when b.final is not null and b.final < b.own - 0.01 then 'running'
                when b.final is not null and b.active_price < b.own - 0.01 then 'ended'
                when b.sale_price is not null and b.sale_start > (select d from today) then 'upcoming' end as status
      from base b
  ),
  s as (
    select upper(d.sku) k,
           sum(d.shipped_units) filter (where d.day > (select d from today) - 7)::int as u7,
           sum(d.shipped_units) filter (where d.day <= (select d from today) - 7)::int as up7
      from public.noon_daily_sales d
     where d.day > (select d from today) - 14 and upper(d.sku) in (select upper(sku) from st where status is not null)
     group by 1
  )
  select st.sku, st.product_name, st.category, st.status,
         case when st.status = 'upcoming' then 'sale'
              when st.status = 'ended' then case when st.sale_price is not null and abs(st.sale_price - st.active_price) < 0.02 then 'sale' else 'campaign' end
              when st.sale_price is not null and abs(st.sale_price - st.final) < 0.02
                   and coalesce(st.sale_end, (select d from today)) >= (select d from today) then 'sale'
              else 'campaign' end,
         st.own, st.final,
         case when st.status = 'running' then round(100 * (1 - st.final / st.own), 1)
              when st.status = 'ended' then round(100 * (1 - st.active_price / st.own), 1)
              when st.status = 'upcoming' then round(100 * (1 - st.sale_price / st.own), 1) end,
         st.active_price, st.sale_price, st.sale_start, st.sale_end,
         round(pp.profit_now, 2), round(pp.margin_now * 100, 1), pp.base_price, st.final_cost,
         coalesce(s.u7, 0), coalesce(s.up7, 0), ls.live, ls.net_stock, st.noon_price_checked_at
    from st
    left join s on s.k = upper(st.sku)
    left join public.product_prices pp on pp.product_id = st.id
    left join lateral (select l.live, l.net_stock from public.noon_listing_status l where upper(l.sku) = upper(st.sku)
                        order by l.checked_at desc nulls last limit 1) ls on true
   where st.status is not null
   order by case st.status when 'running' then 0 when 'ended' then 1 else 2 end, pp.margin_now nulls first
$$;
revoke all on function public.running_offers() from public, anon;
grant execute on function public.running_offers() to authenticated;
