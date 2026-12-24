-- Noon Smart Cost Catalog — 0123: the money and the returns for the period picked on the product page (2026-12-24)
--
-- The period box on a product's Noon tab showed only what Noon's daily sales report gives (units ordered,
-- revenue). This adds, for the SAME period, what «صافي الربح» counts for that product, read the same way so the
-- two pages agree:
--   * Noon's fee report, by order day: the pieces Noon settled, the sales, Noon's commission + FBN fees, refunds
--     and other adjustments; for the days the fee report hasn't reached yet, the shipped sales from the daily
--     report with the contract's flat rate (marked as an estimate) — exactly app_private.net_profit_rows;
--   * the cost (final cost × settled pieces), the ads share (pricing_settings.ads_pct) and the net;
--   * the orders placed in the period: how many, cancelled, returned (Noon's order list).
-- The net, the cost and the ads are for the managers who see «صافي الربح»; everyone else gets the rest.

create or replace function public.noon_product_money(p_sku text, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare
  v_k text := upper(btrim(p_sku));
  v_cut date; v_rate numeric; v_ads numeric; v_cost numeric; v_mgr boolean;
  v_keys text[];
  f record; e record; o record;
  v_units int; v_sales numeric; v_fees numeric; v_cost_total numeric; v_ads_total numeric;
begin
  if not app_private.is_active_member() then raise exception 'ليس لديك صلاحية لهذه العملية' using errcode = '42501'; end if;
  if p_from is null or p_to is null or p_to < p_from then raise exception 'الفترة غلط' using errcode = '22023'; end if;
  if p_to - p_from > 730 then raise exception 'أقصى فترة سنتين' using errcode = '22023'; end if;
  v_mgr := app_private.has_role(array['admin']::public.app_role[]) or app_private.team_can(auth.uid(), 'team_manage');
  v_cut := app_private.net_profit_cutoff();
  select health_rate / 100, ads_pct / 100 into v_rate, v_ads from public.pricing_settings where id = 1;
  select final_cost into v_cost from public.products where upper(sku) = v_k limit 1;
  -- Noon's keys that belong to this product (the order/fee reports may carry a "-N" ending or another SKU form)
  v_keys := array(select v_k union select m.noon_k from app_private.order_sku_map m where m.site_k = v_k);

  -- 1. the fee report, up to the last day it covers
  select coalesce(count(*) filter (where x.transaction_type = 'order'), 0)::int as units,
         coalesce(sum(x.net_proceeds) filter (where x.transaction_type = 'order'), 0) as sales,
         coalesce(sum(x.total - x.net_proceeds) filter (where x.transaction_type = 'order'), 0) as fees,
         coalesce(sum(x.referral_fee) filter (where x.transaction_type = 'order'), 0) as referral,
         coalesce(sum(x.fulfillment_fee) filter (where x.transaction_type = 'order'), 0) as fbn,
         coalesce(sum(x.total) filter (where x.transaction_type <> 'order'), 0) as adj
    into f
    from public.noon_item_fees x
   where x.order_date between p_from and least(p_to, coalesce(v_cut, p_from - 1))
     and x.sku is not null and x.sku <> ''
     and (upper(x.sku) = any(v_keys) or regexp_replace(upper(x.sku), '-[0-9]+$', '') = any(v_keys))
     and app_private.order_site_key(upper(x.sku)) = v_k;

  -- 2. the days after it: shipped sales from the daily report, Noon's take at the contract's rate (an estimate)
  select coalesce(sum(s.shipped_units), 0)::int as units, coalesce(sum(s.revenue_shipped), 0) as sales,
         min(s.day) as first_day
    into e
    from public.noon_daily_sales s
   where upper(s.sku) = v_k
     and s.day between greatest(p_from, coalesce(v_cut, p_from - 1) + 1) and p_to
     and (coalesce(s.shipped_units, 0) > 0 or coalesce(s.revenue_shipped, 0) <> 0);

  -- 3. the orders placed in the period
  select count(*)::int as items,
         count(*) filter (where x.item_status ilike '%cancel%')::int as cancelled,
         count(*) filter (where x.item_status ilike '%return%')::int as returned
    into o
    from public.noon_orders x
   where x.order_placed_at >= p_from::timestamptz and x.order_placed_at < (p_to + 1)::timestamptz
     and (upper(x.sku) = any(v_keys) or regexp_replace(upper(x.sku), '-[0-9]+$', '') = any(v_keys))
     and app_private.order_site_key(upper(x.sku)) = v_k;

  v_units := f.units + e.units;
  v_sales := f.sales + e.sales;
  v_fees := f.fees - round(e.sales * coalesce(v_rate, 0), 2);
  v_cost_total := case when v_cost is not null then round(v_cost * v_units, 2) end;
  v_ads_total := round(v_sales * coalesce(v_ads, 0), 2);

  return jsonb_build_object(
    'from', p_from, 'to', p_to, 'fees_until', v_cut,
    'estimated_from', case when e.units > 0 or e.sales <> 0 then e.first_day end,
    'settled_units', v_units,
    'sales', round(v_sales, 2),
    'fees', round(v_fees, 2),                         -- commission + FBN + Noon's other order fees (negative)
    'referral_fee', round(f.referral, 2), 'fulfillment_fee', round(f.fbn, 2),
    'adjustments', round(f.adj, 2),                   -- refunds, return fees, other settlements (usually negative)
    'fee_pct', case when v_sales > 0 then round(-100 * (v_fees + f.adj) / v_sales, 1) end,
    'manager', v_mgr,
    'cost', case when v_mgr then v_cost_total end,
    'ads', case when v_mgr then v_ads_total end,
    'net', case when v_mgr and v_cost_total is not null then round(v_sales + v_fees + f.adj - v_cost_total - v_ads_total, 2) end,
    'no_cost', v_cost is null,
    'orders', jsonb_build_object('items', o.items, 'cancelled', o.cancelled, 'returned', o.returned));
end $$;
revoke all on function public.noon_product_money(text, date, date) from public, anon;
grant execute on function public.noon_product_money(text, date, date) to authenticated;
