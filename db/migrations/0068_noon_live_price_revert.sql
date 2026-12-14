-- =====================================================================
-- Noon Smart Cost Catalog — 0068: undo 0067's price swap — the Pricing API price is Noon's BASE price (2026-12-14)
--
-- The first run of 0067 replaced 816 products' "سعر Noon" with the Pricing API price. Checked against what sold in
-- the last 4 days: 230 of 271 sold nearer the OLD price (the catalog report's active price, which includes Noon
-- sales and campaigns) and only 41 nearer the Pricing API price. So:
--   · every price that run changed goes back to what it was (if nobody changed it since);
--   · the Pricing API price is kept apart (noon_live_prices) as «السعر الأساسي على نون», shown next to the
--     customer price on the product page — it never replaces it;
--   · the customer price stays the catalog report's active price, as before 0067.
-- =====================================================================

do $$
declare r record;
begin
  for r in
    select distinct on (h.product_id) h.product_id, h.previous_price, h.new_price
      from public.noon_price_history h
     where h.source = 'api' and h.import_run_id is null and h.changed_by is null
       and h.created_at > timestamptz '2026-12-14 10:30+00' and h.created_at < timestamptz '2026-12-14 14:00+00'
     order by h.product_id, h.id
  loop
    if (select noon_price from public.products where id = r.product_id) is not distinct from r.new_price
       and r.previous_price is not null then
      perform app_private.record_noon_price(r.product_id, r.previous_price, 'api', null, null);
    end if;
  end loop;
end $$;
update public.products set noon_price_checked_at = null, noon_price_basis = null
 where noon_price_checked_at is not null or noon_price_basis is not null;
select public.refresh_pricing();

-- from now on: only kept apart, never written over the customer price
create or replace function public.apply_noon_live_prices(p_run bigint, p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare n int; d int;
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
  get diagnostics n = row_count;
  select count(*) into d from public.products p join public.noon_live_prices l on l.partner_sku = upper(btrim(p.partner_sku))
   where l.price > 0 and p.noon_price is not null and l.price <> p.noon_price;
  return jsonb_build_object('read', n, 'differs_from_customer_price', d);
end $$;
revoke all on function public.apply_noon_live_prices(bigint, jsonb) from public, anon, authenticated;
grant execute on function public.apply_noon_live_prices(bigint, jsonb) to service_role;

-- the product page: Noon's base price now, by the product's Partner SKU
create or replace function public.product_noon_base_price(p_sku text)
returns table (price numeric, is_active boolean, checked_at timestamptz)
language sql stable security definer set search_path = public, app_private as $$
  select l.price, l.is_active, l.checked_at
    from public.products p join public.noon_live_prices l on l.partner_sku = upper(btrim(p.partner_sku))
   where (select app_private.is_active_member()) and upper(p.sku) = upper(btrim(p_sku)) limit 1
$$;
revoke all on function public.product_noon_base_price(text) from public, anon;
grant execute on function public.product_noon_base_price(text) to authenticated;
