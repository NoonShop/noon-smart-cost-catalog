-- =====================================================================
-- Noon Smart Cost Catalog — 0047: commerce tools (2026-12-08)
--
-- All numbers use the site's own pricing formula (0025: the manager's calculator — contract commission, FBN,
-- ads, storage, off-platform, returns allowance, VAT only where it applies), so they match the product page.
--   * campaign_check(rows)         «فحص أسعار الحملات»: SKU + the price Noon asks → profit, margin, verdict.
--   * liquidation_list()           «قايمة التصفية»: stagnant products with Noon stock, by locked value, with the
--                                  break-even price, a clearance price and a suggested action.
--   * new_products_followup(days)  «المنتجات الجديدة»: sent to Noon, nothing sold for N days, likely reason.
--   * product_profit(days)         «الربح الحقيقي»: Noon's shipped units and revenue × the formula's profit per sale.
--   * returns_report(days)         «المرتجعات»: delivered / failed delivery (undeliverable) / cancelled per product.
--                                  (Noon's order report has no customer returns after delivery, so those aren't in.)
--   * cost_alerts(days)            «زيادة التكلفة»: cost went up in Odoo and the Noon price now misses the target.
--   * product_expiry + functions   «الصلاحية»: Odoo keeps no expiry dates (checked 2026-12-08: no lots), so the team
--                                  records them here by hand or from Excel.
-- =====================================================================

-- ---------- helpers: the formula at a price, the break-even price ----------
create or replace function app_private.price_at(p_product_id bigint, p_price float8, p_target float8 default null)
returns app_private.price_result language plpgsql stable security definer set search_path = public, app_private as $$
declare j jsonb;
begin
  j := app_private.product_pricing_inputs(p_product_id);
  if j is null or j->>'cost' is null or p_price is null or p_price <= 0 then return null; end if;
  return app_private.price_eval(p_price, app_private.price_params_of(j, p_target));
end $$;
revoke all on function app_private.price_at(bigint, float8, float8) from public, anon, authenticated;

-- lowest customer price reaching p_target % (0 = no loss), and the same ending in .45 / .95
create or replace function app_private.price_for(p_product_id bigint, p_target float8)
returns table (price float8, display float8) language plpgsql stable security definer set search_path = public, app_private as $$
declare j jsonb; p app_private.price_params; v float8;
begin
  j := app_private.product_pricing_inputs(p_product_id);
  if j is null or j->>'cost' is null then return; end if;
  p := app_private.price_params_of(j, p_target);
  v := app_private.price_solve(p);
  return query select v, app_private.price_display(v, p);
end $$;
revoke all on function app_private.price_for(bigint, float8) from public, anon, authenticated;

-- ---------- فحص أسعار الحملات ----------
-- p_rows: [{sku, price}] — price is the customer price Noon asks for (incl. VAT where it applies)
create or replace function public.campaign_check(p_rows jsonb)
returns table (line int, sku text, product_id bigint, product_name text, cost numeric, current_price numeric, margin_now numeric,
               campaign_price numeric, profit numeric, margin numeric, breakeven numeric, target_price numeric,
               verdict text, note text)
language plpgsql stable security definer set search_path = public, app_private as $$
declare v_target float8;
begin
  if not app_private.is_active_member() then raise exception 'غير مصرح' using errcode = '42501'; end if;
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' then raise exception 'القايمة فاضية' using errcode = '22023'; end if;
  if jsonb_array_length(p_rows) > 2000 then raise exception 'أقصى عدد 2000 منتج في المرة' using errcode = '22023'; end if;
  select target_pct into v_target from public.pricing_settings where id = 1;
  return query
  with r as (
    select ord::int as line, btrim(x->>'sku') as sku, nullif(regexp_replace(coalesce(x->>'price', ''), '[^0-9.]', '', 'g'), '')::numeric as price
      from jsonb_array_elements(p_rows) with ordinality as e(x, ord)
  ),
  m as (
    select r.*, p.id as pid, p.product_name as pname, p.final_cost, pp.current_price as cur, pp.margin_now as mnow
      from r
      left join lateral (select pr.* from public.products pr
                          where upper(pr.sku) = upper(r.sku) or upper(btrim(pr.partner_sku)) = upper(r.sku)
                          order by (upper(pr.sku) = upper(r.sku)) desc limit 1) p on true
      left join public.product_prices pp on pp.product_id = p.id
  ),
  c as (
    select m.*, case when m.pid is not null and m.final_cost is not null and m.price > 0 then app_private.price_at(m.pid, m.price::float8) end as ev,
           case when m.pid is not null and m.final_cost is not null then (select f.price from app_private.price_for(m.pid, 0) f) end as be,
           case when m.pid is not null and m.final_cost is not null then (select f.display from app_private.price_for(m.pid, null) f) end as tp
      from m
  )
  select c.line, c.sku, c.pid, c.pname, round(c.final_cost, 2), c.cur, round(c.mnow * 100, 1), c.price,
         round((c.ev).profit::numeric, 2), round(((c.ev).margin * 100)::numeric, 1), round(c.be::numeric, 2), round(c.tp::numeric, 2),
         case when c.sku is null or c.sku = '' then 'bad_line'
              when c.pid is null then 'no_product'
              when c.final_cost is null then 'no_cost'
              when c.price is null or c.price <= 0 then 'bad_price'
              when (c.ev).profit < 0 then 'loss'
              when (c.ev).margin * 100 < v_target then 'low'
              else 'ok' end,
         case when c.pid is null then 'الـ SKU مش في الكتالوج'
              when c.final_cost is null then 'المنتج من غير تكلفة'
              when c.price is null or c.price <= 0 then 'السعر مش رقم'
              when (c.ev).profit < 0 then 'هتخسر ' || round(-(c.ev).profit::numeric, 2) || ' ريال في كل قطعة'
              when (c.ev).margin * 100 < v_target then 'مكسب أقل من الهدف (' || v_target || '%)'
              else 'تمام' end
    from c order by c.line;
end $$;
revoke all on function public.campaign_check(jsonb) from public, anon;
grant execute on function public.campaign_check(jsonb) to authenticated;

-- ---------- قايمة التصفية ----------
create or replace function public.liquidation_list()
returns table (product_id bigint, sku text, product_name text, category text, live boolean, stag_status text, stag_label text,
               stock integer, final_cost numeric, locked_value numeric, units_30 integer, days_no_sale integer, days_since_in integer,
               current_price numeric, margin_now numeric, profit_now numeric, breakeven numeric, clearance_price numeric,
               clearance_margin numeric, action text, action_code text)
language plpgsql stable security definer set search_path = public, app_private as $$
begin
  if not app_private.is_active_member() then raise exception 'غير مصرح' using errcode = '42501'; end if;
  return query
  with b as (
    select p.id, p.sku, p.product_name, p.category, ls.live, m.stag_status, m.stock_qty, p.final_cost, m.units_30, m.days_no_sale,
           m.days_since_in, pp.current_price, pp.margin_now, pp.profit_now
      from public.product_movement m
      join public.products p on p.id = m.product_id
      left join public.product_prices pp on pp.product_id = p.id
      left join public.noon_listing_status ls on upper(ls.sku) = upper(p.sku)
     where m.stag_status in ('high', 'medium') and coalesce(m.stock_qty, 0) > 0
  ),
  x as (
    select b.*,
           case when b.final_cost is not null then (select f.display from app_private.price_for(b.id, 0) f) end as be,
           case when b.final_cost is not null then (select f.display from app_private.price_for(b.id, 5) f) end as clr
      from b
  )
  select x.id, x.sku, x.product_name, x.category, x.live, x.stag_status, app_private.movement_label('stag', x.stag_status),
         x.stock_qty, round(x.final_cost, 2), round(x.stock_qty * x.final_cost, 2), x.units_30, x.days_no_sale, x.days_since_in,
         x.current_price, round(x.margin_now * 100, 1), round(x.profit_now, 2), round(x.be::numeric, 2), round(x.clr::numeric, 2),
         case when x.clr is not null then round(((app_private.price_at(x.id, x.clr)).margin * 100)::numeric, 1) end,
         case when x.live is false then 'المنتج مش Live على نون: صلّح الليستنج الأول'
              when x.final_cost is null then 'المنتج من غير تكلفة: كمّل التكلفة عشان نحسب سعر التصفية'
              when x.margin_now < 0 then 'بيخسر بالسعر الحالي: اسحبه من نون أو بيعه بسعر التعادل ' || round(x.be::numeric, 2)
              when x.current_price > x.clr * 1.03 then 'خصم: نزّل السعر لـ ' || round(x.clr::numeric, 2) || ' (مكسب 5%) ومعاه إعلان'
              else 'السعر قريب من التعادل: إعلان أو عرض كمية (2 بسعر أقل)' end,
         case when x.live is false then 'fix' when x.final_cost is null then 'cost' when x.margin_now < 0 then 'pull'
              when x.current_price > x.clr * 1.03 then 'discount' else 'ads' end
    from x
   order by x.stock_qty * coalesce(x.final_cost, 0) desc;
end $$;
revoke all on function public.liquidation_list() from public, anon;
grant execute on function public.liquidation_list() to authenticated;

-- ---------- المنتجات الجديدة اللي ماباعتش ----------
create or replace function public.new_products_followup(p_days int default 14)
returns table (product_id bigint, sku text, product_name text, category text, first_in_day date, days_since_in integer,
               stock integer, live boolean, issues text, buy_box_pct numeric, visitors_30 integer, current_price numeric,
               display_price numeric, margin_now numeric, reason text, reason_code text)
language plpgsql stable security definer set search_path = public, app_private as $$
begin
  if not app_private.is_active_member() then raise exception 'غير مصرح' using errcode = '42501'; end if;
  return query
  with first_in as (
    select btrim(t.barcode) as bc, min(t.done_at)::date as d from public.odoo_noon_transfers t where t.direction = 'in' group by 1
  ),
  b as (
    select p.id, p.sku, p.product_name, p.category, f.d, (current_date - f.d)::int as age, m.stock_qty, ls.live,
           nullif(btrim(coalesce(ls.issues::text, '')), '') as issues, st.buy_box_pct, st.visitors_30, pp.current_price,
           pp.display_price, pp.margin_now, coalesce(s.units_730, 0) as u730
      from public.products p
      join first_in f on f.bc = btrim(p.barcode)
      join public.product_movement m on m.product_id = p.id
      left join public.product_supply_stats s on s.product_id = p.id
      left join public.noon_product_stats_cache st on st.k = upper(p.sku)
      left join public.product_prices pp on pp.product_id = p.id
      left join public.noon_listing_status ls on upper(ls.sku) = upper(p.sku)
     where coalesce(s.units_730, 0) = 0 and coalesce(m.stock_qty, 0) > 0
       and f.d <= current_date - greatest(1, coalesce(p_days, 14))
  )
  select b.id, b.sku, b.product_name, b.category, b.d, b.age, b.stock_qty, b.live, b.issues, b.buy_box_pct, b.visitors_30,
         b.current_price, b.display_price, round(b.margin_now * 100, 1),
         case when b.live is false then 'مش Live على نون' || coalesce(': ' || left(b.issues, 120), '')
              when b.buy_box_pct is not null and b.buy_box_pct < 50 then 'مش كسبان الـ Buy Box (' || round(b.buy_box_pct) || '%)'
              when b.display_price is not null and b.current_price > b.display_price * 1.15 then 'السعر أعلى من المقترح بأكتر من 15% (' || b.display_price || ')'
              when coalesce(b.visitors_30, 0) = 0 then 'مفيش زيارات: محتاج إعلان أو تحسين العنوان والصور'
              else 'فيه زيارات ومفيش بيع: راجع الصور والسعر والوصف' end,
         case when b.live is false then 'not_live' when b.buy_box_pct is not null and b.buy_box_pct < 50 then 'buy_box'
              when b.display_price is not null and b.current_price > b.display_price * 1.15 then 'price'
              when coalesce(b.visitors_30, 0) = 0 then 'no_visits' else 'no_conversion' end
    from b order by b.age desc;
end $$;
revoke all on function public.new_products_followup(int) from public, anon;
grant execute on function public.new_products_followup(int) to authenticated;

-- ---------- الربح الحقيقي ----------
-- per product over the last p_days days of Noon's daily sales report: shipped units, revenue, average price,
-- the formula's profit per sale at that average price, × units
create or replace function public.product_profit(p_days int default 30)
returns table (product_id bigint, sku text, product_name text, category text, units integer, cancelled integer, revenue numeric,
               avg_price numeric, final_cost numeric, profit_per_unit numeric, profit numeric, margin numeric, current_price numeric,
               margin_now numeric)
language plpgsql stable security definer set search_path = public, app_private as $$
declare v_last date;
begin
  if not app_private.is_active_member() then raise exception 'غير مصرح' using errcode = '42501'; end if;
  select max(day) into v_last from public.noon_daily_sales;
  return query
  with s as (
    select upper(x.sku) as k, sum(x.shipped_units)::int as u, sum(x.cancelled_units)::int as c, sum(x.revenue_shipped) as rev
      from public.noon_daily_sales x
     where x.day > v_last - greatest(1, least(coalesce(p_days, 30), 180))
     group by 1 having sum(x.shipped_units) > 0
  ),
  b as (
    select p.id, p.sku, p.product_name, p.category, s.u, s.c, s.rev, s.rev / s.u as avgp, p.final_cost, pp.current_price, pp.margin_now
      from s join public.products p on upper(p.sku) = s.k
      left join public.product_prices pp on pp.product_id = p.id
  ),
  e as (select b.*, case when b.final_cost is not null then app_private.price_at(b.id, b.avgp::float8) end as ev from b)
  select e.id, e.sku, e.product_name, e.category, e.u, e.c, round(e.rev, 2), round(e.avgp, 2), round(e.final_cost, 2),
         round((e.ev).profit::numeric, 2), round(((e.ev).profit * e.u)::numeric, 2), round(((e.ev).margin * 100)::numeric, 1),
         e.current_price, round(e.margin_now * 100, 1)
    from e order by (e.ev).profit * e.u desc nulls last;
end $$;
revoke all on function public.product_profit(int) from public, anon;
grant execute on function public.product_profit(int) to authenticated;

-- ---------- المرتجعات (فشل التوصيل) والإلغاء ----------
create or replace function public.returns_report(p_days int default 90)
returns table (product_id bigint, sku text, product_name text, category text, delivered integer, undeliverable integer,
               cancelled integer, return_rate numeric, cancel_rate numeric, unusual boolean, store_rate numeric)
language plpgsql stable security definer set search_path = public, app_private as $$
begin
  if not app_private.is_active_member() then raise exception 'غير مصرح' using errcode = '42501'; end if;
  return query
  with r as (
    select coalesce(pk.k, mp.site_k, upper(oo.sku)) as k,
           count(*) filter (where oo.item_status in ('delivered', 'shipped', 'exported'))::int as d,
           count(*) filter (where oo.item_status = 'undeliverable')::int as u,
           count(*) filter (where oo.item_status = 'cancelled')::int as c
      from public.noon_orders oo
      left join (select distinct upper(pr.sku) as k from public.products pr) pk on pk.k = upper(oo.sku)
      left join app_private.order_sku_map mp on mp.noon_k = regexp_replace(upper(oo.sku), '-[0-9]+$', '')
     where oo.order_placed_at > now() - make_interval(days => greatest(7, least(coalesce(p_days, 90), 730)))
     group by 1
  ),
  avg_r as (select sum(r.u)::numeric / nullif(sum(r.d + r.u), 0) as a from r)
  select p.id, p.sku, p.product_name, p.category, r.d, r.u, r.c,
         round(r.u * 100.0 / nullif(r.d + r.u, 0), 1), round(r.c * 100.0 / nullif(r.d + r.u + r.c, 0), 1),
         r.u >= 3 and r.u::numeric / nullif(r.d + r.u, 0) > greatest(2 * coalesce(avg_r.a, 0), 0.05),
         round(avg_r.a * 100, 1)
    from r join public.products p on upper(p.sku) = r.k cross join avg_r
   where r.u > 0 or r.c > 0
   order by r.u desc, r.c desc;
end $$;
revoke all on function public.returns_report(int) from public, anon;
grant execute on function public.returns_report(int) to authenticated;

-- ---------- زيادة التكلفة ومحتاج تسعير جديد ----------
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

-- ---------- الصلاحية (يدوي / من إكسل) ----------
create table public.product_expiry (
  id          bigint generated always as identity primary key,
  product_id  bigint not null references public.products (id) on delete cascade,
  expiry_date date not null,
  qty         integer check (qty is null or qty >= 0),
  location    text not null default 'noon' check (location in ('noon', 'showroom', 'other')),
  note        text check (length(note) <= 300),
  created_by  uuid references public.profiles (id),
  created_at  timestamptz not null default now()
);
create index product_expiry_date_idx on public.product_expiry (expiry_date);
alter table public.product_expiry enable row level security;
revoke all on public.product_expiry from anon, authenticated;
grant select on public.product_expiry to authenticated;
create policy members_read on public.product_expiry for select to authenticated using ((select app_private.is_active_member()));

-- p_rows: [{sku, expiry_date (YYYY-MM-DD), qty, location, note}] → added; returns {added, missing: [sku…]}
create or replace function public.add_product_expiry(p_rows jsonb)
returns jsonb language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid; v_added int; v_missing jsonb;
begin
  v_me := app_private.require_role(array['admin', 'editor']::public.app_role[]);
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) = 0 then raise exception 'مفيش صفوف' using errcode = '22023'; end if;
  if jsonb_array_length(p_rows) > 3000 then raise exception 'أقصى عدد 3000 صف في المرة' using errcode = '22023'; end if;
  if exists (select 1 from jsonb_array_elements(p_rows) x
              where coalesce(x->>'expiry_date', '') !~ '^\d{4}-\d{2}-\d{2}$'
                 or coalesce(x->>'location', 'noon') not in ('noon', 'showroom', 'other')
                 or (nullif(x->>'qty', '') is not null and (x->>'qty') !~ '^\d+$')) then
    raise exception 'في صف تاريخه أو كميته أو مكانه مش مظبوط (التاريخ YYYY-MM-DD)' using errcode = '22023';
  end if;
  with r as (select x, p.id as pid from jsonb_array_elements(p_rows) x
               left join lateral (select id from public.products pr where upper(pr.sku) = upper(btrim(x->>'sku'))
                                     or btrim(pr.barcode) = btrim(x->>'sku') limit 1) p on true),
  ins as (insert into public.product_expiry (product_id, expiry_date, qty, location, note, created_by)
          select pid, (x->>'expiry_date')::date, nullif(x->>'qty', '')::int, coalesce(nullif(x->>'location', ''), 'noon'),
                 nullif(btrim(coalesce(x->>'note', '')), ''), v_me
            from r where pid is not null returning 1)
  select (select count(*) from ins), coalesce((select jsonb_agg(distinct btrim(x->>'sku')) from r where pid is null), '[]')
    into v_added, v_missing;
  return jsonb_build_object('added', v_added, 'missing', v_missing);
end $$;
revoke all on function public.add_product_expiry(jsonb) from public, anon;
grant execute on function public.add_product_expiry(jsonb) to authenticated;

create or replace function public.delete_product_expiry(p_id bigint)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
begin
  perform app_private.require_role(array['admin', 'editor']::public.app_role[]);
  delete from public.product_expiry where id = p_id;
  if not found then raise exception 'الصف مش موجود' using errcode = 'P0002'; end if;
end $$;
revoke all on function public.delete_product_expiry(bigint) from public, anon;
grant execute on function public.delete_product_expiry(bigint) to authenticated;

create or replace function public.expiry_list(p_days int default 3650)
returns table (id bigint, product_id bigint, sku text, product_name text, expiry_date date, days_left integer, qty integer,
               location text, note text, final_cost numeric, value numeric, noon_stock integer, created_at timestamptz, created_by_name text)
language plpgsql stable security definer set search_path = public, app_private as $$
begin
  if not app_private.is_active_member() then raise exception 'غير مصرح' using errcode = '42501'; end if;
  return query
  select e.id, p.id, p.sku, p.product_name, e.expiry_date, (e.expiry_date - current_date)::int, e.qty, e.location, e.note,
         round(p.final_cost, 2), round(coalesce(e.qty, 0) * coalesce(p.final_cost, 0), 2), m.stock_qty, e.created_at, pr.full_name
    from public.product_expiry e join public.products p on p.id = e.product_id
    left join public.product_movement m on m.product_id = p.id
    left join public.profiles pr on pr.id = e.created_by
   where e.expiry_date <= current_date + greatest(0, coalesce(p_days, 3650))
   order by e.expiry_date, p.sku;
end $$;
revoke all on function public.expiry_list(int) from public, anon;
grant execute on function public.expiry_list(int) to authenticated;
