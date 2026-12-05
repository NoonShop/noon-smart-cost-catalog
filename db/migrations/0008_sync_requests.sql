-- =====================================================================
-- Noon Smart Cost Catalog — 0008: "sync from Odoo" requests made from the web UI
-- Written only by the sync-odoo Edge Function (service role); readable by members.
-- Append-only: every request is kept for audit.
-- =====================================================================

create table public.sync_requests (
  id            bigint generated always as identity primary key,
  requested_by  uuid not null,
  requester     text,
  status        text not null check (status in ('dispatched', 'rejected', 'failed')),
  message       text,
  requested_at  timestamptz not null default now()
);
create index sync_requests_time_idx on public.sync_requests (requested_at desc);

create trigger sync_requests_append_only
  before update or delete on public.sync_requests
  for each row execute function app_private.forbid_change();

alter table public.sync_requests enable row level security;
create policy members_read on public.sync_requests for select to authenticated
  using (app_private.is_active_member());

revoke all on public.sync_requests from anon, authenticated;
grant select on public.sync_requests to authenticated;
