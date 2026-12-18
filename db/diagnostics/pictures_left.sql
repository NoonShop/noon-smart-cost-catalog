-- Products and pictures (counts only)
select count(*) products,
       count(*) filter (where i.url is not null) noon_picture,
       count(*) filter (where i.url is null and t.data is not null) odoo_picture,
       count(*) filter (where i.sku is not null and i.url is null) noon_said_none,
       count(*) filter (where i.sku is null) never_asked
  from public.products p
  left join public.noon_product_images i on upper(i.sku) = upper(p.sku)
  left join public.product_thumbs t on upper(t.sku) = upper(p.sku);
