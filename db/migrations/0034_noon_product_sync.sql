-- =====================================================================
-- Noon Smart Cost Catalog — 0034: "update from Noon" for ONE product (owner request 2026-12-07)
--
-- The daily sync already does every product. The button on a product's page asks Noon about that product only:
-- live or not and why (Offer API + content check), active flag, net stock, price; then its pricing and the
-- movement are computed again. Noon's reports (sales, Buy Box, FBN stock report, orders, fees) stay daily.
-- A product run is a noon_sync_runs row with trigger 'product' and scope_sku; it never blocks the daily sync
-- and the daily sync never cuts it. Requests from the site go to noon_product_requests (append-only).
-- =====================================================================

alter table public.noon_sync_runs drop constraint if exists noon_sync_runs_trigger_check;
alter table public.noon_sync_runs add constraint noon_sync_runs_trigger_check
  check (trigger in ('scheduled', 'manual', 'backfill', 'product'));
alter table public.noon_sync_runs add column if not exists scope_sku text;
create index if not exists noon_sync_runs_scope_idx on public.noon_sync_runs (upper(scope_sku), id desc)
  where scope_sku is not null;

-- the daily / backfill runs: one at a time, as before — product runs are left out of that rule
create or replace function public.start_noon_sync(p_trigger text default 'scheduled')
returns bigint language plpgsql security definer set search_path = public, app_private as $$
declare v_id bigint;
begin
  perform app_private.require_system();
  if exists (select 1 from public.noon_sync_runs
              where status = 'running' and trigger <> 'product' and started_at > now() - interval '3 hours') then
    raise exception 'فيه مزامنة Noon شغالة بالفعل' using errcode = 'P0001';
  end if;
  update public.noon_sync_runs set status = 'failed', finished_at = now(), error = 'اتقطعت (أكتر من 3 ساعات)'
   where status = 'running' and trigger <> 'product';
  insert into public.noon_sync_runs (trigger) values (p_trigger) returning id into v_id;
  return v_id;
end $$;

create or replace function public.start_noon_product_sync(p_sku text)
returns bigint language plpgsql security definer set search_path = public, app_private as $$
declare v_id bigint;
begin
  perform app_private.require_system();
  update public.noon_sync_runs set status = 'failed', finished_at = now(), error = 'اتقطعت'
   where trigger = 'product' and status = 'running' and started_at < now() - interval '30 minutes';
  insert into public.noon_sync_runs (trigger, scope_sku) values ('product', p_sku) returning id into v_id;
  return v_id;
end $$;
revoke all on function public.start_noon_product_sync(text) from public, anon, authenticated;

-- requests made from the product page (written by the noon-sync-product Edge Function, service role)
create table if not exists public.noon_product_requests (
  id            bigint generated always as identity primary key,
  sku           text not null,
  requested_by  uuid not null,
  requester     text,
  status        text not null check (status in ('dispatched', 'rejected', 'failed')),
  message       text,
  requested_at  timestamptz not null default now()
);
create index if not exists noon_product_requests_sku_idx on public.noon_product_requests (upper(sku), id desc);

do $$ begin
  if not exists (select 1 from pg_trigger where tgname = 'noon_product_requests_append_only') then
    create trigger noon_product_requests_append_only before update or delete on public.noon_product_requests
      for each row execute function app_private.forbid_change();
  end if;
end $$;

alter table public.noon_product_requests enable row level security;
do $$ begin
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'noon_product_requests'
                 and policyname = 'members_read') then
    create policy members_read on public.noon_product_requests for select to authenticated
      using ((select app_private.is_active_member()));
  end if;
end $$;
revoke all on public.noon_product_requests from anon, authenticated;
grant select on public.noon_product_requests to authenticated;
