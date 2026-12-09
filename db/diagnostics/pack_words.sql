-- Read-only: which "number + word" shapes appear in product names (digits replaced by N; counts only)
\pset footer off
begin read only;
with m as (
  select regexp_replace(lower(x[1]), '[0-9]+', 'N', 'g') shape
    from public.products p,
         regexp_matches(p.product_name, '((?:pack of|set of|box of|حزمة من|مجموعة من|عدد|x|×)\s*[0-9]+|[0-9]+\s*(?:-|\s)?(?:[a-z]+|[؀-ۿ]+))', 'gi') x
)
select shape, count(*) n from m group by shape having count(*) >= 3 order by n desc limit 120;
select count(*) filter (where odoo_product_ref ~ '[0-9]') odoo_names_with_numbers, count(*) filter (where product_name ~ '[؀-ۿ]') arabic_noon_names,
       count(*) filter (where odoo_product_ref ~ '[؀-ۿ]') arabic_odoo_names
  from public.products;
rollback;
