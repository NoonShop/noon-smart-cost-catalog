-- =====================================================================
-- Noon Smart Cost Catalog — 0018: Noon discovery reports
-- Written by the engine (direct DB connection) after a read-only look at the Noon reports
-- (which reports exist, their columns, how far back they go). Readable by admins only.
-- Samples contain real sales/stock values, so they are kept here and not in git or the run log.
-- =====================================================================

create table public.noon_discovery_reports (
  id          bigint generated always as identity primary key,
  report      jsonb not null,
  summary_md  text,
  created_at  timestamptz not null default now()
);

create trigger noon_discovery_reports_append_only
  before update or delete on public.noon_discovery_reports
  for each row execute function app_private.forbid_change();

alter table public.noon_discovery_reports enable row level security;

create policy admin_read on public.noon_discovery_reports for select to authenticated
  using (app_private.has_role(array['admin']::public.app_role[]));

revoke all on public.noon_discovery_reports from anon, authenticated;
grant select on public.noon_discovery_reports to authenticated;
