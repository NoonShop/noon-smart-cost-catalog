-- after 0075: how many products take the storefront price (counts only), and the owner's example (booleans)
select count(*) filter (where p.noon_price_basis = 'final') as basis_final,
       count(*) filter (where p.noon_price_basis = 'live') as basis_live,
       count(*) filter (where p.noon_base_price is not null) as with_base,
       count(*) filter (where l.price is not null and l.price < p.noon_base_price - 0.01) as offer_below_base,
       count(*) filter (where l.price is not null and l.checked_at > now() - interval '30 hours') as offer_fresh,
       count(*) filter (where l.error is not null) as offer_error,
       min(l.checked_at) filter (where l.price is not null) as offer_min_at, max(l.checked_at) as offer_max_at,
       bool_or(upper(p.sku) = 'ZA1D04642AC6A9BA5A81EZ-1' and p.noon_price = 23) as example_is_23
from public.products p
left join public.noon_listing_status l on upper(btrim(l.partner_sku)) = upper(btrim(p.partner_sku));
