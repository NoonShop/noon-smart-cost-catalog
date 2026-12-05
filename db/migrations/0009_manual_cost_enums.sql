-- =====================================================================
-- Noon Smart Cost Catalog — 0009: new enum values for manual cost and product edits
-- (kept in its own migration: new enum values can only be used after they are committed)
-- =====================================================================

-- Product whose unit cost was typed in by hand and is locked against Odoo refreshes
alter type public.match_status add value if not exists 'manual_cost';

alter type public.cost_change_type add value if not exists 'manual_cost';         -- cost typed in by hand (and locked)
alter type public.cost_change_type add value if not exists 'manual_cost_unlock';  -- lock removed: Odoo takes over again
