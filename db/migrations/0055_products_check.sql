-- =====================================================================
-- Noon Smart Cost Catalog — 0055: «فحص المنتجات» (2026-12-09)
--
-- Paste codes or upload a sheet → for every product: what's wrong with it, in plain words, from what the site
-- already knows (Noon listing, prices and costs, sales and movement, Buy Box, Noon stock, expiry, open team work).
-- A code may be the Noon SKU, the partner SKU or a barcode (a shared barcode brings every product carrying it).
-- Read-only; every member can use it. Each problem carries the work section it belongs to, so the page can
-- send the products to the team.
-- =====================================================================

create or replace function public.products_check(p_codes text[])
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare
  v_codes text[];
  v_target numeric;
  v_day date;
  j jsonb;
begin
  if not app_private.is_active_member() then raise exception 'ليس لديك صلاحية لهذه العملية' using errcode = '42501'; end if;
  select array_agg(distinct c) into v_codes
    from (select upper(btrim(x)) c from unnest(coalesce(p_codes, '{}')) x) s where c <> '';
  if coalesce(array_length(v_codes, 1), 0) = 0 then raise exception 'ابعت كود منتج واحد على الأقل' using errcode = '22023'; end if;
  if array_length(v_codes, 1) > 3000 then raise exception 'أقصى عدد 3000 كود في المرة' using errcode = '22023'; end if;
  select target_pct into v_target from public.pricing_settings where id = 1;
  select max(day) into v_day from public.noon_daily_sales;

  with codes as (select unnest(v_codes) code),
  hit as (   -- every product a code points at, and how it matched
    select distinct on (c.code, p.id) c.code, p.id,
           case when upper(p.sku) = c.code then 'sku' when upper(p.partner_sku) = c.code then 'partner_sku' else 'barcode' end as matched_by
      from codes c
      join public.products p on upper(p.sku) = c.code or upper(p.partner_sku) = c.code or upper(btrim(p.barcode)) = c.code
     order by c.code, p.id
  ),
  ids as (select distinct id from hit),
  sold90 as (
    select upper(s.sku) k, sum(s.shipped_units) units, sum(s.revenue_shipped) revenue
      from public.noon_daily_sales s where s.day > v_day - 90 group by 1
  ),
  rs as (select r.product_id, r.status, r.cover_days, r.daily_rate from public.restock_list(true) r where r.product_id in (select id from ids)),
  ca as (select a.product_id, a.increase_pct, a.price_changed_after from public.cost_alerts(90) a where a.product_id in (select id from ids)),
  ex as (select e.product_id, min(e.expiry_date) d from public.product_expiry e where e.product_id in (select id from ids) group by 1),
  wk as (select w.product_id, string_agg(distinct t.name, '، ') sections, count(*) n
           from public.team_work_items w join public.team_sections t on t.id = w.section_id
          where w.product_id in (select id from ids) and w.status not in ('confirmed', 'closed') group by 1),
  base as (
    select p.id, p.sku, p.partner_sku, p.product_name, p.barcode, p.final_cost,
           pp.current_price, pp.display_price, pp.margin_now, pp.profit_now,
           ls.live, ls.error as listing_error,
           coalesce(ls.issues->0->>'description', ls.issues->0->>'reason') as listing_issue,
           m.units_30, m.units_prev_30, m.growth_pct, m.growth_status, m.stag_status, m.days_no_sale, m.usual_monthly,
           coalesce(m.stock_qty, sc.stock_qty) as stock, sc.buy_box_pct,
           s9.units as units_90, case when s9.units > 0 then round(s9.revenue / s9.units, 2) end as avg_price_90,
           rs.status as restock, rs.cover_days, ca.increase_pct as cost_up_pct, coalesce(ca.price_changed_after, true) as cost_up_handled,
           ex.d as expiry, wk.sections as open_sections, coalesce(wk.n, 0) as open_work
      from ids
      join public.products p on p.id = ids.id
      left join public.product_prices pp on pp.product_id = p.id
      left join public.noon_listing_status ls on upper(ls.sku) = upper(p.sku)
      left join public.product_movement m on m.product_id = p.id
      left join public.noon_product_stats_cache sc on sc.k = upper(p.sku)
      left join sold90 s9 on s9.k = upper(p.sku)
      left join rs on rs.product_id = p.id
      left join ca on ca.product_id = p.id
      left join ex on ex.product_id = p.id
      left join wk on wk.product_id = p.id
  ),
  checked as (
    select b.*, array_remove(array[
      -- listing
      case when b.listing_error is not null then jsonb_build_object('k', 'not_on_noon', 'level', 'bad', 'section', 'rejection',
        'text', 'مش لاقيينه على نون: ' || left(b.listing_error, 120)) end,
      case when b.listing_error is null and b.live is false then jsonb_build_object('k', 'not_live', 'level', 'bad', 'section', 'rejection',
        'text', 'مش Live على نون' || coalesce(': ' || left(b.listing_issue, 140), '')
                || case when coalesce(b.stock, 0) > 0 then ' (وعليه ' || b.stock || ' قطعة مخزون)' else '' end) end,
      -- price and cost
      case when b.final_cost is null then jsonb_build_object('k', 'no_cost', 'level', 'warn', 'section', 'price',
        'text', 'من غير تكلفة، فمش عارفين بيكسب ولا بيخسر') end,
      case when b.margin_now < 0 then jsonb_build_object('k', 'losing', 'level', 'bad', 'section', 'price',
        'text', 'بيخسر ' || to_char(abs(b.profit_now), 'FM999990.00') || ' ر.س في كل قطعة بسعر ' || to_char(b.current_price, 'FM999990.00')
                || coalesce('، أقل سعر مناسب ' || to_char(b.display_price, 'FM999990.00'), '')) end,
      case when b.margin_now >= 0 and v_target is not null and b.margin_now * 100 < v_target then jsonb_build_object('k', 'below_target', 'level', 'warn', 'section', 'price',
        'text', 'هامشه ' || round(b.margin_now * 100) || '% وتحت المطلوب ' || round(v_target) || '%'
                || coalesce('، السعر المناسب ' || to_char(b.display_price, 'FM999990.00'), '')) end,
      case when b.current_price is not null and b.avg_price_90 is not null and b.units_90 >= 3 and b.current_price >= b.avg_price_90 * 1.10
        then jsonb_build_object('k', 'price_above_usual', 'level', 'warn', 'section', 'price',
        'text', 'سعره دلوقتي ' || to_char(b.current_price, 'FM999990.00') || ' أعلى من متوسط ما اتباع بيه آخر 90 يوم ('
                || to_char(b.avg_price_90, 'FM999990.00') || ')') end,
      case when b.current_price is not null and b.display_price > 0 and b.current_price >= b.display_price * 1.25
             and v_target is not null and b.margin_now * 100 >= v_target + 10
             and (coalesce(b.units_30, 0) = 0 or b.growth_status in ('decline', 'strong_decline', 'stopped')
                  or b.stag_status in ('high', 'medium') or b.buy_box_pct < 100)
        then jsonb_build_object('k', 'price_high', 'level', 'warn', 'section', 'price',
        'text', 'سعره عالي ومبيعاته ضعيفة: هامشه ' || round(b.margin_now * 100) || '%، وممكن ينزل لحد '
                || to_char(b.display_price, 'FM999990.00') || ' ويفضل محقق المطلوب') end,
      case when b.cost_up_pct is not null and not b.cost_up_handled then jsonb_build_object('k', 'cost_up', 'level', 'warn', 'section', 'price',
        'text', 'التكلفة زادت ' || round(b.cost_up_pct) || '% والسعر ماتغيرش') end,
      -- Buy Box
      case when b.buy_box_pct is not null and b.buy_box_pct < 100 then jsonb_build_object('k', 'buy_box',
        'level', case when b.buy_box_pct < 50 then 'bad' else 'warn' end, 'section', 'buybox',
        'text', 'ماسكين الـ Buy Box ' || round(b.buy_box_pct) || '% بس من الزوار') end,
      -- sales and movement
      case when b.growth_status = 'stopped' then jsonb_build_object('k', 'stopped', 'level', 'bad', 'section', 'ads',
        'text', 'وقف بيع' || coalesce(': آخر بيع من ' || b.days_no_sale || ' يوم', '') || ' (كان بيبيع ' || coalesce(b.units_prev_30, 0) || ' الشهر اللي قبله)') end,
      case when coalesce(b.growth_status, '') <> 'stopped' and coalesce(b.units_30, 0) = 0 and coalesce(b.units_prev_30, 0) = 0 and coalesce(b.stock, 0) > 0
        then jsonb_build_object('k', 'no_sales', 'level', 'bad', 'section', 'ads',
        'text', 'مابيبيعش خالص من شهرين وعليه ' || b.stock || ' قطعة') end,
      case when b.growth_status in ('decline', 'strong_decline') then jsonb_build_object('k', 'decline',
        'level', case when b.growth_status = 'strong_decline' then 'bad' else 'warn' end, 'section', 'ads',
        'text', 'مبيعاته نزلت ' || abs(round(b.growth_pct)) || '%: باع ' || b.units_30 || ' بدل ' || b.units_prev_30 || ' الشهر اللي قبله') end,
      case when b.stag_status in ('high', 'medium') and coalesce(b.stock, 0) > 0 then jsonb_build_object('k', 'stagnant',
        'level', case when b.stag_status = 'high' then 'bad' else 'warn' end, 'section', 'liquidation',
        'text', case when b.stag_status = 'high' then 'راكد' else 'ركود متوسط' end || ': ' || b.stock || ' قطعة في نون'
                || coalesce('، ومابعش من ' || b.days_no_sale || ' يوم', '')) end,
      -- stock
      case when b.restock = 'out' then jsonb_build_object('k', 'out_of_stock', 'level', 'bad', 'section', 'restock',
        'text', 'خلص من مخزون نون وهو بيبيع') end,
      case when b.restock = 'soon' then jsonb_build_object('k', 'stock_low', 'level', 'warn', 'section', 'restock',
        'text', 'المخزون هيخلص' || coalesce(' خلال ' || round(b.cover_days) || ' يوم', ' قريب') || '، محتاج توريد') end,
      -- expiry
      case when b.expiry < current_date then jsonb_build_object('k', 'expired', 'level', 'bad', 'section', 'liquidation',
        'text', 'فيه صلاحية خلصت ' || to_char(b.expiry, 'YYYY-MM-DD')) end,
      case when b.expiry >= current_date and b.expiry <= current_date + 60 then jsonb_build_object('k', 'expiring', 'level', 'warn', 'section', 'liquidation',
        'text', 'صلاحية بتخلص ' || to_char(b.expiry, 'YYYY-MM-DD') || ' (بعد ' || (b.expiry - current_date) || ' يوم)') end,
      -- already with the team
      case when b.open_work > 0 then jsonb_build_object('k', 'with_team', 'level', 'info', 'section', null,
        'text', 'عليه شغل مفتوح مع الفريق في: ' || b.open_sections) end
    ]::jsonb[], null) as checks
      from base b
  )
  select jsonb_build_object(
    'target_pct', v_target,
    'sales_day', v_day,
    'items', coalesce((select jsonb_agg(x order by x->>'rank', x->>'code', x->>'sku') from (
      select jsonb_build_object(
               'code', h.code, 'matched_by', h.matched_by, 'product_id', c.id, 'sku', c.sku, 'partner_sku', c.partner_sku,
               'name', c.product_name, 'barcode', c.barcode,
               'price', c.current_price, 'cost', c.final_cost, 'margin', round(c.margin_now * 100, 1), 'profit', round(c.profit_now, 2),
               'display_price', c.display_price, 'avg_price_90', c.avg_price_90,
               'units_30', c.units_30, 'units_prev_30', c.units_prev_30, 'stock', c.stock, 'buy_box_pct', c.buy_box_pct,
               'live', c.live, 'cover_days', c.cover_days,
               'level', lv.level,
               'rank', case lv.level when 'bad' then '1' when 'warn' then '2' else '3' end,
               'checks', case when lv.level = 'ok' then to_jsonb(c.checks) || jsonb_build_array(jsonb_build_object('k', 'ok', 'level', 'ok', 'section', null,
                           'text', 'تمام: ' || case when coalesce(c.units_30, 0) > 0 then 'باع ' || c.units_30 || ' في آخر 30 يوم' else 'مفيش مشكلة واضحة' end
                                   || coalesce('، والهامش ' || round(c.margin_now * 100) || '%', '')))
                         else to_jsonb(c.checks) end) x
        from hit h
        join checked c on c.id = h.id
        cross join lateral (select case when exists (select 1 from unnest(c.checks) q where q->>'level' = 'bad') then 'bad'
                                        when exists (select 1 from unnest(c.checks) q where q->>'level' = 'warn') then 'warn'
                                        else 'ok' end as level) lv
    ) s), '[]'::jsonb),
    'not_found', coalesce((select jsonb_agg(c.code order by c.code) from codes c where not exists (select 1 from hit h where h.code = c.code)), '[]'::jsonb)
  ) into j;
  return j;
end $$;
revoke all on function public.products_check(text[]) from public, anon;
grant execute on function public.products_check(text[]) to authenticated;
