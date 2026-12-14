-- The owner's two examples after 0070: «سعر Noon» should equal Noon's final price
select sku, noon_price, noon_price_basis, noon_price_checked_at from public.products
 where upper(sku) in ('Z832C7AA93E094C289AF5Z-1', 'N11820599A');
