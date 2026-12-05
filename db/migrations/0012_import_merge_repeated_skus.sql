-- =====================================================================
-- Noon Smart Cost Catalog — 0012: import files where a SKU repeats (Noon FBN inventory report)
--
-- The FBN "live inventory detailed view" has one row per warehouse/batch, so the same SKU
-- appears many times. Before: every repeated SKU was rejected. Now:
--   * rows of the same SKU are merged into one when they agree (empty cells and Excel
--     errors are not a difference);
--   * if two rows give different values for the same field, that SKU is rejected with the
--     field and the values in the message (nothing is guessed);
--   * a price cell holding an Excel error (#N/A, #VALUE! …) is treated as empty: the product is
--     imported without a price instead of the whole row being rejected.
-- =====================================================================

create or replace function app_private.parse_price(p text)
returns numeric language plpgsql immutable set search_path = '' as $$
declare v text := nullif(replace(replace(btrim(coalesce(p, '')), ',', ''), 'SAR', ''), ''); n numeric;
begin
  if v is null then return null; end if;
  if v ~ '^#' then return null; end if;          -- Excel error value (#N/A, #VALUE!, #REF! …) = no price
  begin
    n := btrim(v)::numeric;
  exception when others then
    raise exception 'سعر غير صالح: "%"', p using errcode = '22023';
  end;
  if n < 0 then
    raise exception 'سعر سالب: "%"', p using errcode = '22023';
  end if;
  return round(n, 2);
end $$;

-- Value used to decide whether two rows of the same SKU agree: 120 = 120.00, 628…11 = 628…11.0
create or replace function app_private.compare_key(p_field text, p_value text)
returns text language plpgsql immutable set search_path = '' as $$
declare v text := app_private.clean_text(p_value);
begin
  if v is null or v ~ '^#' then return null; end if;
  begin
    if p_field = 'noon_price' then return app_private.parse_price(v)::text; end if;
    if p_field = 'barcode' then return app_private.clean_barcode(v); end if;
  exception when others then
    return v;   -- unparseable values are compared as written (the row will fail on its own later)
  end;
  return v;
end $$;

create or replace function public.import_noon_catalog(
  p_source         public.price_source,
  p_file_name      text,
  p_file_path      text,
  p_column_mapping jsonb,
  p_rows           jsonb
) returns jsonb language plpgsql security definer
set search_path = public, app_private as $$
declare
  v_uid       uuid;
  v_run       bigint;
  r           record;
  p           public.products;
  v_sku       text;
  v_partner   text; v_name text; v_barcode text; v_category text; v_url text; v_price numeric;
  v_changes   jsonb;
  v_merged    int := 0;      -- extra rows of a repeated SKU folded into its first row
  v_ignored   int := 0;      -- Excel error values (#N/A …) treated as empty
  v_new int := 0; v_upd int := 0; v_same int := 0; v_err int := 0; v_total int := 0; v_needs int := 0;
  v_touched   bigint[] := '{}';
  v_status    public.match_status;
  v_reason    text;
begin
  v_uid := app_private.require_role(array['admin', 'editor']::public.app_role[]);
  if p_source not in ('excel', 'api') then
    raise exception 'مصدر استيراد غير صالح: %', p_source using errcode = '22023';
  end if;
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' then
    raise exception 'بيانات الاستيراد لازم تكون قائمة صفوف' using errcode = '22023';
  end if;

  insert into public.import_runs (source, file_name, file_path, column_mapping, started_by)
  values (p_source, p_file_name, p_file_path, coalesce(p_column_mapping, '{}'), v_uid)
  returning id into v_run;

  v_total := jsonb_array_length(p_rows);

  -- Rows whose price cell holds an Excel error (#N/A, #VALUE! …): the price is ignored, the rest is imported
  select count(*) into v_ignored from jsonb_array_elements(p_rows) e
   where btrim(coalesce(e->>'noon_price', '')) ~ '^#';

  -- A SKU repeated in the file (e.g. Noon FBN inventory: one row per warehouse/batch) is merged into
  -- one row when the rows agree; empty cells and Excel errors do not count as a difference.
  -- If two rows give different values for the same field, that SKU is rejected (never guessed).
  for r in
    with src as (
      select ord, e, upper(app_private.clean_text(e->>'sku')) k
        from jsonb_array_elements(p_rows) with ordinality as t(e, ord)),
    cnt as (select k, count(*) n from src where k is not null group by k),
    fields(f, label) as (values ('partner_sku', 'Partner SKU'), ('product_name', 'الاسم'), ('barcode', 'الباركود'),
                                ('category', 'التصنيف'), ('noon_url', 'الرابط'), ('noon_price', 'السعر')),
    vals as (
      select s.k, f.f, f.label, s.ord, app_private.clean_text(s.e->>f.f) v,
             app_private.compare_key(f.f, s.e->>f.f) ck
        from src s join cnt c on c.k = s.k and c.n > 1 cross join fields f),
    per_field as (
      select k, f, label,
             (array_agg(v order by ord) filter (where v is not null and v !~ '^#'))[1] first_v,
             count(distinct ck) n_distinct,
             string_agg(distinct ck, ' / ') all_v
        from vals group by k, f, label),
    grouped as (
      select c.k, c.n,
             min(s.ord) first_ord,
             (array_agg(coalesce(s.e->>'row_no', s.ord::text) order by s.ord))[1] first_row,
             (array_agg(s.e->>'sku' order by s.ord))[1] first_sku
        from cnt c join src s on s.k = c.k where c.n > 1 group by c.k, c.n),
    merged as (
      select g.first_ord as ord,
             jsonb_build_object('row_no', g.first_row, 'sku', g.first_sku, '_rows', g.n)
               || coalesce(jsonb_object_agg(pf.f, pf.first_v) filter (where pf.first_v is not null), '{}')
               || case when bool_or(pf.n_distinct > 1)
                       then jsonb_build_object('_conflict',
                              string_agg(format('%s: %s', pf.label, pf.all_v), '؛ ') filter (where pf.n_distinct > 1))
                       else '{}'::jsonb end as e
        from grouped g join per_field pf on pf.k = g.k
       group by g.first_ord, g.first_row, g.first_sku, g.n)
    select e as val, ord from src s
     where s.k is null or not exists (select 1 from cnt c where c.k = s.k and c.n > 1)
    union all
    select e, ord from merged
    order by 2
  loop
    v_sku := app_private.clean_text(r.val->>'sku');
    begin
      if v_sku is null then
        raise exception 'SKU فارغ' using errcode = '22023';
      end if;
      if r.val ? '_rows' then
        v_merged := v_merged + (r.val->>'_rows')::int - 1;
        if r.val ? '_conflict' then
          raise exception 'الـ SKU متكرر % مرة في الملف ببيانات مختلفة — %', r.val->>'_rows', r.val->>'_conflict'
            using errcode = '22023';
        end if;
      end if;

      v_partner  := app_private.clean_text(r.val->>'partner_sku');
      v_name     := app_private.clean_text(r.val->>'product_name');
      v_barcode  := app_private.clean_barcode(r.val->>'barcode');
      v_category := app_private.clean_text(r.val->>'category');
      v_url      := app_private.clean_text(r.val->>'noon_url');
      v_price    := app_private.parse_price(r.val->>'noon_price');

      select * into p from public.products where upper(sku) = upper(v_sku) for update;

      if not found then
        v_status := case when v_barcode is null then 'no_barcode' else 'not_checked' end;
        insert into public.products (sku, partner_sku, product_name, barcode, category, noon_url, match_status, review_reason)
        values (v_sku, v_partner, v_name, v_barcode, v_category, v_url, v_status, app_private.status_reason(v_status))
        returning * into p;
        if v_price is not null then
          perform app_private.record_noon_price(p.id, v_price, p_source, v_run, v_uid);
        end if;
        insert into public.import_row_results (import_run_id, row_no, sku, action)
        values (v_run, coalesce((r.val->>'row_no')::int, r.ord::int), v_sku, 'new');
        v_new := v_new + 1;
      else
        v_changes := '{}';
        if v_partner  is not null and v_partner  is distinct from p.partner_sku  then v_changes := v_changes || jsonb_build_object('partner_sku',  jsonb_build_object('old', p.partner_sku,  'new', v_partner));  end if;
        if v_name     is not null and v_name     is distinct from p.product_name then v_changes := v_changes || jsonb_build_object('product_name', jsonb_build_object('old', p.product_name, 'new', v_name));     end if;
        if v_barcode  is not null and v_barcode  is distinct from p.barcode      then v_changes := v_changes || jsonb_build_object('barcode',      jsonb_build_object('old', p.barcode,      'new', v_barcode));  end if;
        if v_category is not null and v_category is distinct from p.category     then v_changes := v_changes || jsonb_build_object('category',     jsonb_build_object('old', p.category,     'new', v_category)); end if;
        if v_url      is not null and v_url      is distinct from p.noon_url     then v_changes := v_changes || jsonb_build_object('noon_url',     jsonb_build_object('old', p.noon_url,     'new', v_url));      end if;
        if v_price    is not null and v_price    is distinct from p.noon_price   then v_changes := v_changes || jsonb_build_object('noon_price',   jsonb_build_object('old', p.noon_price,   'new', v_price));    end if;

        if v_changes = '{}'::jsonb then
          insert into public.import_row_results (import_run_id, row_no, sku, action)
          values (v_run, coalesce((r.val->>'row_no')::int, r.ord::int), p.sku, 'unchanged');
          v_same := v_same + 1;
        else
          v_status := p.match_status;
          v_reason := p.review_reason;
          if v_changes ? 'barcode' then
            if p.barcode is not null then
              v_status := 'barcode_changed';
              v_reason := format('تغيّر الباركود من %s إلى %s — التكلفة الحالية محفوظة لحد التحديث الجاي', p.barcode, v_barcode);
            elsif p.match_status = 'no_barcode' then
              v_status := 'not_checked';
              v_reason := null;
            end if;
          end if;

          update public.products
             set partner_sku  = coalesce(v_partner,  partner_sku),
                 product_name = coalesce(v_name,     product_name),
                 barcode      = coalesce(v_barcode,  barcode),
                 category     = coalesce(v_category, category),
                 noon_url     = coalesce(v_url,      noon_url),
                 match_status = v_status,
                 review_reason = v_reason
           where id = p.id;
          if v_changes ? 'noon_price' then
            perform app_private.record_noon_price(p.id, v_price, p_source, v_run, v_uid);
          end if;

          insert into public.import_row_results (import_run_id, row_no, sku, action, changes)
          values (v_run, coalesce((r.val->>'row_no')::int, r.ord::int), p.sku, 'updated', v_changes);
          v_upd := v_upd + 1;
        end if;
      end if;
      v_touched := v_touched || p.id;
    exception when sqlstate '22023' or sqlstate '22P02' or sqlstate '22003' then
      insert into public.import_row_results (import_run_id, row_no, sku, action, error)
      values (v_run, coalesce((r.val->>'row_no')::int, r.ord::int), v_sku, 'error', sqlerrm);
      v_err := v_err + 1;
    end;
  end loop;

  select count(*) into v_needs from public.products where id = any (v_touched) and unit_price is null;

  update public.import_runs
     set status = 'completed', total_rows = v_total, new_count = v_new, updated_count = v_upd,
         unchanged_count = v_same, error_count = v_err, needs_cost_count = v_needs, finished_at = now()
   where id = v_run;

  return jsonb_build_object(
    'import_run_id', v_run, 'total', v_total, 'new', v_new, 'updated', v_upd,
    'unchanged', v_same, 'errors', v_err, 'needs_cost', v_needs,
    'merged', v_merged, 'price_ignored', v_ignored);
end $$;

revoke all on function app_private.compare_key(text, text) from public, anon, authenticated;
