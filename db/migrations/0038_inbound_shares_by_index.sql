-- =====================================================================
-- Noon Smart Cost Catalog — 0038: a product's movement page faster (barcode split looked up by index)
--
-- inbound_shares() (0031/0033) was "security definer", so PostgreSQL could not fold the one barcode asked for
-- into the query and read all transfers. It is only called by functions that already run as the owner, so it
-- does not need it. Products are matched on btrim(barcode) so the 0037 index is used. Same results.
-- =====================================================================

create or replace function app_private.inbound_shares(p_bc text default null)
returns table (product_id bigint, day date, total_qty numeric, share_qty numeric, sold_90 integer)
language sql stable as $$   -- no SET clause: lets PostgreSQL inline it for one barcode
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
      from t join public.products p on btrim(p.barcode) = t.bc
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
