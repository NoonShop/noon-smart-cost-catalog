-- The owner's two examples after 0071: the pricing card's price should be Noon's final price
select p.sku, p.noon_price, pp.current_price, pp.margin_now from public.products p join public.product_prices pp on pp.product_id = p.id
 where upper(p.sku) in ('Z832C7AA93E094C289AF5Z-1', 'N11820599A');
select count(*) filter (where pp.current_price is distinct from p.noon_price and p.noon_price is not null) as pricing_not_on_final_price
  from public.products p join public.product_prices pp on pp.product_id = p.id;
