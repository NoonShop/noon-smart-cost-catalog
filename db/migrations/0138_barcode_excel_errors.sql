-- Noon Smart Cost Catalog — 0138: an Excel error or placeholder in the barcode column («#N/A», «#VALUE!», «N/A»,
-- «-», «0»…) is no barcode, not a barcode Odoo doesn't know (seen on the catalog page, 2026-12-29). The import
-- leaves such a value empty from now on, and the ones already in every Noon account's catalog are cleared — the
-- next Odoo run then shows these products as «بدون باركود», which is what they are.

create or replace function app_private.clean_barcode(p text)
returns text language plpgsql immutable set search_path to '' as $$
declare v text := nullif(regexp_replace(coalesce(p, ''), '\s', '', 'g'), '');
begin
  if v is null then return null; end if;
  -- Excel errors (#N/A, #VALUE!, #REF!…) and the usual «no value» placeholders
  if v ~ '^#' or v ~* '^(n/?a|null|none|nil|-+|_+|0+|\.+|\?+)$' then return null; end if;
  if v ~ '^[0-9]+\.0+$' then
    v := split_part(v, '.', 1);            -- 6281234567890.0 → 6281234567890
  end if;
  if v ~* '^[0-9.]+e\+?[0-9]+$' then
    raise exception 'الباركود "%" مكتوب بصيغة علمية من Excel — لازم يتصدّر كنص', p using errcode = '22023';
  end if;
  return v;
end $$;

-- the ones already in: شوب and every other account's copy
do $$
declare s text; n int;
begin
  for s in select schema_name from public.accounts
            where schema_name = 'public' or exists (select 1 from pg_namespace where nspname = schema_name) loop
    if to_regclass(format('%I.products', s)) is null then continue; end if;
    execute format($q$update %I.products set barcode = null
                       where barcode is not null and (btrim(barcode) ~ '^#' or btrim(barcode) ~* '^(n/?a|null|none|nil|-+|_+|0+|\.+|\?+)$')$q$, s);
    get diagnostics n = row_count;
    if n > 0 then raise notice 'باركود مش حقيقي اتشال: % منتج في %', n, s; end if;
  end loop;
end $$;
