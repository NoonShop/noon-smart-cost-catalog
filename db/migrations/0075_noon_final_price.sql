-- =====================================================================
-- Noon Smart Cost Catalog — 0075: «سعر Noon» = the price the customer sees on noon.com (2026-12-17)
--
-- The owner (17 Dec): the site's current price must be Noon's «السعر النهائي» — what the customer pays after ANY sale,
-- campaign, discount or promotion, Noon-funded ones included — and profit/loss is worked out on it. The base price
-- may show beside it.
-- Found: the Pricing API (0070) returns only the price the seller set (e.g. 30), not a Noon-funded promotion; the
-- Offer API (read for every product by the listing step) returns the storefront price (23 for ZA1D04642AC6A9BA5A81EZ-1,
-- matching the panel's «السعر النهائي»). 149 products differed on 16 Dec.
--   · products.noon_base_price: the Pricing API's price (the seller's own), and when it last changed;
--   · products.noon_price («سعر Noon») = the Offer API's price when it was read after the base price last changed
--     (and within 30 hours), otherwise the base price — settled whenever either is read; history + pricing as before;
--   · noon_price_basis 'final' = from the storefront price.
-- The catch-up syncs (12:00, 21:00) read the storefront prices too (workflow change), so a promotion shows the same day.
-- =====================================================================

alter table public.products add column if not exists noon_base_price numeric(14,2);
alter table public.products add column if not exists noon_base_changed_at timestamptz;
alter table public.products drop constraint if exists products_noon_price_basis_check;
alter table public.products add constraint products_noon_price_basis_check check (noon_price_basis in ('live', 'sale', 'final'));

-- one product: pick the price the customer sees and record it (true when «سعر Noon» changed)
create or replace function app_private.settle_noon_price(p_id bigint)
returns boolean language plpgsql security definer set search_path = public, app_private as $$
declare v_base numeric; v_base_at timestamptz; v_offer numeric; v_offer_at timestamptz; v_price numeric; v_basis text; v_changed boolean;
begin
  select p.noon_base_price, p.noon_base_changed_at, l.price, l.checked_at
    into v_base, v_base_at, v_offer, v_offer_at
    from public.products p
    left join public.noon_listing_status l on upper(btrim(l.partner_sku)) = upper(btrim(p.partner_sku)) and l.error is null
   where p.id = p_id;
  if v_offer > 0 and v_offer_at > now() - interval '30 hours' and (v_base_at is null or v_offer_at >= v_base_at) then
    v_price := v_offer; v_basis := 'final';
  elsif v_base > 0 then
    v_price := v_base; v_basis := 'live';
  else
    return false;                                   -- nothing read from Noon: the catalog report's price stays
  end if;
  v_changed := app_private.record_noon_price(p_id, round(v_price, 2), 'api', null, null);
  if v_changed then perform app_private.refresh_product_price(p_id); end if;
  update public.products set noon_price_checked_at = now(), noon_price_basis = v_basis where id = p_id;
  return v_changed;
end $$;
revoke all on function app_private.settle_noon_price(bigint) from public, anon, authenticated;

create or replace function public.apply_noon_live_prices(p_run bigint, p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare r record; n_read int := 0; n_changed int := 0; n_same int := 0; n_bad int := 0; n_final int := 0;
begin
  perform app_private.require_system();
  insert into public.noon_live_prices as t (partner_sku, price, msrp, is_active, status, message, checked_at, run_id)
  select distinct on (upper(btrim(x->>'partner_sku'))) upper(btrim(x->>'partner_sku')),
         nullif(x->>'price', '')::numeric, nullif(x->>'msrp', '')::numeric, (x->>'is_active')::boolean,
         x->>'status', left(x->>'message', 300), now(), p_run
    from jsonb_array_elements(coalesce(p_rows, '[]')) x
   where coalesce(btrim(x->>'partner_sku'), '') <> ''
  on conflict (partner_sku) do update set price = excluded.price, msrp = excluded.msrp, is_active = excluded.is_active,
    status = excluded.status, message = excluded.message, checked_at = excluded.checked_at, run_id = excluded.run_id;

  for r in
    select p.id, l.price as live, p.noon_base_price as base
      from public.products p join public.noon_live_prices l on l.partner_sku = upper(btrim(p.partner_sku))
     where upper(btrim(p.partner_sku)) in (select upper(btrim(x->>'partner_sku')) from jsonb_array_elements(coalesce(p_rows, '[]')) x)
  loop
    if r.live is null or r.live <= 0 then n_bad := n_bad + 1; continue; end if;
    n_read := n_read + 1;
    if r.base is distinct from round(r.live, 2) then
      update public.products set noon_base_price = round(r.live, 2), noon_base_changed_at = clock_timestamp() where id = r.id;
    end if;
    if app_private.settle_noon_price(r.id) then n_changed := n_changed + 1; else n_same := n_same + 1; end if;
    if (select noon_price_basis from public.products where id = r.id) = 'final' then n_final := n_final + 1; end if;
  end loop;
  return jsonb_build_object('read', n_read, 'changed', n_changed, 'same', n_same, 'no_price', n_bad, 'promo_price', n_final,
                            'rows', jsonb_array_length(coalesce(p_rows, '[]')));
end $$;
revoke all on function public.apply_noon_live_prices(bigint, jsonb) from public, anon, authenticated;
grant execute on function public.apply_noon_live_prices(bigint, jsonb) to service_role;

-- every storefront price read (the listing step, the «تحديث من نون» button) settles that product
create or replace function app_private.noon_listing_settle()
returns trigger language plpgsql security definer set search_path = public, app_private as $$
declare v_id bigint;
begin
  if new.price is null or new.error is not null then return null; end if;
  if tg_op = 'UPDATE' and new.price is not distinct from old.price and new.checked_at is not distinct from old.checked_at then return null; end if;
  for v_id in select id from public.products where upper(btrim(partner_sku)) = upper(btrim(new.partner_sku)) loop
    perform app_private.settle_noon_price(v_id);
  end loop;
  return null;
end $$;
drop trigger if exists noon_listing_settle on public.noon_listing_status;
create trigger noon_listing_settle after insert or update on public.noon_listing_status
  for each row execute function app_private.noon_listing_settle();

-- the product page: the base price beside the final one
create or replace function public.product_noon_prices(p_sku text)
returns jsonb language sql stable security definer set search_path = public, app_private as $$
  select case when (select app_private.is_active_member()) then (
    select jsonb_build_object('final', p.noon_price, 'basis', p.noon_price_basis, 'base', p.noon_base_price,
                              'promo', p.noon_base_price is not null and p.noon_price < p.noon_base_price - 0.01)
      from public.products p where upper(p.sku) = upper(btrim(p_sku)) limit 1) end
$$;
revoke all on function public.product_noon_prices(text) from public, anon;
grant execute on function public.product_noon_prices(text) to authenticated;

-- today: take the base from what the Pricing API read last, then settle every product with a Noon price
update public.products p set noon_base_price = round(l.price, 2), noon_base_changed_at = null   -- when it last changed is not known
  from public.noon_live_prices l
 where l.partner_sku = upper(btrim(p.partner_sku)) and l.price > 0;
do $$ declare r record; n int := 0; begin
  for r in select id from public.products where noon_base_price is not null loop
    if app_private.settle_noon_price(r.id) then n := n + 1; end if;
  end loop;
  raise notice 'final prices: % products changed', n;
end $$;
