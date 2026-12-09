-- =====================================================================
-- Noon Smart Cost Catalog — 0053: «صحة النظام» (2026-12-09)
--
-- One read for the Settings tab: every background job — the full Noon sync, the Noon sales catch-up, the Odoo cost
-- refresh, the backup, the notification e-mails — with its last run, its result and whether it is running now.
-- The site works out the next run from the schedule; a job that is late or failed shows red.
-- The notification mailer writes its last run to app_settings ('notify_last_run').
-- =====================================================================

create or replace function public.system_health()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
begin
  if not app_private.is_active_member() then raise exception 'ليس لديك صلاحية لهذه العملية' using errcode = '42501'; end if;
  return jsonb_build_object(
    'now', now(),
    -- the full Noon sync (not the sales catch-up, not a single product, not the history backfill)
    'noon_full', (select to_jsonb(x) from (
        select id, status, trigger, started_at, finished_at, error, counts->'catalog' catalog, counts->'listing' listing,
               counts->'stock' stock
          from public.noon_sync_runs
         where trigger in ('scheduled', 'manual') and not (counts ? 'only')
         order by id desc limit 1) x),
    -- the last run that read the sales report, and the newest day in it
    'noon_sales', (select to_jsonb(x) || jsonb_build_object('last_day', (select max(day) from public.noon_daily_sales)) from (
        select id, status, started_at, finished_at, error, counts->'sales' sales, (counts ? 'only') catch_up
          from public.noon_sync_runs
         where trigger in ('scheduled', 'manual') and counts ? 'sales'
         order by id desc limit 1) x),
    'noon_running', exists (select 1 from public.noon_sync_runs where status = 'running' and trigger <> 'product'
                              and started_at > now() - interval '3 hours'),
    'odoo', (select to_jsonb(x) from (
        select id, status, trigger, started_at, finished_at, error_message error, counts
          from public.cost_runs where scope_sku is null order by id desc limit 1) x),
    'backup', (select to_jsonb(x) from (
        select status, requested_at, started_at, finished_at, size_bytes, on_drive, message
          from public.db_backups order by requested_at desc limit 1) x),
    'notify', (select value from public.app_settings where key = 'notify_last_run'),
    'notify_waiting', (select count(distinct user_id) from public.notifications n join public.notify_types t on t.code = n.code
                        where n.resolved_at is null and n.emailed_at is null and t.email and t.active and t.timing = 'instant'
                          and n.updated_at > now() - interval '24 hours'),
    'backfill', (select to_jsonb(x) from (
        select status, started_at, finished_at from public.noon_sync_runs where trigger = 'backfill' order by id desc limit 1) x)
  );
end $$;
revoke all on function public.system_health() from public, anon;
grant execute on function public.system_health() to authenticated;
