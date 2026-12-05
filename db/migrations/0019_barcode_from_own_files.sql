-- =====================================================================
-- Noon Smart Cost Catalog — 0019: barcode from the owner's own files, never from the Noon API
--
-- Owner clarification (2026-11-30): "the barcode is not taken from Noon" means the Noon link (API sync)
-- must not bring barcodes, because Noon's barcodes are wrong. A file the team uploads by hand (e.g. the
-- catalog exported from the site with the barcodes typed in) does set the barcode, as before 0016.
-- Replaces the 0016 rule (which dropped the barcode from every import).
-- =====================================================================

update public.app_settings set value = 'true' where key = 'import_barcode_from_noon';

create or replace function public.import_noon_catalog(p_source public.price_source, p_file_name text, p_file_path text,
                                                      p_column_mapping jsonb, p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare
  v_rows    jsonb := p_rows;
  v_mapping jsonb := p_column_mapping;
begin
  perform app_private.require_permission('import');
  -- Noon API sync: never take the barcode
  if p_source = 'api' then
    if jsonb_typeof(p_rows) = 'array' then
      select coalesce(jsonb_agg(case when jsonb_typeof(r) = 'object' then r - 'barcode' else r end order by ord), '[]'::jsonb)
        into v_rows
        from jsonb_array_elements(p_rows) with ordinality as t(r, ord);
    end if;
    if jsonb_typeof(p_column_mapping) = 'object' then
      v_mapping := p_column_mapping - 'barcode';
    end if;
  end if;
  perform set_config('app.change_source', case when p_source = 'api' then 'noon_api' else 'noon_file' end, true);
  perform set_config('app.import_run_id', '', true);
  return app_private.import_noon_catalog_core(p_source, p_file_name, p_file_path, v_mapping, v_rows);
end $$;
