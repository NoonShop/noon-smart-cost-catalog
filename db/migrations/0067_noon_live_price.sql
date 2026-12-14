-- =====================================================================
-- Noon Smart Cost Catalog — 0067: the Noon price is read from Noon itself, every sync (2026-12-14)
--
-- The site's "سعر Noon" came from the daily catalog report's active price. When someone changed the price on Noon
-- after the report (owner's example: N11820599A, 47 on Noon, 32.95 on the site), every price check — calculator,
-- profit now, «بيخسر», products check — ran on the old price until the next report.
-- Now:
--   · every sync (and the «تحديث من نون» button) asks Noon's Pricing API for each product's price (by Partner SKU);
--   · the customer price = the sale price while the catalog report says a sale is running today (sale_price is the
--     active price and today is inside its dates), otherwise the price Noon just gave;
--   · the product keeps when it was read (noon_price_checked_at) and on what (noon_price_basis: live | sale);
--   · the catalog report no longer overwrites a price read from Noon in the last 36 hours (no flip-flop).
-- =====================================================================

alter table public.products add column if not exists noon_price_checked_at timestamptz;
alter table public.products add column if not exists noon_price_basis text check (noon_price_basis in ('live', 'sale'));

create table if not exists public.noon_live_prices (
  partner_sku  text primary key,            -- as Noon knows it (upper case)
  price        numeric(14,2),
  msrp         numeric(14,2),
  is_active    boolean,
  status       text,                        -- Noon's status_code (OK / InvalidArgument / …)
  message      text,
  checked_at   timestamptz not null default now(),
  run_id       bigint references public.noon_sync_runs (id)
);
alter table public.noon_live_prices enable row level security;
drop policy if exists members_read on public.noon_live_prices;
create policy members_read on public.noon_live_prices for select to authenticated using ((select app_private.is_active_member()));
revoke all on public.noon_live_prices from anon, authenticated;
grant select on public.noon_live_prices to authenticated;

-- rows: [{partner_sku, price, msrp, is_active, status, message}] → saved; each product they name gets its price
create or replace function public.apply_noon_live_prices(p_run bigint, p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare r record; v_price numeric; v_basis text; n_read int := 0; n_changed int := 0; n_same int := 0; n_bad int := 0;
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
    select p.id, p.noon_price, l.price as live, o.sale_price, o.sale_start, o.sale_end, o.active_price
      from public.products p
      join public.noon_live_prices l on l.partner_sku = upper(btrim(p.partner_sku))
      left join public.noon_offers o on upper(o.sku) = upper(p.sku)
     where upper(btrim(p.partner_sku)) in (select upper(btrim(x->>'partner_sku')) from jsonb_array_elements(coalesce(p_rows, '[]')) x)
  loop
    if r.live is null or r.live <= 0 then n_bad := n_bad + 1; continue; end if;
    n_read := n_read + 1;
    if r.sale_price is not null and r.sale_price > 0 and r.active_price = r.sale_price
       and r.sale_end is not null and r.sale_end >= current_date and coalesce(r.sale_start, current_date) <= current_date then
      v_price := r.sale_price; v_basis := 'sale';
    else
      v_price := r.live; v_basis := 'live';
    end if;
    if app_private.record_noon_price(r.id, round(v_price, 2), 'api', null, null) then
      n_changed := n_changed + 1;
      perform app_private.refresh_product_price(r.id);
    else
      n_same := n_same + 1;
    end if;
    update public.products set noon_price_checked_at = now(), noon_price_basis = v_basis where id = r.id;
  end loop;
  return jsonb_build_object('read', n_read, 'changed', n_changed, 'same', n_same, 'no_price', n_bad,
                            'rows', jsonb_array_length(coalesce(p_rows, '[]')));
end $$;
revoke all on function public.apply_noon_live_prices(bigint, jsonb) from public, anon, authenticated;
grant execute on function public.apply_noon_live_prices(bigint, jsonb) to service_role;
