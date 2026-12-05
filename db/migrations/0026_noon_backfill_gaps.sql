-- =====================================================================
-- Noon Smart Cost Catalog — 0026: pieces of Noon's old data that failed are read again (no gaps)
--
-- On 2026-12-01 the old-data run skipped 7 pieces (30 days each) after Noon timed out (ReadTimeout):
-- orders from 2025-12-20, 2026-01-19, 2026-05-19, 2026-06-18, 2026-10-16, 2026-11-15 and fees from 2025-07-23.
-- From now on a piece that fails is written here and every run reads the pending pieces first, until each one
-- is read. Written by the engine only. Nothing is deleted.
-- =====================================================================

create table public.noon_backfill_gaps (
  id          bigint generated always as identity primary key,
  report      text not null check (report in ('sales', 'orders', 'fees', 'stock')),
  day_from    date not null,
  day_to      date not null,
  done        boolean not null default false,
  tries       integer not null default 0,
  rows_read   bigint not null default 0,
  last_error  text,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  unique (report, day_from)
);

alter table public.noon_backfill_gaps enable row level security;
create policy members_read on public.noon_backfill_gaps for select to authenticated
  using ((select app_private.is_active_member()));
revoke all on public.noon_backfill_gaps from anon, authenticated;
grant select on public.noon_backfill_gaps to authenticated;

-- the 7 pieces skipped on 2026-12-01 (only where the old-data plan reached them)
insert into public.noon_backfill_gaps (report, day_from, day_to, last_error)
select g.report, g.day_from, least(g.day_from + 29, b.end_day), 'ReadTimeout (2026-12-01)'
  from (values ('orders', date '2025-12-20'), ('orders', date '2026-01-19'), ('orders', date '2026-05-19'),
               ('orders', date '2026-06-18'), ('orders', date '2026-10-16'), ('orders', date '2026-11-15'),
               ('fees', date '2025-07-23')) g(report, day_from)
  join public.noon_backfill b on b.report = g.report and g.day_from <= b.end_day
on conflict (report, day_from) do nothing;
