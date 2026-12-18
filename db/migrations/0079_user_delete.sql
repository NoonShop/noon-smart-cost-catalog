-- =====================================================================
-- Noon Smart Cost Catalog — 0079: an admin can delete a switched-off account (2026-12-18)
-- The owner invited one person with a wrong email and switched that account off; he wants it gone. The manage-user
-- function deletes a switched-off account. The access log is append-only and keeps every line (it stores the email),
-- so its links to profiles are dropped instead of cascading: a deleted account's history stays readable.
-- An account with work recorded under it (tasks, changes) still can't be deleted — it stays switched off.
-- =====================================================================
alter table public.user_access_log drop constraint if exists user_access_log_user_id_fkey;
alter table public.user_access_log drop constraint if exists user_access_log_changed_by_fkey;
