-- =====================================================================
-- Noon Smart Cost Catalog — 0077: FBN stock split by Noon's inventory type (2026-12-17)
-- The owner: in Noon's FBN inventory, stock is "sellable" or "unsellable", and the unsellable part says why (brand,
-- content, not as pictured…). The daily FBN detail report carries that as inventory_type on each line; until now the
-- lines were only summed. Each day's stock row now keeps {inventory_type: pieces}.
-- =====================================================================
alter table public.noon_daily_stock add column if not exists types jsonb;

create or replace function public.apply_noon_stock_types(p_day date, p_rows jsonb)
returns integer language plpgsql security definer set search_path = public, app_private as $$
declare n int;
begin
  perform app_private.require_system();
  update public.noon_daily_stock s set types = x.types
    from (select btrim(r->>'sku') as sku, r->'types' as types
            from jsonb_array_elements(coalesce(p_rows, '[]')) r
           where coalesce(btrim(r->>'sku'), '') <> '' and jsonb_typeof(r->'types') = 'object') x
   where upper(s.sku) = upper(x.sku) and s.day = p_day;
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.apply_noon_stock_types(date, jsonb) from public, anon, authenticated;
grant execute on function public.apply_noon_stock_types(date, jsonb) to service_role;
