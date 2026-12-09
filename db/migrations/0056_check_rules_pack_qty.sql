-- =====================================================================
-- Noon Smart Cost Catalog — 0056: smarter «فحص المنتجات», pieces from the product name, sales for any period (2026-12-09)
--
-- 1) «فحص المنتجات» judges sales against stock, the way the manager does:
--      · speed = units sold on the days the product HAD stock on Noon ÷ those days (days at zero don't count against it)
--      · current stock ÷ speed = days of cover → ≤ 30 good, ≤ 60 slow, more very slow, nothing sold = not selling
--      · stock that arrived less than 14 days ago isn't judged on cover: "just arrived" (< 7 days), "good start"
--        (sold since it arrived), or an early warning (7+ days and nothing sold since); last-30-days sales shown beside
--      · sales before the last arrival vs after it: "was selling, stopped since the stock came back"
--      · the likely reason (not live / Buy Box / few visitors / seen but not bought / price went up) and the action:
--        a new price at a lower margin (a quarter off when slow, half when very slow, never under 10 %) only when the
--        reason is the price; otherwise the fix for that reason
--    All numbers live in app_settings 'check_rules' (Settings → التسعير), editable by admins.
-- 2) Pieces per SKU from the name: numbers in Noon's name that are NOT in Odoo's name are packs on top of what Odoo
--    sells ("50 pcs, pack of 6" with Odoo "كمامة 50 قطعة" → 6). Clear cases are applied, unclear ones wait in
--    «مراجعة التكلفة → عدد القطع». A quantity set by hand is pinned (quantity_source 'manual'): nothing automatic
--    changes it until it is released. The catalog filters and marks pinned / from-the-name quantities.
-- 3) products_sales_range(skus, from, to): units and revenue for any period, for the sales columns' period picker.
-- =====================================================================

-- ---------------------------------------------------------------------------- 1. rules settings
create or replace function app_private.check_rules()
returns jsonb language sql stable security definer set search_path = public, app_private as $$
  select jsonb_build_object('good_days', 30, 'slow_days', 60, 'new_days', 14, 'early_days', 7,
                            'min_margin', 10, 'cut_slow', 25, 'cut_very_slow', 50)
         || coalesce((select value from public.app_settings where key = 'check_rules'), '{}'::jsonb)
$$;

create or replace function public.check_rules()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
begin
  if not app_private.is_active_member() then raise exception 'ليس لديك صلاحية لهذه العملية' using errcode = '42501'; end if;
  return app_private.check_rules();
end $$;

create or replace function public.check_rules_save(p_values jsonb)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare v jsonb := app_private.check_rules(); k text; n numeric;
begin
  if not app_private.has_role(array['admin']::public.app_role[]) then
    raise exception 'المدير بس اللي يقدر يغير القواعد' using errcode = '42501';
  end if;
  for k in select jsonb_object_keys(coalesce(p_values, '{}')) loop
    continue when not v ? k;
    n := (p_values->>k)::numeric;
    if n is null or n < 0 or n > 365 then raise exception 'رقم غير صالح: %', k using errcode = '22023'; end if;
    v := v || jsonb_build_object(k, n);
  end loop;
  if (v->>'good_days')::numeric >= (v->>'slow_days')::numeric then raise exception 'حد «كويس» لازم يكون أقل من حد «بطيء»' using errcode = '22023'; end if;
  if (v->>'early_days')::numeric > (v->>'new_days')::numeric then raise exception 'التنبيه البدري لازم يكون جوه فترة المخزون الجديد' using errcode = '22023'; end if;
  if (v->>'min_margin')::numeric > 60 or (v->>'cut_slow')::numeric > 90 or (v->>'cut_very_slow')::numeric > 90 then
    raise exception 'نسبة غير صالحة' using errcode = '22023';
  end if;
  insert into public.app_settings (key, value, updated_by) values ('check_rules', v, auth.uid())
  on conflict (key) do update set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
  return v;
end $$;

-- the customer price at a given margin (the pricing settings, this product's fees), ending in .45 / .95
create or replace function app_private.price_at_margin(p_product_id bigint, p_margin_pct numeric)
returns numeric language plpgsql stable security definer set search_path = public, app_private as $$
declare j jsonb; p app_private.price_params;
begin
  j := app_private.product_pricing_inputs(p_product_id);
  if j is null or j->>'cost' is null then return null; end if;
  p := app_private.price_params_of(j, p_margin_pct::float8);
  return app_private.price_display(app_private.price_solve(p), p)::numeric;
end $$;

-- ---------------------------------------------------------------------------- 1b. the check itself
drop function if exists public.products_check(text[]);
create or replace function public.products_check(p_codes text[])
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare
  v_codes text[];
  v_target numeric;
  v_day date;
  r jsonb := app_private.check_rules();
  j jsonb;
begin
  if not app_private.is_active_member() then raise exception 'ليس لديك صلاحية لهذه العملية' using errcode = '42501'; end if;
  select array_agg(distinct c) into v_codes
    from (select upper(btrim(x)) c from unnest(coalesce(p_codes, '{}')) x) s where c <> '';
  if coalesce(array_length(v_codes, 1), 0) = 0 then raise exception 'ابعت كود منتج واحد على الأقل' using errcode = '22023'; end if;
  if array_length(v_codes, 1) > 3000 then raise exception 'أقصى عدد 3000 كود في المرة' using errcode = '22023'; end if;
  select target_pct into v_target from public.pricing_settings where id = 1;
  select max(day) into v_day from public.noon_daily_sales;
  v_day := coalesce(v_day, current_date - 1);

  with codes as (select unnest(v_codes) code),
  hit as (
    select distinct on (c.code, p.id) c.code, p.id,
           case when upper(p.sku) = c.code then 'sku' when upper(p.partner_sku) = c.code then 'partner_sku' else 'barcode' end as matched_by
      from codes c
      join public.products p on upper(p.sku) = c.code or upper(p.partner_sku) = c.code or upper(btrim(p.barcode)) = c.code
     order by c.code, p.id
  ),
  ids as (select distinct h.id, upper(p.sku) k from hit h join public.products p on p.id = h.id),
  snap as (select distinct s.day from public.noon_daily_stock s where s.day > v_day - 90 and s.day <= v_day),
  grid as (   -- one row per product per day for 90 days: units sold, visitors, and the Noon stock that day
    select i.id, d.day,
           coalesce(x.gross_units, 0) units, coalesce(x.your_visitors, 0) visitors, x.buy_box_pct bb,
           case when sn.day is not null then coalesce(st.qty, 0) end as qty_raw
      from ids i
      cross join generate_series(v_day - 89, v_day, interval '1 day') g(dd)
      cross join lateral (select g.dd::date as day) d
      left join public.noon_daily_sales x on upper(x.sku) = i.k and x.day = d.day
      left join snap sn on sn.day = d.day
      left join public.noon_daily_stock st on upper(st.sku) = i.k and st.day = d.day
  ),
  filled as (   -- days without a stock snapshot take the last known stock
    select g.*, max(g.qty_raw) over (partition by g.id, g.grp) as qty
      from (select g0.*, count(g0.qty_raw) over (partition by g0.id order by g0.day) grp from grid g0) g
  ),
  mv as (
    select m.product_id id, m.last_in_day, m.stock_qty, m.not_live_days, m.units_30, m.units_prev_30
      from public.product_movement m where m.product_id in (select id from ids)
  ),
  agg as (
    select f.id,
           sum(f.units) filter (where f.day > v_day - 30) u30,
           count(*) filter (where f.day > v_day - 30 and coalesce(f.qty, 0) > 0) in30,
           count(*) filter (where f.day > v_day - 30 and f.qty is not null) known30,
           sum(f.units) filter (where f.day > v_day - 30 and coalesce(f.qty, 0) > 0) u30_in,
           sum(f.units) filter (where f.day <= v_day - 30 and f.day > v_day - 60) up30,
           sum(f.visitors) filter (where f.day > v_day - 30) vis30,
           sum(f.visitors) filter (where f.day <= v_day - 30 and f.day > v_day - 60) visp30,
           avg(f.bb) filter (where f.day > v_day - 30 and f.visitors > 0) bb30,
           sum(f.units) filter (where f.day >= mv.last_in_day) u_since,
           count(*) filter (where f.day >= mv.last_in_day and coalesce(f.qty, 0) > 0) in_since,
           sum(f.units) filter (where f.day < mv.last_in_day and f.day >= mv.last_in_day - 30) u_before,
           count(*) filter (where f.day < mv.last_in_day and f.day >= mv.last_in_day - 30 and coalesce(f.qty, 0) > 0) in_before,
           min(f.day) filter (where f.qty is not null) first_known
      from filled f left join mv on mv.id = f.id
     group by f.id
  ),
  sold90 as (
    select i.id, sum(s.gross_units) units, sum(s.revenue_shipped) revenue, sum(s.shipped_units) shipped
      from ids i join public.noon_daily_sales s on upper(s.sku) = i.k and s.day > v_day - 90 group by i.id
  ),
  rs as (select x.product_id, x.status, x.cover_days from public.restock_list(true) x where x.product_id in (select id from ids)),
  ca as (select a.product_id, a.increase_pct, a.price_changed_after from public.cost_alerts(90) a where a.product_id in (select id from ids)),
  ex as (select e.product_id, min(e.expiry_date) d from public.product_expiry e where e.product_id in (select id from ids) group by 1),
  wk as (select w.product_id, string_agg(distinct t.name, '، ') sections, count(*) n
           from public.team_work_items w join public.team_sections t on t.id = w.section_id
          where w.product_id in (select id from ids) and w.status not in ('confirmed', 'closed') group by 1),
  base as (
    select p.id, p.sku, p.partner_sku, p.product_name, p.barcode, p.final_cost, p.quantity, p.quantity_source,
           pp.current_price, pp.display_price, pp.margin_now, pp.profit_now,
           ls.live, ls.error as listing_error,
           coalesce(ls.issues->0->>'description', ls.issues->0->>'reason') as listing_issue,
           coalesce(m.stock_qty, sc.stock_qty, 0) as stock, sc.buy_box_pct, m.not_live_days,
           coalesce(a.u30, 0) u30, coalesce(a.up30, 0) up30, a.in30, a.known30, coalesce(a.u30_in, 0) u30_in,
           coalesce(a.vis30, 0) vis30, coalesce(a.visp30, 0) visp30, a.bb30, a.first_known,
           m.last_in_day, case when m.last_in_day is not null then greatest(0, v_day - m.last_in_day) end as days_in,
           coalesce(a.u_since, 0) u_since, a.in_since, coalesce(a.u_before, 0) u_before, a.in_before,
           case when s9.shipped > 0 then round(s9.revenue / s9.shipped, 2) end as avg_price_90, coalesce(s9.units, 0) units_90,
           rs.status as restock, rs.cover_days as restock_cover, ca.increase_pct as cost_up_pct, coalesce(ca.price_changed_after, true) as cost_up_handled,
           ex.d as expiry, wk.sections as open_sections, coalesce(wk.n, 0) as open_work
      from ids
      join public.products p on p.id = ids.id
      left join public.product_prices pp on pp.product_id = p.id
      left join public.noon_listing_status ls on upper(ls.sku) = upper(p.sku)
      left join public.product_movement m on m.product_id = p.id
      left join public.noon_product_stats_cache sc on sc.k = upper(p.sku)
      left join agg a on a.id = p.id
      left join sold90 s9 on s9.id = p.id
      left join rs on rs.product_id = p.id
      left join ca on ca.product_id = p.id
      left join ex on ex.product_id = p.id
      left join wk on wk.product_id = p.id
  ),
  speed as (   -- the sales judgement
    select b.*,
           -- speed per day on the days with stock (sales on a zero-stock day still count: it sold out that day)
           case when coalesce(b.in30, 0) > 0 then b.u30::numeric / b.in30
                when b.u30 > 0 then b.u30::numeric / 30 end as rate,
           (b.days_in is not null and b.days_in < (r->>'new_days')::int) as is_new,
           case when b.in_since > 0 then b.u_since::numeric / b.in_since end as rate_after,
           case when b.in_before > 0 then b.u_before::numeric / b.in_before end as rate_before
      from base b
  ),
  judged as (
    select s.*,
           case when s.rate > 0 then round(s.stock / s.rate) end as cover,
           case
             when s.is_new and s.days_in < (r->>'early_days')::int then 'new_wait'
             when s.is_new and s.u_since > 0 then 'new_good'
             when s.is_new then 'new_no_sale'
             when s.stock <= 2 then 'little'
             when coalesce(s.rate, 0) = 0 then 'no_sales'
             when s.stock / s.rate <= (r->>'good_days')::numeric then 'good'
             when s.stock / s.rate <= (r->>'slow_days')::numeric then 'slow'
             else 'very_slow'
           end as verdict,
           (not s.is_new and s.days_in >= (r->>'early_days')::int and s.last_in_day > v_day - 60
            and coalesce(s.rate_before, 0) > 0 and coalesce(s.rate_after, 0) <= s.rate_before * 0.5) as dropped
      from speed s
  ),
  why as (   -- the likely reason, in order; 'price' means a lower price is the fix
    select jj.*,
           case
             when jj.verdict not in ('slow', 'very_slow', 'no_sales', 'new_no_sale') and not jj.dropped then null
             when jj.listing_error is not null or jj.live is false then 'listing'
             when coalesce(jj.not_live_days, 0) >= 5 then 'was_down'
             when jj.bb30 is not null and jj.bb30 < 50 then 'buy_box'
             when jj.vis30 < 20 or (jj.visp30 >= 30 and jj.vis30 < jj.visp30 * 0.6) then 'visitors'
             else 'price'
           end as reason,
           case when jj.vis30 > 0 then round(jj.u30 * 100.0 / jj.vis30, 1) end as conv30,
           case when jj.visp30 > 0 then round(jj.up30 * 100.0 / jj.visp30, 1) end as convp30
      from judged jj
  ),
  priced as (
    select w.*,
           case when w.reason = 'price' and w.margin_now is not null and w.final_cost is not null
                     and w.margin_now * 100 > (r->>'min_margin')::numeric
                then greatest((r->>'min_margin')::numeric,
                              round(w.margin_now * 100 * (1 - case when w.verdict in ('very_slow', 'no_sales', 'new_no_sale')
                                                                     then (r->>'cut_very_slow')::numeric else (r->>'cut_slow')::numeric end / 100)))
           end as new_margin
      from why w
  ),
  sugg as (
    select pr.*, case when pr.new_margin is not null then app_private.price_at_margin(pr.id, pr.new_margin) end as new_price
      from priced pr
  ),
  checked as (
    select b.*, array_remove(array[
      -- listing
      case when b.listing_error is not null then jsonb_build_object('k', 'not_on_noon', 'level', 'bad', 'section', 'rejection',
        'text', 'مش لاقيينه على نون: ' || left(b.listing_error, 120)) end,
      case when b.listing_error is null and b.live is false then jsonb_build_object('k', 'not_live', 'level', 'bad', 'section', 'rejection',
        'text', 'مش Live على نون' || coalesce(': ' || left(b.listing_issue, 140), '')
                || case when b.stock > 0 then ' (وعليه ' || b.stock || ' قطعة مخزون)' else '' end) end,
      -- sales against stock
      case b.verdict
        when 'new_wait' then jsonb_build_object('k', 'new_stock', 'level', 'info', 'section', null,
          'text', 'لسه واصل من ' || b.days_in || ' يوم: باع ' || b.u30 || ' في آخر 30 يوم، منهم ' || b.u_since || ' من ساعة ما وصل')
        when 'new_good' then jsonb_build_object('k', 'new_stock', 'level', 'info', 'section', null,
          'text', 'بداية كويسة: باع ' || b.u30 || ' في آخر 30 يوم، منهم ' || b.u_since || ' من ساعة ما وصل من ' || b.days_in || ' يوم')
        when 'new_no_sale' then jsonb_build_object('k', 'new_no_sale', 'level', 'warn', 'section', 'ads',
          'text', 'وصل من ' || b.days_in || ' يوم ومابعش لسه'
                  || case when b.u30 > 0 then ' (الـ ' || b.u30 || ' قطعة اللي في آخر 30 يوم اتباعوا قبل ما يوصل)' else '' end)
        when 'no_sales' then jsonb_build_object('k', 'no_sales', 'level', 'bad', 'section', 'ads',
          'text', 'مابعش ولا قطعة في آخر 30 يوم وعليه ' || b.stock || ' قطعة'
                  || case when b.up30 > 0 then ' (كان بيبيع ' || b.up30 || ' الشهر اللي قبله)' else '' end)
        when 'slow' then jsonb_build_object('k', 'slow', 'level', 'warn', 'section', 'liquidation',
          'text', 'بطيء: باع ' || b.u30 || ' في آخر 30 يوم' || case when b.in30 < 30 then ' (كان فيه رصيد ' || b.in30 || ' يوم بس)' else '' end
                  || '، والمخزون ' || b.stock || ' يكفي ' || b.cover || ' يوم')
        when 'very_slow' then jsonb_build_object('k', 'very_slow', 'level', 'bad', 'section', 'liquidation',
          'text', 'بطيء جدًا: باع ' || b.u30 || ' بس في آخر 30 يوم' || case when b.in30 < 30 then ' (كان فيه رصيد ' || b.in30 || ' يوم)' else '' end
                  || '، والمخزون ' || b.stock || ' يكفي ' || case when b.cover > 365 then 'أكتر من سنة' else b.cover || ' يوم' end)
        when 'good' then jsonb_build_object('k', 'selling', 'level', 'info', 'section', null,
          'text', 'بيبيع كويس: باع ' || b.u30 || ' في آخر 30 يوم، والمخزون ' || b.stock || ' يكفي ' || b.cover || ' يوم')
        else null end,
      case when b.dropped then jsonb_build_object('k', 'dropped', 'level', case when coalesce(b.rate_after, 0) = 0 then 'bad' else 'warn' end, 'section', 'ads',
        'text', 'كان بيبيع ' || round(b.rate_before * 7, 1) || ' في الأسبوع قبل ما المخزون يوصل، ومن ساعة ما وصل من ' || b.days_in || ' يوم '
                || case when coalesce(b.rate_after, 0) = 0 then 'مابعش' else round(b.rate_after * 7, 1) || ' في الأسبوع' end) end,
      -- the reason
      case b.reason
        when 'listing' then jsonb_build_object('k', 'why', 'level', 'why', 'section', 'rejection', 'text', 'السبب: المنتج مش Live، صلّحه الأول')
        when 'was_down' then jsonb_build_object('k', 'why', 'level', 'why', 'section', 'rejection',
          'text', 'السبب: كان مش Live ' || b.not_live_days || ' يوم من آخر 30')
        when 'buy_box' then jsonb_build_object('k', 'why', 'level', 'why', 'section', 'buybox',
          'text', 'السبب: الـ Buy Box مع حد تاني (معانا ' || round(b.bb30) || '% بس)، تنزيل السعر لوحده مش هيكفي من غير ما نشوف سعره')
        when 'visitors' then jsonb_build_object('k', 'why', 'level', 'why', 'section', 'ads',
          'text', 'السبب: زوار قليلين، ' || b.vis30 || ' زائر في آخر 30 يوم' || case when b.visp30 > 0 then ' بدل ' || b.visp30 else '' end || '؛ محتاج إعلان أو ظهور')
        when 'price' then jsonb_build_object('k', 'why', 'level', 'why', 'section', 'price',
          'text', 'السبب: ' || case when b.vis30 > 0 then 'بيتشاف ومحدش بيشتري، ' || b.vis30 || ' زائر واشترى ' || b.u30 || ' (' || coalesce(b.conv30, 0) || '%'
                                    || case when b.convp30 is not null then ' بدل ' || b.convp30 || '%' else '' end || ')' else 'السعر' end
                  || case when b.current_price is not null and b.avg_price_90 is not null and b.current_price >= b.avg_price_90 * 1.10
                          then '، وسعره دلوقتي ' || to_char(b.current_price, 'FM999990.00') || ' أعلى من متوسط بيعه ' || to_char(b.avg_price_90, 'FM999990.00') else '' end)
        else null end,
      -- the action
      case when b.reason = 'price' and b.new_price is not null and b.new_price < b.current_price then jsonb_build_object('k', 'suggest', 'level', 'action', 'section', 'price',
        'price', b.new_price, 'margin', b.new_margin,
        'text', 'المقترح: الهامش ' || round(b.margin_now * 100) || '% عالي على السرعة دي، نزّل لهامش ' || b.new_margin || '% = سعر '
                || to_char(b.new_price, 'FM999990.00') || ' بدل ' || to_char(b.current_price, 'FM999990.00'))
           when b.reason = 'price' and b.margin_now is not null and b.margin_now * 100 <= (r->>'min_margin')::numeric then jsonb_build_object('k', 'suggest', 'level', 'action', 'section', 'ads',
        'text', 'المقترح: الهامش ' || round(b.margin_now * 100) || '% ومفيش مساحة ننزل، محتاج إعلان أو عرض أو تصفية') end,
      -- price and cost
      case when b.final_cost is null then jsonb_build_object('k', 'no_cost', 'level', 'warn', 'section', 'price',
        'text', 'من غير تكلفة، فمش عارفين بيكسب ولا بيخسر') end,
      case when b.margin_now < 0 then jsonb_build_object('k', 'losing', 'level', 'bad', 'section', 'price',
        'text', 'بيخسر ' || to_char(abs(b.profit_now), 'FM999990.00') || ' ر.س في كل قطعة بسعر ' || to_char(b.current_price, 'FM999990.00')
                || coalesce('، أقل سعر مناسب ' || to_char(b.display_price, 'FM999990.00'), '')) end,
      case when b.margin_now >= 0 and v_target is not null and b.margin_now * 100 < v_target then jsonb_build_object('k', 'below_target', 'level', 'warn', 'section', 'price',
        'text', 'هامشه ' || round(b.margin_now * 100) || '% وتحت المطلوب ' || round(v_target) || '%'
                || coalesce('، السعر المناسب ' || to_char(b.display_price, 'FM999990.00'), '')) end,
      case when b.reason is distinct from 'price' and b.current_price is not null and b.avg_price_90 is not null and b.units_90 >= 3
             and b.current_price >= b.avg_price_90 * 1.10
        then jsonb_build_object('k', 'price_above_usual', 'level', 'warn', 'section', 'price',
        'text', 'سعره دلوقتي ' || to_char(b.current_price, 'FM999990.00') || ' أعلى من متوسط ما اتباع بيه آخر 90 يوم ('
                || to_char(b.avg_price_90, 'FM999990.00') || ')') end,
      case when b.cost_up_pct is not null and not b.cost_up_handled then jsonb_build_object('k', 'cost_up', 'level', 'warn', 'section', 'price',
        'text', 'التكلفة زادت ' || round(b.cost_up_pct) || '% والسعر ماتغيرش') end,
      -- Buy Box
      case when b.buy_box_pct is not null and b.buy_box_pct < 100 and b.reason is distinct from 'buy_box' then jsonb_build_object('k', 'buy_box',
        'level', case when b.buy_box_pct < 50 then 'bad' else 'warn' end, 'section', 'buybox',
        'text', 'ماسكين الـ Buy Box ' || round(b.buy_box_pct) || '% بس من الزوار') end,
      -- stock
      case when b.restock = 'out' then jsonb_build_object('k', 'out_of_stock', 'level', 'bad', 'section', 'restock',
        'text', 'خلص من مخزون نون وهو بيبيع') end,
      case when b.restock = 'soon' then jsonb_build_object('k', 'stock_low', 'level', 'warn', 'section', 'restock',
        'text', 'المخزون هيخلص' || coalesce(' خلال ' || round(b.restock_cover) || ' يوم', ' قريب') || '، محتاج توريد') end,
      -- expiry
      case when b.expiry < current_date then jsonb_build_object('k', 'expired', 'level', 'bad', 'section', 'liquidation',
        'text', 'فيه صلاحية خلصت ' || to_char(b.expiry, 'YYYY-MM-DD')) end,
      case when b.expiry >= current_date and b.expiry <= current_date + 60 then jsonb_build_object('k', 'expiring', 'level', 'warn', 'section', 'liquidation',
        'text', 'صلاحية بتخلص ' || to_char(b.expiry, 'YYYY-MM-DD') || ' (بعد ' || (b.expiry - current_date) || ' يوم)') end,
      -- history is short
      case when b.first_known > v_day - 30 and b.verdict in ('slow', 'very_slow', 'no_sales') then jsonb_build_object('k', 'short_history', 'level', 'info', 'section', null,
        'text', 'رصيد نون متسجل من ' || to_char(b.first_known, 'YYYY-MM-DD') || ' بس، فالحكم على المدة دي') end,
      -- already with the team
      case when b.open_work > 0 then jsonb_build_object('k', 'with_team', 'level', 'info', 'section', null,
        'text', 'عليه شغل مفتوح مع الفريق في: ' || b.open_sections) end
    ]::jsonb[], null) as checks
      from sugg b
  )
  select jsonb_build_object(
    'target_pct', v_target,
    'sales_day', v_day,
    'rules', r,
    'items', coalesce((select jsonb_agg(x order by x->>'rank', x->>'code', x->>'sku') from (
      select jsonb_build_object(
               'code', h.code, 'matched_by', h.matched_by, 'product_id', c.id, 'sku', c.sku, 'partner_sku', c.partner_sku,
               'name', c.product_name, 'barcode', c.barcode, 'quantity', c.quantity, 'quantity_source', c.quantity_source,
               'price', c.current_price, 'cost', c.final_cost, 'margin', round(c.margin_now * 100, 1), 'profit', round(c.profit_now, 2),
               'display_price', c.display_price, 'avg_price_90', c.avg_price_90,
               'units_30', c.u30, 'units_prev_30', c.up30, 'stock', c.stock, 'buy_box_pct', c.buy_box_pct,
               'live', c.live, 'cover_days', c.cover, 'days_in_stock', c.in30, 'arrived_days', c.days_in, 'sold_since_arrival', c.u_since,
               'visitors_30', c.vis30, 'verdict', c.verdict, 'reason', c.reason, 'new_price', c.new_price, 'new_margin', c.new_margin,
               'level', lv.level,
               'rank', case lv.level when 'bad' then '1' when 'warn' then '2' else '3' end,
               'checks', case when lv.level = 'ok' then jsonb_build_array(jsonb_build_object('k', 'ok', 'level', 'ok', 'section', null,
                           'text', 'تمام' || coalesce('، والهامش ' || round(c.margin_now * 100) || '%', ''))) || to_jsonb(c.checks)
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

-- ---------------------------------------------------------------------------- 2. pieces from the name
alter table public.products
  add column if not exists quantity_source text not null default 'default' check (quantity_source in ('default', 'name', 'manual')),
  add column if not exists quantity_note text;
-- quantities already above 1 were typed by someone → pinned
update public.products set quantity_source = 'manual' where quantity > 1 and quantity_source = 'default';

create table if not exists public.pack_qty_reviews (
  product_id  bigint primary key references public.products (id),
  suggested   integer not null check (suggested >= 1),
  info        jsonb not null default '{}',
  noon_name   text,
  odoo_name   text,
  status      text not null default 'pending' check (status in ('pending', 'applied', 'kept')),
  decided_by  uuid,
  decided_at  timestamptz,
  updated_at  timestamptz not null default now()
);
alter table public.pack_qty_reviews enable row level security;
revoke all on public.pack_qty_reviews from anon, authenticated;

create or replace function app_private.pack_norm(s text)
returns text language sql immutable as $$
  select lower(translate(coalesce(s, ''), '٠١٢٣٤٥٦٧٨٩×', '0123456789x'))
$$;

-- every "count" in a name: kind 'pack' (packs of the thing Odoo sells) or 'piece' (often what's inside one pack)
create or replace function app_private.pack_candidates(p_name text)
returns table (n int, kind text, token text) language sql immutable as $$
  with s as (select app_private.pack_norm(p_name) t)
  select m[2]::int, 'pack', btrim(m[1]) from s, regexp_matches(s.t, '((?:pack|set|box|bundle|case|pack size) of\s*([0-9]{1,3}))', 'g') m
  union all
  select m[2]::int, 'pack', btrim(m[1]) from s, regexp_matches(s.t, '(([0-9]{1,3})\s*-?\s*(?:packs?|boxes|bottles|tubes|jars|cans|bundles?))(?![a-z])', 'g') m
  union all   -- "2 x 100ml", "2x" (not a size such as 10 x 20 cm)
  select m[2]::int, 'pack', btrim(m[1]) from s, regexp_matches(s.t, '(?:^|[^0-9.a-z])(([0-9]{1,2})\s*x)(?![a-z]|\s*[0-9.]+\s*(?:cm|mm|m|in|inch|")(?![a-z]))', 'g') m
  union all   -- "100ml x 2", "x 3"
  select m[2]::int, 'pack', btrim(m[1]) from s, regexp_matches(s.t, '(?:^|[^a-z0-9])(x\s*([0-9]{1,2}))(?![0-9.]|\s*(?:cm|mm|ml|g|m)(?![a-z]))', 'g') m
  union all
  select m[2]::int, 'piece', btrim(m[1]) from s, regexp_matches(s.t,
    '(([0-9]{1,4})\s*-?\s*(?:pieces?|pcs?|count|ct|condoms|wipes|strips|sachets|patches|lancets|pads|diapers|masks|batteries|tests|tablets|capsules|sheets|rolls|bags|gloves|needles|syringes))(?![a-z])', 'g') m
  union all   -- Arabic
  select m[2]::int, 'pack', btrim(m[1]) from s, regexp_matches(s.t, '(([0-9]{1,3})\s*(?:عبوات|عبوة|علب|علبة|باكو|باكت))', 'g') m
  union all
  select m[2]::int, 'piece', btrim(m[1]) from s, regexp_matches(s.t, '(([0-9]{1,4})\s*(?:قطعة|قطع|حبة|حبات))', 'g') m
  union all
  select 2, 'pack', m[1] from s, regexp_matches(s.t, '(عبوتين|علبتين)', 'g') m
  union all
  select 2, 'piece', m[1] from s, regexp_matches(s.t, '(قطعتين)', 'g') m
$$;

-- the decision for one product: numbers that are in Odoo's name too are what's inside what Odoo sells
create or replace function app_private.pack_decide(p_noon text, p_odoo text)
returns jsonb language plpgsql immutable as $$
declare
  v_odoo int[]; c record;
  v_mult int[] := '{}'; v_unclear_n int[] := '{}'; v_unclear text[] := '{}'; v_tokens text[] := '{}'; v_why text;
begin
  select coalesce(array_agg(distinct x[1]::int), '{}') into v_odoo
    from regexp_matches(app_private.pack_norm(p_odoo), '([0-9]{1,6})', 'g') x;
  for c in select distinct q.n, q.kind, q.token from app_private.pack_candidates(p_noon) q loop
    continue when c.n < 2;
    v_tokens := v_tokens || c.token;
    continue when p_odoo is not null and c.n = any(v_odoo);
    if c.kind = 'pack' and c.n <= 24 then v_mult := v_mult || c.n;
    elsif c.kind = 'pack' or c.n <= 12 then v_unclear := v_unclear || c.token; v_unclear_n := v_unclear_n || c.n;
    end if;
  end loop;
  select coalesce(array_agg(distinct m order by m), '{}') into v_mult from unnest(v_mult) m;
  if cardinality(v_mult) = 0 and cardinality(v_unclear) = 0 then
    return jsonb_build_object('qty', 1, 'confidence', case when cardinality(v_tokens) > 0 then 'contents' else 'none' end,
                              'tokens', to_jsonb(v_tokens), 'odoo_numbers', to_jsonb(v_odoo));
  end if;
  if p_odoo is not null and cardinality(v_mult) = 1 and cardinality(v_unclear) = 0 then
    return jsonb_build_object('qty', v_mult[1], 'confidence', 'clear', 'tokens', to_jsonb(v_tokens), 'odoo_numbers', to_jsonb(v_odoo));
  end if;
  v_why := case when p_odoo is null then 'مالوش اسم في Odoo نقارن بيه'
                when cardinality(v_mult) > 1 then 'فيه أكتر من رقم'
                when cardinality(v_unclear) > 0 and cardinality(v_mult) = 0 then 'الرقم ممكن يكون اللي جوه العبوة'
                else 'فيه أكتر من رقم' end;
  return jsonb_build_object('qty', coalesce(v_mult[1], case when v_unclear_n[1] <= 12 then v_unclear_n[1] end, 1),
                            'confidence', 'unclear', 'why', v_why, 'tokens', to_jsonb(v_tokens), 'odoo_numbers', to_jsonb(v_odoo));
end $$;

-- scan products whose quantity isn't pinned: apply clear cases, queue unclear ones (null = every product)
create or replace function app_private.pack_qty_scan(p_sku text default null)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare
  x record; d jsonb; p public.products; v_q int;
  v_applied int := 0; v_reverted int := 0;
begin
  for x in select pr.id, pr.product_name, pr.odoo_product_ref, pr.quantity, pr.quantity_source
             from public.products pr
            where (p_sku is null or upper(pr.sku) = upper(p_sku)) and pr.quantity_source <> 'manual'
  loop
    d := app_private.pack_decide(x.product_name, x.odoo_product_ref);
    if d->>'confidence' = 'unclear' then
      insert into public.pack_qty_reviews as t (product_id, suggested, info, noon_name, odoo_name)
      values (x.id, greatest(1, (d->>'qty')::int), d, x.product_name, x.odoo_product_ref)
      on conflict (product_id) do update set
        suggested = excluded.suggested, info = excluded.info, updated_at = now(),
        status = case when t.noon_name is not distinct from excluded.noon_name and t.odoo_name is not distinct from excluded.odoo_name
                      then t.status else 'pending' end,
        decided_by = case when t.noon_name is not distinct from excluded.noon_name and t.odoo_name is not distinct from excluded.odoo_name
                          then t.decided_by end,
        decided_at = case when t.noon_name is not distinct from excluded.noon_name and t.odoo_name is not distinct from excluded.odoo_name
                          then t.decided_at end,
        noon_name = excluded.noon_name, odoo_name = excluded.odoo_name;
      continue;
    end if;
    delete from public.pack_qty_reviews where product_id = x.id and status = 'pending';
    v_q := (d->>'qty')::int;
    if v_q <> x.quantity and (d->>'confidence' = 'clear' or x.quantity_source = 'name') then
      select * into p from public.products where id = x.id;
      perform app_private.apply_manual_change(p, v_q, p.discount_value, p.discount_type, 'manual_quantity', null);
      update public.products
         set quantity_source = case when v_q > 1 then 'name' else 'default' end,
             quantity_note = case when v_q > 1 then 'من اسم نون: ' || (select string_agg(t, '، ') from jsonb_array_elements_text(d->'tokens') t) end
       where id = x.id;
      if v_q > 1 then v_applied := v_applied + 1; else v_reverted := v_reverted + 1; end if;
    end if;
  end loop;
  return jsonb_build_object('applied', v_applied, 'reverted', v_reverted,
                            'pending', (select count(*) from public.pack_qty_reviews where status = 'pending'));
end $$;

create or replace function public.pack_qty_scan()
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
begin
  perform app_private.require_permission('edit_quantity_discount');
  return app_private.pack_qty_scan(null);
end $$;

-- the review screen: unclear ones waiting, and the ones that were set from the name (to double-check)
create or replace function public.pack_qty_list()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
begin
  if not app_private.is_active_member() then raise exception 'ليس لديك صلاحية لهذه العملية' using errcode = '42501'; end if;
  return jsonb_build_object(
    'pending', coalesce((select jsonb_agg(jsonb_build_object(
        'product_id', p.id, 'sku', p.sku, 'name', p.product_name, 'odoo_name', p.odoo_product_ref, 'quantity', p.quantity,
        'suggested', r.suggested, 'tokens', r.info->'tokens', 'why', r.info->>'why', 'final_cost', p.final_cost, 'unit_price', p.unit_price)
        order by p.sku)
      from public.pack_qty_reviews r join public.products p on p.id = r.product_id
     where r.status = 'pending' and p.quantity_source <> 'manual'), '[]'::jsonb),
    'from_name', coalesce((select jsonb_agg(jsonb_build_object(
        'product_id', p.id, 'sku', p.sku, 'name', p.product_name, 'odoo_name', p.odoo_product_ref, 'quantity', p.quantity,
        'note', p.quantity_note, 'final_cost', p.final_cost, 'unit_price', p.unit_price) order by p.sku)
      from public.products p where p.quantity_source = 'name'), '[]'::jsonb),
    'pinned', (select count(*) from public.products where quantity_source = 'manual'));
end $$;

-- apply (with the number given, else the suggestion) or keep 1; either way it's a person's decision → pinned
create or replace function public.pack_qty_decide(p_ids bigint[], p_action text, p_qty integer default null)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare v_uid uuid := auth.uid(); x record; p public.products; v_q int; v_n int := 0;
begin
  perform app_private.require_permission('edit_quantity_discount');
  if p_action not in ('apply', 'keep') then raise exception 'إجراء غير معروف' using errcode = '22023'; end if;
  if p_qty is not null and (p_qty < 1 or p_qty > 1000) then raise exception 'عدد القطع لازم يكون من 1 لـ 1000' using errcode = '22023'; end if;
  for x in select pr.id, pr.quantity, r.suggested, pr.quantity_source
             from public.products pr left join public.pack_qty_reviews r on r.product_id = pr.id
            where pr.id = any(coalesce(p_ids, '{}'))
  loop
    v_q := case when p_action = 'keep' then x.quantity else coalesce(p_qty, x.suggested, x.quantity) end;
    if v_q <> x.quantity then
      select * into p from public.products where id = x.id;
      perform app_private.apply_manual_change(p, v_q, p.discount_value, p.discount_type, 'manual_quantity', v_uid);
    end if;
    update public.products set quantity_source = 'manual',
           quantity_note = case when p_action = 'apply' then 'اتراجع من الاسم' else 'اتأكد إنه ' || v_q end
     where id = x.id;
    update public.pack_qty_reviews set status = case when p_action = 'apply' then 'applied' else 'kept' end,
           decided_by = v_uid, decided_at = now() where product_id = x.id;
    v_n := v_n + 1;
  end loop;
  return jsonb_build_object('done', v_n);
end $$;

-- a quantity typed by hand is pinned
create or replace function public.set_product_quantity(p_sku text, p_quantity integer)
returns public.products language plpgsql security definer set search_path = public, app_private as $$
declare p public.products;
begin
  perform app_private.require_permission('edit_quantity_discount');
  p := app_private.set_product_quantity_core(p_sku, p_quantity);
  update public.products set quantity_source = 'manual', quantity_note = null where id = p.id returning * into p;
  return p;
end $$;

-- release the pin: the name decides again
create or replace function public.product_quantity_unpin(p_sku text)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare p public.products; v jsonb;
begin
  perform app_private.require_permission('edit_quantity_discount');
  p := app_private.find_product(p_sku);
  update public.products set quantity_source = 'default', quantity_note = null where id = p.id;
  delete from public.pack_qty_reviews where product_id = p.id;
  v := app_private.pack_qty_scan(p.sku);
  return v || jsonb_build_object('quantity', (select quantity from public.products where id = p.id));
end $$;

-- re-scan when Odoo names may have changed (a cost refresh finished) or new products came in (an import finished)
create or replace function app_private.tg_pack_qty_after_run()
returns trigger language plpgsql security definer set search_path = public, app_private as $$
begin
  if new.status::text = 'completed' and old.status::text is distinct from 'completed' then
    perform app_private.pack_qty_scan(to_jsonb(new)->>'scope_sku');
  end if;
  return null;
end $$;
drop trigger if exists cost_runs_pack_qty on public.cost_runs;
create trigger cost_runs_pack_qty after update of status on public.cost_runs
  for each row execute function app_private.tg_pack_qty_after_run();
drop trigger if exists import_runs_pack_qty on public.import_runs;
create trigger import_runs_pack_qty after update of status on public.import_runs
  for each row execute function app_private.tg_pack_qty_after_run();

-- ---------------------------------------------------------------------------- 2b. the catalog: filter and mark
drop function if exists public.search_products(jsonb, integer, integer, text);
-- (as 0036, plus quantity_source / quantity_note and the qty_source filter)
create or replace function public.search_products(p_filters jsonb default '{}', p_limit integer default 50,
                                       p_offset integer default 0, p_sort text default 'sku')
returns table (
  id bigint, sku text, partner_sku text, product_name text, barcode text, category text, noon_url text,
  noon_price numeric, noon_price_source public.price_source, quantity integer, quantity_source text, quantity_note text, discount_value numeric, discount_type public.discount_type,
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

-- ---------------------------------------------------------------------------- 3. sales for any period
create or replace function public.products_sales_range(p_skus text[], p_from date, p_to date)
returns table (sku text, units bigint, revenue numeric, visitors bigint)
language plpgsql stable security definer set search_path = public, app_private as $$
begin
  if not app_private.is_active_member() then raise exception 'ليس لديك صلاحية لهذه العملية' using errcode = '42501'; end if;
  if p_from is null or p_to is null or p_from > p_to then raise exception 'الفترة غير صالحة' using errcode = '22023'; end if;
  if p_to - p_from > 800 then raise exception 'أقصى فترة سنتين' using errcode = '22023'; end if;
  if cardinality(coalesce(p_skus, '{}')) > 3000 then raise exception 'أقصى عدد 3000 منتج' using errcode = '22023'; end if;
  return query
    select k.k, coalesce(sum(s.gross_units), 0)::bigint, coalesce(sum(s.revenue_shipped), 0)::numeric, coalesce(sum(s.your_visitors), 0)::bigint
      from (select distinct upper(btrim(x)) k from unnest(p_skus) x) k
      left join public.noon_daily_sales s on upper(s.sku) = k.k and s.day between p_from and p_to
     group by k.k;
end $$;

revoke all on function app_private.check_rules() from public, anon, authenticated;
revoke all on function app_private.price_at_margin(bigint, numeric) from public, anon, authenticated;
revoke all on function app_private.pack_qty_scan(text) from public, anon, authenticated;
revoke all on function public.check_rules(), public.check_rules_save(jsonb), public.pack_qty_scan(), public.pack_qty_list(),
              public.pack_qty_decide(bigint[], text, integer), public.set_product_quantity(text, integer),
              public.product_quantity_unpin(text), public.products_sales_range(text[], date, date) from public, anon;
grant execute on function public.check_rules(), public.check_rules_save(jsonb), public.pack_qty_scan(), public.pack_qty_list(),
              public.pack_qty_decide(bigint[], text, integer), public.set_product_quantity(text, integer),
              public.product_quantity_unpin(text), public.products_sales_range(text[], date, date) to authenticated;

-- first pass over every product
select app_private.pack_qty_scan(null);
