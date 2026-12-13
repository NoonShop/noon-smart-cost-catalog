-- Read-only: barcodes shared by several SKUs whose discounts don't agree today (counts only)
\pset footer off
begin read only;
with g as (
  select app_private.real_barcode(barcode) b, count(*) n,
         count(distinct coalesce(discount_type::text, '-') || ':' ||
               coalesce(case when discount_type = 'fixed' then round(discount_value / greatest(quantity, 1), 2) else discount_value end::text, '-')) kinds,
         count(*) filter (where discount_type is not null) with_discount
    from public.products where app_private.real_barcode(barcode) is not null and not cost_locked group by 1 having count(*) > 1)
select count(*) shared_barcodes, sum(n) skus, count(*) filter (where kinds > 1) disagree,
       count(*) filter (where kinds > 1 and with_discount > 0 and with_discount < n) some_without
  from g;
rollback;
