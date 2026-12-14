-- =====================================================================
-- Noon Smart Cost Catalog — 0070: «سعر Noon» = Noon's FINAL price (السعر النهائي), read from Noon every sync (2026-12-14)
--
-- The owner: the price to show is Noon's «السعر النهائي» in the seller panel — the price the customer sees after any
-- sale or campaign. That is what Noon's Pricing API returns (checked: 109.9 and 47 match the panel). The catalog
-- report's "active price" lags: on 14 Dec it still showed a campaign price (96.03) after the campaign had ended.
--   · every sync (02:00, 12:00, 21:00) and the «تحديث من نون» button read each product's final price from Noon;
--   · it becomes the product's «سعر Noon» (history kept, pricing redone); a product Noon gives no price for keeps
--     the catalog report's price;
--   · the catalog report no longer overwrites a final price read in the last 36 hours.
-- (0067 tried the same with a sale-price rule on top and was undone by 0068; the owner confirmed the final price.)
-- =====================================================================

create or replace function public.apply_noon_live_prices(p_run bigint, p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare r record; n_read int := 0; n_changed int := 0; n_same int := 0; n_bad int := 0;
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
    select p.id, l.price as live
      from public.products p join public.noon_live_prices l on l.partner_sku = upper(btrim(p.partner_sku))
     where upper(btrim(p.partner_sku)) in (select upper(btrim(x->>'partner_sku')) from jsonb_array_elements(coalesce(p_rows, '[]')) x)
  loop
    if r.live is null or r.live <= 0 then n_bad := n_bad + 1; continue; end if;
    n_read := n_read + 1;
    if app_private.record_noon_price(r.id, round(r.live, 2), 'api', null, null) then
      n_changed := n_changed + 1;
      perform app_private.refresh_product_price(r.id);
    else
      n_same := n_same + 1;
    end if;
    update public.products set noon_price_checked_at = now(), noon_price_basis = 'live' where id = r.id;
  end loop;
  return jsonb_build_object('read', n_read, 'changed', n_changed, 'same', n_same, 'no_price', n_bad,
                            'rows', jsonb_array_length(coalesce(p_rows, '[]')));
end $$;
revoke all on function public.apply_noon_live_prices(bigint, jsonb) from public, anon, authenticated;
grant execute on function public.apply_noon_live_prices(bigint, jsonb) to service_role;
