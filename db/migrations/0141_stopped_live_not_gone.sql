-- 0141: a product that stops being live during the day isn't marked «gone from Noon» (owner, 31 Dec 2026).
-- The 12:03 / 21:03 runs read only Noon's live report, so a product whose stock ran out since the morning was
-- missing from it and got «اتشال من نون» until the 02:03 run read it back as not live (10 products on 30 Dec).
-- Now those runs mark it «not live» and keep it; only the full run (live + not-live reports) says «gone».
create or replace function public.apply_noon_offers(p_run bigint, p_day date, p_rows jsonb, p_complete boolean default false,
                                                    p_with_not_live boolean default true)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare
  r jsonb; o public.noon_offers; n public.noon_offers;
  v_new int := 0; v_changed int := 0; v_unlisted int := 0; v_not_live int := 0; v_lines int := 0; v_before int;
  seen text[] := '{}';
begin
  perform app_private.require_system();
  select count(*) into v_before from public.noon_product_changes where run_id = p_run;
  for r in select * from jsonb_array_elements(coalesce(p_rows, '[]')) loop
    continue when coalesce(btrim(r->>'sku'), '') = '';
    n := null;
    n.sku := btrim(r->>'sku'); n.partner_sku := nullif(btrim(r->>'partner_sku'), '');
    n.title := nullif(btrim(r->>'title'), ''); n.brand := nullif(btrim(r->>'brand'), '');
    n.family := nullif(btrim(r->>'family'), '');
    n.price := noon_num(r->'price'); n.sale_price := noon_num(r->'sale_price');
    n.sale_start := noon_date(r->'sale_start'); n.sale_end := noon_date(r->'sale_end');
    n.active_price := noon_num(r->'active_price'); n.is_active := noon_bool(r->'is_active');
    n.noon_status := nullif(btrim(r->>'noon_status'), ''); n.stock_fbn_net := noon_num(r->'stock_fbn_net')::int;
    seen := seen || upper(n.sku);

    select * into o from public.noon_offers where upper(sku) = upper(n.sku);
    if not found then
      insert into public.noon_offers (sku, partner_sku, title, brand, family, price, sale_price, sale_start, sale_end,
                                      active_price, is_active, noon_status, stock_fbn_net, last_run_id)
      values (n.sku, n.partner_sku, n.title, n.brand, n.family, n.price, n.sale_price, n.sale_start, n.sale_end,
              n.active_price, n.is_active, n.noon_status, n.stock_fbn_net, p_run);
      v_new := v_new + 1;
      continue;
    end if;

    perform log_noon_change(p_run, o.sku, p_day, 'price', o.price::text, n.price::text);
    perform log_noon_change(p_run, o.sku, p_day, 'sale_price', o.sale_price::text, n.sale_price::text);
    perform log_noon_change(p_run, o.sku, p_day, 'sale_start', o.sale_start::text, n.sale_start::text);
    perform log_noon_change(p_run, o.sku, p_day, 'sale_end', o.sale_end::text, n.sale_end::text);
    perform log_noon_change(p_run, o.sku, p_day, 'is_active', o.is_active::text, n.is_active::text);
    perform log_noon_change(p_run, o.sku, p_day, 'noon_status', o.noon_status, n.noon_status);
    perform log_noon_change(p_run, o.sku, p_day, 'title', o.title, coalesce(n.title, o.title));
    perform log_noon_change(p_run, o.sku, p_day, 'brand', o.brand, coalesce(n.brand, o.brand));
    perform log_noon_change(p_run, o.sku, p_day, 'family', o.family, coalesce(n.family, o.family));
    if not o.listed then
      perform log_noon_change(p_run, o.sku, p_day, 'listed', 'false', 'true');
    end if;

    update public.noon_offers
       set partner_sku = coalesce(n.partner_sku, partner_sku), title = coalesce(n.title, title),
           brand = coalesce(n.brand, brand), family = coalesce(n.family, family),
           price = n.price, sale_price = n.sale_price, sale_start = n.sale_start, sale_end = n.sale_end,
           active_price = n.active_price, is_active = n.is_active, noon_status = n.noon_status,
           stock_fbn_net = n.stock_fbn_net, listed = true, updated_at = now(), last_run_id = p_run
     where sku = o.sku;
  end loop;

  if p_complete then
    for o in select * from public.noon_offers where listed and not (upper(sku) = any (seen)) loop
      if p_with_not_live then
        -- in neither the live nor the not-live report: gone from Noon
        perform log_noon_change(p_run, o.sku, p_day, 'listed', 'true', 'false');
        update public.noon_offers set listed = false, updated_at = now(), last_run_id = p_run where sku = o.sku;
        v_unlisted := v_unlisted + 1;
      elsif lower(coalesce(o.noon_status, 'live')) = 'live' then
        -- a live-only run (12:03 / 21:03): live this morning, missing from the live report now → it stopped being
        -- live (stock ran out, switched off…), not gone; the next full run says whether it is still on Noon
        perform log_noon_change(p_run, o.sku, p_day, 'noon_status', o.noon_status, 'not_live');
        update public.noon_offers set noon_status = 'not_live', updated_at = now(), last_run_id = p_run where sku = o.sku;
        v_not_live := v_not_live + 1;
      end if;
    end loop;
  end if;

  select count(*) - v_before into v_lines from public.noon_product_changes where run_id = p_run;
  select count(distinct upper(sku)) into v_changed from public.noon_product_changes
   where run_id = p_run and field in ('price', 'sale_price', 'sale_start', 'sale_end', 'is_active', 'noon_status',
                                      'title', 'brand', 'family');
  return jsonb_build_object('rows', jsonb_array_length(coalesce(p_rows, '[]')), 'new', v_new, 'changed', v_changed,
                            'unlisted', v_unlisted, 'stopped_live', v_not_live, 'history_lines', v_lines);
end $$;

revoke all on function public.apply_noon_offers(bigint, date, jsonb, boolean, boolean) from public, anon, authenticated;

select app_private.accounts_sync();
