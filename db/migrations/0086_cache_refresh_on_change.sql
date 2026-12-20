-- =====================================================================
-- Noon Smart Cost Catalog — 0086: one edit no longer slows every heavy page (2026-12-20)
-- 0083 made the kept copies void as soon as any product or setting changed, so one edited cost sent every heavy page
-- back to computing live (5–15 s) until the next sync. Now the copies stay in use, and they are recomputed within
-- 15 minutes of a change (the notifications job checks) and after every sync.
-- =====================================================================
create or replace function app_private.data_stamp()
returns timestamptz language sql stable security definer set search_path = public, app_private as $$
  select coalesce((select at from app_private.cache_stamp where id = 1), '-infinity'::timestamptz)
$$;

create or replace function public.refresh_pages_if_changed()
returns boolean language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_stamp timestamptz;
begin
  perform app_private.require_system();
  select at into v_stamp from app_private.cache_stamp where id = 1;
  if greatest((select max(updated_at) from public.products), (select max(updated_at) from public.app_settings),
              (select (to_jsonb(ps)->>'updated_at')::timestamptz from public.pricing_settings ps where id = 1)) > coalesce(v_stamp, '-infinity') then
    perform public.refresh_overview_cache();
    return true;
  end if;
  return false;
end $$;
revoke all on function public.refresh_pages_if_changed() from public, anon, authenticated;
