-- =====================================================================
-- Noon Smart Cost Catalog — 0061: drop a duplicate index on noon_item_fees (2026-12-10)
-- noon_item_fees_sku_idx (upper(sku), transaction_date desc, from 0020) does the same job as
-- noon_item_fees_usku_date_idx (upper(sku), coalesce(transaction_date, order_date), from 0022), which is the one
-- the product page reads. Since 2026-11-13 the old one was used 6 times, the new one 29. Frees about 11 MB.
-- =====================================================================
drop index if exists public.noon_item_fees_sku_idx;
