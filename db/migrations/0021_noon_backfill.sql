-- =====================================================================
-- Noon Smart Cost Catalog — 0021: reading Noon's old data (one time, in several runs)
--
-- Owner decision (2026-11-30): history as far back as Noon allows. Noon limits how many reports can be made,
-- so the old data is read piece by piece over several runs; this table remembers where each report got to.
-- Written by the engine only (direct DB connection). Members can read the progress.
-- =====================================================================

create table public.noon_backfill (
  report       text primary key check (report in ('sales', 'orders', 'fees', 'stock')),
  next_day     date not null,              -- first day still to read
  end_day      date not null,              -- last day to read (the daily sync covers what comes after)
  done         boolean not null default false,
  exports      integer not null default 0,
  rows_read    bigint not null default 0,
  last_error   text,
  updated_at   timestamptz not null default now()
);

alter table public.noon_backfill enable row level security;
create policy members_read on public.noon_backfill for select to authenticated using (app_private.is_active_member());
revoke all on public.noon_backfill from anon, authenticated;
grant select on public.noon_backfill to authenticated;
