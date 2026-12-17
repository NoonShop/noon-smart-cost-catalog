-- Noon Smart Cost Catalog — 0076: redo every product's pricing once after 0075, so profit / margin everywhere use the
-- price the customer sees (the storefront price) — 0075 found most of them already on it and refreshed only changes.
select public.refresh_pricing();
