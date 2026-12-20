-- =====================================================================
-- Noon Smart Cost Catalog — 0087: inviting a user works again (2026-12-20)
-- profiles has a check that its permissions are known ones (app_private.all_permissions()). The functions that invite
-- and edit users write profiles as the service role, which had no right to run that list, so the invite failed
-- («permission denied for function all_permissions»). The list holds only permission names.
-- =====================================================================
grant usage on schema app_private to service_role;
grant execute on function app_private.all_permissions() to service_role, authenticated;
