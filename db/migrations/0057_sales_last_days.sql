-- =====================================================================
-- Noon Smart Cost Catalog — 0057: sales for the last N days of Noon's data, for many products (2026-12-09)
-- The sales columns' period picker (catalog, «فحص المنتجات»): "60 days" means the 60 days ending on the last day
-- Noon's report has given us — the same end as the built-in 30-day numbers. A custom period uses
-- products_sales_range (0056).
-- Also:
--   · cost_alerts no longer counts a cost that went up because the pieces changed (0056 set pieces from names)
--   · «فحص المنتجات» is faster on long lists (equality joins, the 90 days read once) and judges "runs out soon"
--     from its own speed (rule low_days, 10 by default) instead of the slower restock list
-- =====================================================================
create or replace function public.products_sales_days(p_skus text[], p_days integer)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_to date; v_from date;
begin
  if not app_private.is_active_member() then raise exception 'ليس لديك صلاحية لهذه العملية' using errcode = '42501'; end if;
  if p_days is null or p_days < 1 or p_days > 800 then raise exception 'الفترة غير صالحة' using errcode = '22023'; end if;
  select max(day) into v_to from public.noon_daily_sales;
  v_to := coalesce(v_to, current_date - 1);
  v_from := v_to - (p_days - 1);
  return jsonb_build_object('from', v_from, 'to', v_to,
    'rows', coalesce((select jsonb_object_agg(r.sku, jsonb_build_object('units', r.units, 'revenue', r.revenue, 'visitors', r.visitors))
                        from public.products_sales_range(p_skus, v_from, v_to) r), '{}'::jsonb));
end $$;
revoke all on function public.products_sales_days(text[], integer) from public, anon;
grant execute on function public.products_sales_days(text[], integer) to authenticated;

-- ---------------------------------------------------------------------------- rules: + low_days
create or replace function app_private.check_rules()
returns jsonb language sql stable security definer set search_path = public, app_private as $$
  select jsonb_build_object('good_days', 30, 'slow_days', 60, 'new_days', 14, 'early_days', 7,
                            'min_margin', 10, 'cut_slow', 25, 'cut_very_slow', 50, 'low_days', 10)
         || coalesce((select value from public.app_settings where key = 'check_rules'), '{}'::jsonb)
$$;
revoke all on function app_private.check_rules() from public, anon, authenticated;

-- ---------------------------------------------------------------------------- cost went up in Odoo (not because of pieces)
create or replace function public.cost_alerts(p_days int default 90)
returns table (product_id bigint, sku text, product_name text, changed_at timestamptz, old_cost numeric, new_cost numeric,
               increase_pct numeric, source_po text, buyer_name text, current_price numeric, margin_now numeric, target_pct numeric,
               display_price numeric, price_changed_after boolean)
language plpgsql stable security definer set search_path = public, app_private as $$
begin
  if not app_private.is_active_member() then raise exception 'غير مصرح' using errcode = '42501'; end if;
  return query
  with last_up as (
    select distinct on (h.product_id) h.product_id, h.created_at, h.previous_final_cost, h.new_final_cost, h.source_po, h.buyer_name
      from public.cost_history h
     where h.new_final_cost > h.previous_final_cost and h.previous_final_cost > 0
       and h.change_type <> 'manual_quantity'
       and h.quantity is not distinct from coalesce(h.previous_quantity, h.quantity)
       and h.created_at > now() - make_interval(days => greatest(1, least(coalesce(p_days, 90), 730)))
     order by h.product_id, h.created_at desc
  )
  select p.id, p.sku, p.product_name, l.created_at, round(l.previous_final_cost, 2), round(l.new_final_cost, 2),
         round((l.new_final_cost / l.previous_final_cost - 1) * 100, 1), l.source_po, l.buyer_name, pp.current_price,
         round(pp.margin_now * 100, 1), s.target_pct, pp.display_price,
         exists (select 1 from public.noon_price_history nh where nh.product_id = p.id and nh.created_at > l.created_at)
    from last_up l join public.products p on p.id = l.product_id
    join public.product_prices pp on pp.product_id = p.id
    cross join public.pricing_settings s
   where pp.margin_now is not null and pp.margin_now * 100 < s.target_pct
   order by pp.margin_now;
end $$;
revoke all on function public.cost_alerts(int) from public, anon;
grant execute on function public.cost_alerts(int) to authenticated;

-- ---------------------------------------------------------------------------- «فحص المنتجات», faster
create or replace function public.products_check(p_codes text[])
returns jsonb language plpgsql volatile security definer set search_path = public, app_private as $$
declare
  v_codes text[];
  v_target numeric;
  v_day date;
  v_keys text[];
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
  -- the products the codes point at (three equality joins: fast on indexes)
  create temp table if not exists _chk_hit (code text, id bigint, matched_by text) on commit drop;
  truncate _chk_hit;
  insert into _chk_hit
    select distinct on (x.code, x.id) x.code, x.id, x.matched_by from (
      select c.code, p.id, 'sku' matched_by, 1 o from unnest(v_codes) c(code) join public.products p on upper(p.sku) = c.code
      union all
      select c.code, p.id, 'partner_sku', 2 from unnest(v_codes) c(code) join public.products p on upper(p.partner_sku) = c.code
      union all
      select c.code, p.id, 'barcode', 3 from unnest(v_codes) c(code) join public.products p on upper(btrim(p.barcode)) = c.code
    ) x order by x.code, x.id, x.o;
  select coalesce(array_agg(distinct upper(p.sku)), '{}') into v_keys from _chk_hit h join public.products p on p.id = h.id;

  with codes as (select unnest(v_codes) code),
  hit as (select * from _chk_hit),
  ids as (select distinct h.id, upper(p.sku) k from hit h join public.products p on p.id = h.id),
  snap as (select distinct s.day from public.noon_daily_stock s where s.day > v_day - 90 and s.day <= v_day),
  sales90 as (select upper(x.sku) k, x.day, x.gross_units, x.your_visitors, x.buy_box_pct
                from public.noon_daily_sales x where upper(x.sku) = any(v_keys) and x.day > v_day - 90 and x.day <= v_day),
  stock90 as (select upper(st.sku) k, st.day, st.qty
                from public.noon_daily_stock st where upper(st.sku) = any(v_keys) and st.day > v_day - 90 and st.day <= v_day),
  grid as (   -- one row per product per day for 90 days: units sold, visitors, and the Noon stock that day
    select i.id, d.day,
           coalesce(x.gross_units, 0) units, coalesce(x.your_visitors, 0) visitors, x.buy_box_pct bb,
           case when sn.day is not null then coalesce(st.qty, 0) end as qty_raw
      from ids i
      cross join generate_series(v_day - 89, v_day, interval '1 day') g(dd)
      cross join lateral (select g.dd::date as day) d
      left join sales90 x on x.k = i.k and x.day = d.day
      left join snap sn on sn.day = d.day
      left join stock90 st on st.k = i.k and st.day = d.day
  ),
  filled as (   -- days without a stock snapshot take the last known stock
    select g.*, max(g.qty_raw) over (partition by g.id, g.grp) as qty
      from (select g0.*, count(g0.qty_raw) over (partition by g0.id order by g0.day) grp from grid g0) g
  ),
  mv as (
    select m.product_id id, m.last_in_day, m.stock_qty, m.not_live_days, m.units_30, m.units_prev_30
      from public.product_movement m where m.product_id in (select id from ids)
  ),
  agg as materialized (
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
      from ids i join public.noon_daily_sales s on upper(s.sku) = i.k and s.day > v_day - 90
     where upper(s.sku) = any(v_keys) group by i.id
  ),
  ca as (select a.product_id, a.increase_pct, a.price_changed_after from public.cost_alerts(90) a where a.product_id in (select id from ids)),
  ex as (select e.product_id, min(e.expiry_date) d from public.product_expiry e where e.product_id in (select id from ids) group by 1),
  wk as (select w.product_id, string_agg(distinct t.name, '، ') sections, count(*) n
           from public.team_work_items w join public.team_sections t on t.id = w.section_id
          where w.product_id in (select id from ids) and w.status not in ('confirmed', 'closed') group by 1),
  base as materialized (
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
           ca.increase_pct as cost_up_pct, coalesce(ca.price_changed_after, true) as cost_up_handled,
           ex.d as expiry, wk.sections as open_sections, coalesce(wk.n, 0) as open_work
      from ids
      join public.products p on p.id = ids.id
      left join public.product_prices pp on pp.product_id = p.id
      left join public.noon_listing_status ls on upper(ls.sku) = upper(p.sku)
      left join public.product_movement m on m.product_id = p.id
      left join public.noon_product_stats_cache sc on sc.k = upper(p.sku)
      left join agg a on a.id = p.id
      left join sold90 s9 on s9.id = p.id
      left join ca on ca.product_id = p.id
      left join ex on ex.product_id = p.id
      left join wk on wk.product_id = p.id
  ),
  speed as materialized (   -- the sales judgement
    select b.*,
           -- speed per day on the days with stock (sales on a zero-stock day still count: it sold out that day)
           case when coalesce(b.in30, 0) > 0 then b.u30::numeric / b.in30
                when b.u30 > 0 then b.u30::numeric / 30 end as rate,
           (b.days_in is not null and b.days_in < (r->>'new_days')::int) as is_new,
           case when b.in_since > 0 then b.u_since::numeric / b.in_since end as rate_after,
           case when b.in_before > 0 then b.u_before::numeric / b.in_before end as rate_before
      from base b
  ),
  judged as materialized (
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
  why as materialized (   -- the likely reason, in order; 'price' means a lower price is the fix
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
  priced as materialized (
    select w.*,
           case when w.reason = 'price' and w.margin_now is not null and w.final_cost is not null
                     and w.margin_now * 100 > (r->>'min_margin')::numeric
                then greatest((r->>'min_margin')::numeric,
                              round(w.margin_now * 100 * (1 - case when w.verdict in ('very_slow', 'no_sales', 'new_no_sale')
                                                                     then (r->>'cut_very_slow')::numeric else (r->>'cut_slow')::numeric end / 100)))
           end as new_margin
      from why w
  ),
  sugg as materialized (
    select pr.*, case when pr.new_margin is not null then app_private.price_at_margin(pr.id, pr.new_margin) end as new_price
      from priced pr
  ),
  checked as materialized (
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
      case when b.stock = 0 and b.u30 > 0 then jsonb_build_object('k', 'out_of_stock', 'level', 'bad', 'section', 'restock',
        'text', 'خلص من مخزون نون وهو بيبيع (باع ' || b.u30 || ' في آخر 30 يوم)') end,
      case when b.stock > 0 and b.cover is not null and b.cover <= (r->>'low_days')::numeric and not coalesce(b.is_new, false) then jsonb_build_object('k', 'stock_low', 'level', 'warn', 'section', 'restock',
        'text', 'المخزون هيخلص خلال ' || b.cover || ' يوم، محتاج توريد') end,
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
