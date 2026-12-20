-- =====================================================================
-- Noon Smart Cost Catalog — 0088: «بيخسر» = a margin under 1 % (2026-12-20)
-- The owner: only products under 1 % margin at the current Noon price show as losing; from 1 % up a product shows as
-- fine. «Below the target (15 %)» is no longer flagged in the products check or the dashboard. The target still sets
-- the suggested prices. The 1 % line lives in app_private.loss_margin() (and LOSS_MARGIN in web/src/lib/pricing.js).
-- =====================================================================
create or replace function app_private.loss_margin()
returns numeric language sql immutable as $$ select 0.01::numeric $$;
grant execute on function app_private.loss_margin() to authenticated, service_role;

-- app_private.notify_business (from migrations/0051_notifications.sql)
create or replace function app_private.notify_business()
returns int language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_top int; v_min numeric; r record; u uuid; v_n int := 0; v_hours int; v_last timestamptz;
begin
  -- products that matter: the top sellers of the last 30 days
  create temp table if not exists _top_sellers (product_id bigint primary key, sku text, name text, units int, rnk int) on commit drop;
  truncate _top_sellers;
  insert into _top_sellers
  select p.id, p.sku, p.product_name, s.u, row_number() over (order by s.u desc)
    from (select sku, sum(shipped_units) u from public.noon_daily_sales where day > current_date - 31 group by sku having sum(shipped_units) > 0) s
    join public.products p on p.sku = s.sku
   order by s.u desc limit 500;

  -- stopped being live / rejected, with stock: a top seller, or the stock is worth enough
  select coalesce((params->>'top')::int, 50), coalesce((params->>'min_value')::numeric, 500) into v_top, v_min
    from public.notify_types where code = 'biz_not_live' and active;
  if found then
    for r in
      select p.id, p.sku, p.product_name, app_private.noon_issue_text(n.issues, n.content) why, n.net_stock,
             round(greatest(n.net_stock, 0) * coalesce(p.final_cost, 0)) val, t.rnk
        from public.noon_listing_status n join public.products p on upper(p.sku) = upper(n.sku)
        left join _top_sellers t on t.product_id = p.id
       where n.live = false and coalesce(n.net_stock, 0) > 0
         and (t.rnk <= v_top or greatest(n.net_stock, 0) * coalesce(p.final_cost, 0) >= v_min)
    loop
      for u in select * from app_private.notify_managers() loop
        perform app_private.notify_push(u, 'biz_not_live', 'notlive:' || r.id, format('%s مش Live وعليه %s قطعة', r.sku, r.net_stock),
          concat_ws(' — ', r.product_name, case when r.rnk is not null then format('رقم %s في المبيعات', r.rnk) end,
                    format('مخزون بـ %s ريال', r.val), r.why),
          'product/' || r.sku, jsonb_build_object('product', r.id));
      end loop;
      v_n := v_n + 1;
    end loop;
    -- back live: closed
    update public.notifications x set resolved_at = now()
      from public.products p join public.noon_listing_status n on upper(n.sku) = upper(p.sku)
     where x.resolved_at is null and x.code = 'biz_not_live' and (x.data->>'product')::bigint = p.id and (n.live or coalesce(n.net_stock, 0) <= 0);
  end if;

  -- a top seller lost the Buy Box (latest day in the last 3 days below 100%)
  select coalesce((params->>'top')::int, 50) into v_top from public.notify_types where code = 'biz_buybox' and active;
  if found then
    for r in
      select t.product_id id, t.sku, t.name, t.rnk, b.buy_box_pct, b.day
        from _top_sellers t
        join lateral (select s.buy_box_pct, s.day from public.noon_daily_sales s where s.sku = t.sku and s.buy_box_pct is not null
                       order by s.day desc limit 1) b on true
       where t.rnk <= v_top and b.buy_box_pct < 100 and b.day >= current_date - 3
    loop
      for u in select * from app_private.notify_managers() loop
        perform app_private.notify_push(u, 'biz_buybox', 'buybox:' || r.id, format('%s خسر الـ Buy Box (%s%%)', r.sku, round(r.buy_box_pct)),
          format('%s — رقم %s في المبيعات', r.name, r.rnk), 'product/' || r.sku, jsonb_build_object('product', r.id));
      end loop;
    end loop;
    update public.notifications x set resolved_at = now()
     where x.resolved_at is null and x.code = 'biz_buybox'
       and coalesce((select s.buy_box_pct from public.noon_daily_sales s join public.products p on p.sku = s.sku
                      where p.id = (x.data->>'product')::bigint and s.buy_box_pct is not null order by s.day desc limit 1), 100) >= 100;
  end if;

  -- a top seller is losing money at its Noon price
  select coalesce((params->>'top')::int, 50) into v_top from public.notify_types where code = 'biz_losing' and active;
  if found then
    for r in
      select t.product_id id, t.sku, t.name, t.rnk, pp.profit_now, pp.current_price
        from _top_sellers t join public.product_prices pp on pp.product_id = t.product_id
       where t.rnk <= v_top and pp.margin_now < app_private.loss_margin()
    loop
      for u in select * from app_private.notify_managers() loop
        perform app_private.notify_push(u, 'biz_losing', 'losing:' || r.id, format('%s بيخسر %s ريال في القطعة', r.sku, round(abs(r.profit_now), 2)),
          format('%s — رقم %s في المبيعات، السعر %s', r.name, r.rnk, r.current_price), 'product/' || r.sku, jsonb_build_object('product', r.id));
      end loop;
    end loop;
    update public.notifications x set resolved_at = now()
     where x.resolved_at is null and x.code = 'biz_losing'
       and coalesce((select pp.profit_now from public.product_prices pp where pp.product_id = (x.data->>'product')::bigint), 0) >= 0;
  end if;

  -- the Noon sync or the Odoo read has not succeeded for a while, or the last one failed
  select coalesce((params->>'hours')::int, 30) into v_hours from public.notify_types where code = 'sync_failed' and active;
  if found then
    select max(finished_at) into v_last from public.noon_sync_runs where status = 'completed';
    if v_last is null or v_last < now() - make_interval(hours => v_hours) then
      for u in select * from app_private.notify_managers() loop
        perform app_private.notify_push(u, 'sync_failed', 'sync:noon', 'مزامنة نون وقفت',
          format('آخر مزامنة ناجحة: %s', coalesce(to_char(v_last at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI'), 'مفيش')), 'reports', '{}');
      end loop;
    else
      perform app_private.notify_resolve('sync:noon');
    end if;
    select max(finished_at) into v_last from public.cost_runs where status = 'completed';
    if v_last is null or v_last < now() - make_interval(hours => v_hours) then
      for u in select * from app_private.notify_managers() loop
        perform app_private.notify_push(u, 'sync_failed', 'sync:odoo', 'قراية Odoo وقفت',
          format('آخر قراية ناجحة: %s', coalesce(to_char(v_last at time zone 'Africa/Cairo', 'YYYY-MM-DD HH24:MI'), 'مفيش')), 'reports', '{}');
      end loop;
    else
      perform app_private.notify_resolve('sync:odoo');
    end if;
  end if;
  return v_n;
end $$;

-- app_private.team_auto_create (from migrations/0050_team_sections.sql)
create or replace function app_private.team_auto_create()
returns int language plpgsql volatile security definer set search_path = public, app_private as $$
declare s public.team_sections; r record; v_batch bigint; v_id bigint; v_n int := 0; v_ids bigint[] := '{}';
begin
  for s in select * from public.team_sections where active and auto_create and code is not null loop
    v_batch := null;
    for r in
      select x.pid, x.reason, x.target from (
        select p.id pid, app_private.noon_issue_text(n.issues, n.content) reason, '{}'::jsonb target
          from public.noon_listing_status n join public.products p on upper(p.sku) = upper(n.sku)
         where s.code = 'rejection' and n.live = false and coalesce(n.net_stock, 0) > 0
           and app_private.noon_issue_text(n.issues, n.content) is not null
        union all
        select p.id, (select string_agg(e, ' | ') from jsonb_array_elements_text(n.content->'problems') e
                       where (e like 'صورة%') = (s.code = 'images')), '{}'
          from public.noon_listing_status n join public.products p on upper(p.sku) = upper(n.sku)
         where s.code in ('content', 'images') and n.live = false and jsonb_typeof(n.content->'problems') = 'array'
           and exists (select 1 from jsonb_array_elements_text(n.content->'problems') e
                        where (e like 'صورة%') = (s.code = 'images') and e not like 'تعذر%')
        union all
        select pp.product_id, format('بيخسر %s ريال في القطعة على سعر %s', round(abs(pp.profit_now), 2), pp.current_price),
               jsonb_build_object('price', pp.display_price)
          from public.product_prices pp join public.products p on p.id = pp.product_id
          join public.noon_offers o on o.sku = p.sku and o.listed and coalesce(o.is_active, true)
         where s.code = 'price' and pp.margin_now < app_private.loss_margin()
        union all
        select p.id, format('الـ Buy Box %s%%', round(bb.buy_box_pct)), '{}'
          from public.products p join public.noon_offers o on o.sku = p.sku and o.listed
          join lateral (select x.buy_box_pct, x.day from public.noon_daily_sales x where x.sku = p.sku and x.buy_box_pct is not null
                         order by x.day desc limit 1) bb on true
         where s.code = 'buybox' and bb.buy_box_pct < 100 and bb.day >= current_date - 3
        union all
        select p.id, 'من غير تكلفة', '{}'
          from public.products p join public.noon_offers o on o.sku = p.sku and o.listed
         where s.code = 'cost' and p.final_cost is null
      ) x
      where not exists (select 1 from public.team_work_items w where w.section_id = s.id and w.product_id = x.pid
                          and w.status not in ('confirmed', 'closed'))
      limit 200
    loop
      if v_batch is null then
        insert into public.team_work_batches (section_id, note, source) values (s.id, 'اتعملت لوحدها من فحص الليل', 'auto')
        returning id into v_batch;
      end if;
      v_id := app_private.team_add_item(s.id, r.pid, r.reason, r.target, v_batch, null, null, false, null);
      if v_id is not null then v_n := v_n + 1; v_ids := v_ids || v_id; end if;
    end loop;
  end loop;
  return v_n;
end $$;

-- public.manager_overview (from migrations/0081_slow_pages.sql)
create or replace function public.manager_overview()
returns jsonb language plpgsql volatile security definer set search_path = public, app_private as $$
declare
  v_day date; v_stock_day date; j jsonb := '{}'; v_target numeric; v_restock jsonb; v_data_at timestamptz;
begin
  if not app_private.is_active_member() then raise exception 'غير مصرح' using errcode = '42501'; end if;
  select max(day) into v_day from public.noon_daily_sales;
  select max(day) into v_stock_day from public.noon_daily_stock;
  select target_pct into v_target from public.pricing_settings where id = 1;

  -- sales: the last day in Noon's report vs the 7 days before it
  j := j || jsonb_build_object('sales', (
    select jsonb_build_object('day', v_day,
             'units', coalesce(sum(gross_units) filter (where day = v_day), 0),
             'revenue', round(coalesce(sum(revenue_shipped) filter (where day = v_day), 0)),
             'avg_units_7', round(coalesce(sum(gross_units) filter (where day < v_day and day >= v_day - 7), 0) / 7.0, 1),
             'avg_revenue_7', round(coalesce(sum(revenue_shipped) filter (where day < v_day and day >= v_day - 7), 0) / 7.0),
             'units_30', coalesce(sum(gross_units) filter (where day > v_day - 30), 0),
             'revenue_30', round(coalesce(sum(revenue_shipped) filter (where day > v_day - 30), 0)))
      from public.noon_daily_sales where day > v_day - 30));

  -- Noon stock and its value at cost
  j := j || jsonb_build_object('stock', (
    select jsonb_build_object('day', v_stock_day, 'units', coalesce(sum(s.qty), 0),
             'value', round(coalesce(sum(s.qty * p.final_cost), 0)), 'no_cost', count(*) filter (where p.final_cost is null and s.qty > 0))
      from (select upper(sku) as k, sum(qty) as qty from public.noon_daily_stock where day = v_stock_day group by 1) s
      left join public.products p on upper(p.sku) = s.k));

  -- restock (the list takes a few seconds, so its counts are kept until the next daily refresh / settings change)
  select greatest((select max(computed_at) from public.product_movement), (select max(updated_at) from public.app_settings where key = 'restock'))
    into v_data_at;
  -- the restock list takes many seconds: the page reads the last counts kept (even from before the latest refresh) and
  -- the counts are recomputed by public.refresh_overview_cache() after the nightly jobs; computed here only if none kept
  select c.v || jsonb_build_object('at', c.at, 'stale', c.at < coalesce(v_data_at, '-infinity'))
    into v_restock from app_private.overview_cache c where c.k = 'restock';
  if v_restock is null then
    v_restock := app_private.overview_restock();
  end if;
  j := j || jsonb_build_object('restock', v_restock);

  -- problems worth a look today
  j := j || jsonb_build_object('issues', jsonb_build_object(
    'not_live', (select count(*) from public.product_movement m join public.products p on p.id = m.product_id
                   join public.noon_listing_status ls on upper(ls.sku) = upper(p.sku)
                  where ls.live is false and coalesce(m.stock_qty, 0) > 0),
    'buy_box_lost', (select count(*) from public.noon_product_stats_cache c where c.units_30 > 0 and c.buy_box_pct is not null and c.buy_box_pct < 100),
    'losing', (select count(*) from public.product_prices pp join public.product_movement m on m.product_id = pp.product_id
                where pp.margin_now < app_private.loss_margin() and coalesce(m.stock_qty, 0) > 0),
    'below_target', (select count(*) from public.product_prices pp join public.product_movement m on m.product_id = pp.product_id
                      where false and coalesce(m.stock_qty, 0) > 0),
    'cost_up', (select count(*) from public.cost_alerts(90)),
    'expired', (select count(*) from public.product_expiry where expiry_date < current_date),
    'expiring_30', (select count(*) from public.product_expiry where expiry_date between current_date and current_date + 30),
    'stagnant', (select count(*) from public.product_movement where stag_status in ('high', 'medium') and coalesce(stock_qty, 0) > 0),
    'stagnant_value', (select round(coalesce(sum(m.stock_qty * p.final_cost), 0)) from public.product_movement m join public.products p on p.id = m.product_id
                        where m.stag_status in ('high', 'medium') and coalesce(m.stock_qty, 0) > 0),
    'stopped', (select count(*) from public.product_movement where growth_status = 'stopped'),
    'no_cost', (select count(*) from public.products where final_cost is null)));

  -- biggest movers (last 30 days vs the 30 before, products selling 10+ a month)
  j := j || jsonb_build_object('movers', jsonb_build_object(
    'up', coalesce((select jsonb_agg(x) from (select p.sku, p.product_name, m.units_30, m.units_prev_30, m.growth_pct
                                                 from public.product_movement m join public.products p on p.id = m.product_id
                                                where greatest(m.units_30, m.units_prev_30) >= 10 and m.growth_pct > 0
                                                order by m.units_30 - m.units_prev_30 desc limit 5) x), '[]'),
    'down', coalesce((select jsonb_agg(x) from (select p.sku, p.product_name, m.units_30, m.units_prev_30, m.growth_pct
                                                   from public.product_movement m join public.products p on p.id = m.product_id
                                                  where greatest(m.units_30, m.units_prev_30) >= 10 and m.growth_pct < 0
                                                  order by m.units_30 - m.units_prev_30 limit 5) x), '[]')));
  return j;
end $$;

-- public.nav_counts (from migrations/0077_monitor_alerts.sql)
create or replace function public.nav_counts()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare me uuid := auth.uid(); v_scope bigint[];
begin
  if not app_private.is_active_member() then raise exception 'غير مصرح' using errcode = '42501'; end if;
  v_scope := app_private.monitor_scope(me);
  return jsonb_build_object(
    'catalog', (select count(*) from public.products),
    'noon_at', (select max(finished_at) from public.noon_sync_runs where status = 'completed'),
    'losing', (select count(*) from public.product_prices pp join public.product_movement m on m.product_id = pp.product_id
                where pp.margin_now < app_private.loss_margin() and coalesce(m.stock_qty, 0) > 0),
    'review', (select count(*) from public.products where public.is_review_status(match_status)),
    'offers_losing', (select count(*) from public.running_offers() o where o.status = 'running' and o.margin < app_private.loss_margin() * 100),
    'team', (select count(*) from public.team_tasks t where t.to_user = me and t.status <> 'done')
          + (select count(*) from public.team_work_items w where w.assignee = me
               and w.status not in ('confirmed', 'closed')),
    'monitor_alerts', case when app_private.team_can(me, 'monitor_alerts') then
                        (select count(*) from monitor.alerts a where a.status = 'open'
                            and (v_scope is null or a.employee_id = any (v_scope))) else 0 end);
end $$;

-- public.products_check (from migrations/0058_check_stock_days.sql)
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
           count(*) filter (where f.day > v_day - 30 and coalesce(f.qty, 1) > 0) in30,
           count(*) filter (where f.day > v_day - 30 and f.qty is not null) known30,
           sum(f.units) filter (where f.day > v_day - 30 and coalesce(f.qty, 1) > 0) u30_in,
           sum(f.units) filter (where f.day <= v_day - 30 and f.day > v_day - 60) up30,
           sum(f.visitors) filter (where f.day > v_day - 30) vis30,
           sum(f.visitors) filter (where f.day <= v_day - 30 and f.day > v_day - 60) visp30,
           avg(f.bb) filter (where f.day > v_day - 30 and f.visitors > 0) bb30,
           sum(f.units) filter (where f.day >= mv.last_in_day) u_since,
           count(*) filter (where f.day >= mv.last_in_day and coalesce(f.qty, 1) > 0) in_since,
           sum(f.units) filter (where f.day < mv.last_in_day and f.day >= mv.last_in_day - 30) u_before,
           count(*) filter (where f.day < mv.last_in_day and f.day >= mv.last_in_day - 30 and coalesce(f.qty, 1) > 0) in_before,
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
      case when b.margin_now < app_private.loss_margin() then jsonb_build_object('k', 'losing', 'level', 'bad', 'section', 'price',
        'text', 'بيخسر ' || to_char(abs(b.profit_now), 'FM999990.00') || ' ر.س في كل قطعة بسعر ' || to_char(b.current_price, 'FM999990.00')
                || coalesce('، أقل سعر مناسب ' || to_char(b.display_price, 'FM999990.00'), '')) end,
      case when false then jsonb_build_object('k', 'below_target', 'level', 'warn', 'section', 'price',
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
    'stock_from', (select min(s.day) from public.noon_daily_stock s where s.day > v_day - 90),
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

-- public.search_products (from migrations/0064_catalog_column_sort.sql)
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
            or (f.j->>'pricing' = 'below_target' and pp.margin_now >= app_private.loss_margin() and pp.margin_now < st.t - 0.00005)
            or (f.j->>'pricing' = 'loss' and pp.margin_now < app_private.loss_margin())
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
     -- a column header clicked in the catalog: '<column>:asc' / '<column>:desc' (empty values always last)
     case when split_part(p_sort, ':', 2) = 'asc' then (case split_part(p_sort, ':', 1)
          when 'unit_price' then x.unit_price when 'quantity' then x.quantity::numeric when 'discount' then x.discount_value
          when 'final_cost' then x.final_cost when 'noon_price' then coalesce(x.pp_now, x.noon_price) when 'price_base' then x.pp_base
          when 'profit' then x.pp_margin when 'units_30' then x.n_units_30::numeric when 'buy_box' then x.n_bb_pct
          when 'stock' then x.n_stock::numeric when 'growth' then x.mv_pct
          when 'stagnation' then (8 - x.mv_stag_rank)::numeric * 100000 + least(coalesce(x.mv_cover, 0), 99999)
          when 'cost_updated' then extract(epoch from x.cost_updated_at)::numeric
          when 'added' then extract(epoch from x.created_at)::numeric end) end asc nulls last,
     case when split_part(p_sort, ':', 2) = 'desc' then (case split_part(p_sort, ':', 1)
          when 'unit_price' then x.unit_price when 'quantity' then x.quantity::numeric when 'discount' then x.discount_value
          when 'final_cost' then x.final_cost when 'noon_price' then coalesce(x.pp_now, x.noon_price) when 'price_base' then x.pp_base
          when 'profit' then x.pp_margin when 'units_30' then x.n_units_30::numeric when 'buy_box' then x.n_bb_pct
          when 'stock' then x.n_stock::numeric when 'growth' then x.mv_pct
          when 'stagnation' then (8 - x.mv_stag_rank)::numeric * 100000 + least(coalesce(x.mv_cover, 0), 99999)
          when 'cost_updated' then extract(epoch from x.cost_updated_at)::numeric
          when 'added' then extract(epoch from x.created_at)::numeric end) end desc nulls last,
     case when split_part(p_sort, ':', 2) = 'asc' then (case split_part(p_sort, ':', 1)
          when 'sku' then x.sku when 'name' then x.product_name when 'status' then x.match_status::text
          when 'barcode' then x.barcode when 'discount_type' then x.discount_type::text when 'category' then x.category end) end asc nulls last,
     case when split_part(p_sort, ':', 2) = 'desc' then (case split_part(p_sort, ':', 1)
          when 'sku' then x.sku when 'name' then x.product_name when 'status' then x.match_status::text
          when 'barcode' then x.barcode when 'discount_type' then x.discount_type::text when 'category' then x.category end) end desc nulls last,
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

