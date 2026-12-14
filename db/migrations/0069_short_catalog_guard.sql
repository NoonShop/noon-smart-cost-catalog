-- =====================================================================
-- Noon Smart Cost Catalog — 0069: a short catalog report from Noon no longer "removes" products (2026-12-14)
--   On 14 Dec 02:00 Noon's live catalog report came back with 75 products instead of ~1,850, and the site marked
--   the other 1,771 as "no longer in Noon's live catalog". Undone here: every product a run marked unlisted in a run
--   that unlisted more than half of what was listed is listed again, with a correcting history line (the history is
--   an audit log: nothing in it is deleted).
--   From now on the sync itself refuses to mark anything unlisted when the report holds less than half of what is
--   listed (engine/noon_catalog/noon_sync.py), and says so in the sync summary.
-- =====================================================================

do $$
declare r record; n int;
begin
  for r in
    select c.run_id, count(*) as unlisted
      from public.noon_product_changes c
     where c.field = 'listed' and c.old_value = 'true' and c.new_value = 'false' and c.run_id is not null
     group by c.run_id
    having count(*) > 0.5 * (select count(*) from public.noon_offers)
  loop
    update public.noon_offers o set listed = true, updated_at = now()
     where not o.listed
       and exists (select 1 from public.noon_product_changes c where c.run_id = r.run_id and c.field = 'listed'
                     and c.new_value = 'false' and upper(c.sku) = upper(o.sku));
    get diagnostics n = row_count;
    insert into public.noon_product_changes (sku, product_id, day, field, old_value, new_value, run_id)
    select c.sku, c.product_id, c.day, 'listed', 'false', 'true', null
      from public.noon_product_changes c
     where c.run_id = r.run_id and c.field = 'listed' and c.new_value = 'false';
    raise notice 'run %: % unlisted, % listed again', r.run_id, r.unlisted, n;
  end loop;
end $$;
