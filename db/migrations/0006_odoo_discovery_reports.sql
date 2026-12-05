-- =====================================================================
-- Noon Smart Cost Catalog — 0006: Odoo discovery reports
-- Written by the engine (direct DB connection); readable by admins only.
-- Kept out of git because samples contain real prices and order names.
-- =====================================================================

create table public.odoo_discovery_reports (
  id            bigint generated always as identity primary key,
  odoo_version  text,
  protocol      text,
  report        jsonb not null,
  summary_md    text,
  created_at    timestamptz not null default now()
);

create trigger odoo_discovery_reports_append_only
  before update or delete on public.odoo_discovery_reports
  for each row execute function app_private.forbid_change();

alter table public.odoo_discovery_reports enable row level security;

create policy admin_read on public.odoo_discovery_reports for select to authenticated
  using (app_private.has_role(array['admin']::public.app_role[]));

revoke all on public.odoo_discovery_reports from anon, authenticated;
grant select on public.odoo_discovery_reports to authenticated;
