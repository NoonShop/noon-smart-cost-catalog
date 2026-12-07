-- =====================================================================
-- Noon Smart Cost Catalog — 0033: small inventory adjustments are not a new arrival (decided 2026-12-07)
--
-- Stagnation measures how long goods sit unsold, so only a real arrival of goods resets it:
--   * a transfer showroom → Noon Shop Store always counts;
--   * an inventory adjustment into the Noon Shop Store counts from 3 units a day on that barcode
--     (opening stock, goods booked late); 1–2 units is a count correction and does not count.
-- The owner left this to us ("do what an e-commerce expert would"). Odoo data is unchanged; only the rule.
-- =====================================================================

create or replace function app_private.inbound_shares(p_bc text default null)
returns table (product_id bigint, day date, total_qty numeric, share_qty numeric, sold_90 integer)
language sql stable security definer set search_path = public, app_private as $$
  with t0 as (
    select btrim(barcode) as bc, (done_at at time zone 'Asia/Riyadh')::date as day, source, sum(qty) as qty
      from public.odoo_noon_transfers where direction = 'in' and nullif(btrim(barcode), '') is not null
       and (p_bc is null or btrim(barcode) = p_bc)
     group by 1, 2, 3
  ),
  t as (
    -- showroom transfers always count; an inventory adjustment counts only from 3 units a day on that barcode
    -- (1–2 units is a count correction, it does not make the stock "new")
    select bc, day, sum(qty) as qty from t0
     where source = 'showroom' or qty >= 3
     group by 1, 2
  ),
  g as (
    select t.bc, t.day, t.qty, p.id,
           coalesce((select sum(x.gross_units) from public.noon_daily_sales x
                      where upper(x.sku) = upper(p.sku) and x.day >= t.day - 90 and x.day < t.day), 0)::int as sold
      from t join public.products p on nullif(btrim(p.barcode), '') = t.bc
  ),
  w as (
    select g.*, sum(g.sold) over (partition by g.bc, g.day) as group_sold, count(*) over (partition by g.bc, g.day) as n
      from g
  )
  select id, day, qty,
         case when n = 1 then qty
              when group_sold > 0 then case when sold > 0 then greatest(round(qty * sold / group_sold), 1) else 0 end
              else round(qty / n, 1) end,
         sold
    from w
$$;
revoke all on function app_private.inbound_shares(text) from public, anon, authenticated;

-- recompute now with the new rule
select app_private.refresh_movement();
