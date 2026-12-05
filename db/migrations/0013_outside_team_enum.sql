-- =====================================================================
-- Noon Smart Cost Catalog — 0013: status for a cost taken from a purchase order outside the Noon team
-- (own migration: a new enum value can only be used after it is committed)
-- =====================================================================
alter type public.match_status add value if not exists 'matched_outside_team';
