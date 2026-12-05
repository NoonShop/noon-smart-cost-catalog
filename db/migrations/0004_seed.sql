-- =====================================================================
-- Noon Smart Cost Catalog — 0004: initial settings
-- Odoo user ids for the buyers are filled after Odoo discovery.
-- Matching is done by odoo_user_id; names are for display/review.
-- =====================================================================

insert into public.noon_buyers (display_name_ar) values
  ('عبدالله الوراقي'),
  ('حسين شوقي'),
  ('اسلام ثروت'),
  ('اسامة جندي'),
  ('احمد التراس');

insert into public.app_settings (key, value) values
  ('currency',            '"SAR"'),
  ('cost_refresh_schedule', '{"frequency": "monthly", "day_of_month": 1}'),
  -- Filled by Odoo discovery and approved before the cost engine is allowed to run.
  ('odoo_field_mapping',  '{"approved": false, "approved_at": null, "odoo_version": null, "fields": {}}');
