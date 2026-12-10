-- Read-only: how partner SKUs are written (letters→A, digits→N; counts only) and whether they equal the barcode
\pset footer off
begin read only;
select regexp_replace(regexp_replace(partner_sku, '[0-9]', 'N', 'g'), '[A-Za-z]', 'A', 'g') shape, count(*) n
  from public.products where partner_sku is not null group by 1 order by 2 desc limit 15;
select count(*) filter (where partner_sku = btrim(barcode)) same_as_barcode, count(*) filter (where partner_sku is not null) with_partner_sku from public.products;
rollback;
