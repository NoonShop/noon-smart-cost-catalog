-- =====================================================================
-- Noon Smart Cost Catalog — 0091: a rule for campaign prices (2026-12-21)
-- The owner sets the lowest he accepts in a campaign, and «فحص أسعار الحملات» judges each price by it:
--   min_margin   : lowest margin % at the campaign price (default 1, the «losing» line of 0088)
--   max_discount : most % off the current Noon price (empty = no limit)
-- Each product gets «أقل سعر مسموح» = the higher of the price giving min_margin and current × (1 − max_discount).
-- Verdicts: loss (margin under 1 %), below_rule (under the rule), ok. The 15 % target no longer judges campaigns.
-- Anyone checking may try other numbers for one check; saving the rule is for admins.
-- =====================================================================
insert into public.app_settings (key, value) values ('campaign_rule', '{"min_margin": 1, "max_discount": null}')
on conflict (key) do nothing;

create or replace function public.campaign_rule()
returns jsonb language sql stable security definer set search_path = public, app_private as $$
  select case when (select app_private.is_active_member())
              then coalesce((select value from public.app_settings where key = 'campaign_rule'), '{"min_margin": 1, "max_discount": null}') end
$$;
revoke all on function public.campaign_rule() from public, anon;
grant execute on function public.campaign_rule() to authenticated;

create or replace function public.set_campaign_rule(p_min_margin numeric, p_max_discount numeric)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare v_uid uuid := app_private.require_role(array['admin']::public.app_role[]);
begin
  if p_min_margin is null or p_min_margin < -50 or p_min_margin > 90 then
    raise exception 'أقل هامش لازم يكون رقم بين -50 و 90' using errcode = '22023';
  end if;
  if p_max_discount is not null and (p_max_discount <= 0 or p_max_discount >= 100) then
    raise exception 'أقصى خصم لازم يكون بين 0 و 100، أو فاضي' using errcode = '22023';
  end if;
  insert into public.app_settings (key, value) values ('campaign_rule', jsonb_build_object('min_margin', p_min_margin, 'max_discount', p_max_discount))
  on conflict (key) do update set value = excluded.value, updated_at = now();
  return public.campaign_rule();
end $$;
revoke all on function public.set_campaign_rule(numeric, numeric) from public, anon;
grant execute on function public.set_campaign_rule(numeric, numeric) to authenticated;

drop function if exists public.campaign_check(jsonb);
create or replace function public.campaign_check(p_rows jsonb, p_min_margin numeric default null, p_max_discount numeric default null)
returns table (line int, sku text, product_id bigint, product_name text, cost numeric, current_price numeric, margin_now numeric,
               campaign_price numeric, profit numeric, margin numeric, breakeven numeric, floor_price numeric, discount numeric,
               verdict text, note text, rule_min_margin numeric, rule_max_discount numeric)
language plpgsql stable security definer set search_path = public, app_private as $$
declare v_rule jsonb; v_min numeric; v_disc numeric; v_loss numeric := app_private.loss_margin() * 100;
begin
  if not app_private.is_active_member() then raise exception 'غير مصرح' using errcode = '42501'; end if;
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' then raise exception 'القايمة فاضية' using errcode = '22023'; end if;
  if jsonb_array_length(p_rows) > 2000 then raise exception 'أقصى عدد 2000 منتج في المرة' using errcode = '22023'; end if;
  v_rule := public.campaign_rule();
  v_min := coalesce(p_min_margin, (v_rule->>'min_margin')::numeric, 1);
  v_disc := case when p_min_margin is not null or p_max_discount is not null then p_max_discount
                 else nullif(v_rule->>'max_discount', '')::numeric end;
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
           case when m.pid is not null and m.final_cost is not null then (select f.price from app_private.price_for(m.pid, v_min::float8) f) end as by_margin
      from m
  ),
  d as (
    select c.*,
           round(greatest(c.by_margin::numeric, case when v_disc is not null and c.cur > 0 then c.cur * (1 - v_disc / 100) end)::numeric, 2) as floor_p,
           case when c.cur > 0 and c.price > 0 then round((1 - c.price / c.cur) * 100, 1) end as disc
      from c
  )
  select d.line, d.sku, d.pid, d.pname, round(d.final_cost, 2), d.cur, round(d.mnow * 100, 1), d.price,
         round((d.ev).profit::numeric, 2), round(((d.ev).margin * 100)::numeric, 1), round(d.be::numeric, 2), d.floor_p, d.disc,
         case when d.sku is null or d.sku = '' then 'bad_line'
              when d.pid is null then 'no_product'
              when d.final_cost is null then 'no_cost'
              when d.price is null or d.price <= 0 then 'bad_price'
              when (d.ev).margin * 100 < v_loss then 'loss'
              when (d.ev).margin * 100 < v_min - 0.05 or (v_disc is not null and d.disc > v_disc + 0.05) then 'below_rule'
              else 'ok' end,
         case when d.pid is null then 'الـ SKU مش في الكتالوج'
              when d.final_cost is null then 'المنتج من غير تكلفة'
              when d.price is null or d.price <= 0 then 'السعر مش رقم'
              when (d.ev).profit < 0 then 'هتخسر ' || round(-(d.ev).profit::numeric, 2) || ' ريال في كل قطعة'
              when (d.ev).margin * 100 < v_loss then 'هامش أقل من 1%'
              when (d.ev).margin * 100 < v_min - 0.05 then 'الهامش ' || round(((d.ev).margin * 100)::numeric, 1) || '% أقل من القاعدة (' || v_min || '%)، أقل سعر مسموح ' || coalesce(d.floor_p::text, 'مش ممكن بالقاعدة دي')
              when v_disc is not null and d.disc > v_disc + 0.05 then 'الخصم ' || d.disc || '% أكتر من القاعدة (' || v_disc || '%)، أقل سعر مسموح ' || coalesce(d.floor_p::text, 'مش ممكن بالقاعدة دي')
              else 'تمام حسب القاعدة' end,
         v_min, v_disc
    from d order by d.line;
end $$;
revoke all on function public.campaign_check(jsonb, numeric, numeric) from public, anon;
grant execute on function public.campaign_check(jsonb, numeric, numeric) to authenticated;
