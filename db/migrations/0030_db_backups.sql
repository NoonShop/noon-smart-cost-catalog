-- =====================================================================
-- Noon Smart Cost Catalog — 0030: database backups (owner request 2026-12-07)
--
-- One row per backup: daily at 23:31 Cairo, or from the "نسخة احتياطية الآن" button (admins only).
-- Written by the backup-now Edge Function (service role: the request) and by the db-backup workflow
-- (database owner: running → success / failed). Members can read it to see the last backup.
-- Idempotent: the backup workflow applies this file before every run, so it is safe to run again.
-- =====================================================================

create table if not exists public.db_backups (
  id            bigint generated always as identity primary key,
  trigger       text not null default 'scheduled' check (trigger in ('scheduled', 'manual')),
  status        text not null default 'requested' check (status in ('requested', 'running', 'success', 'failed')),
  requested_by  uuid,
  requester     text,
  requested_at  timestamptz not null default now(),
  started_at    timestamptz,
  finished_at   timestamptz,
  file_name     text,
  size_bytes    bigint,
  tables        integer,
  on_drive      boolean,
  message       text,
  github_run    text
);
create index if not exists db_backups_time_idx on public.db_backups (requested_at desc);

alter table public.db_backups enable row level security;
do $$ begin
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'db_backups' and policyname = 'members_read') then
    create policy members_read on public.db_backups for select to authenticated
      using ((select app_private.is_active_member()));
  end if;
end $$;

revoke all on public.db_backups from anon, authenticated;
grant select on public.db_backups to authenticated;
