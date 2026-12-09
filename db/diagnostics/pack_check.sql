-- Read-only: results of the pieces-from-name scan and the products-check timing (counts only)
\pset footer off
begin read only;
select quantity_source, count(*) products, count(*) filter (where quantity > 1) qty_gt1, max(quantity) max_qty
  from public.products group by 1 order by 1;
select status, count(*) from public.pack_qty_reviews group by 1;
select info->>'why' why, count(*) from public.pack_qty_reviews where status = 'pending' group by 1 order by 2 desc;
select quantity, count(*) from public.products where quantity_source = 'name' group by 1 order by 1;
select regexp_replace(lower(quantity_note), '[0-9]+', 'N', 'g') note_shape, count(*) from public.products where quantity_source = 'name' group by 1 order by 2 desc limit 15;
-- the check over 300 products, as an admin
select set_config('request.jwt.claim.sub', (select id::text from public.profiles where role = 'admin' and active order by created_at limit 1), true);
\timing on
select jsonb_array_length(j->'items') items,
       (select count(*) from jsonb_array_elements(j->'items') x where x->>'level' = 'bad') bad,
       (select count(*) from jsonb_array_elements(j->'items') x where x->>'level' = 'warn') warn,
       (select count(*) from jsonb_array_elements(j->'items') x where x->>'level' = 'ok') ok
  from (select public.products_check((select array_agg(sku) from (select sku from public.products order by id limit 300) s)) j) q;
select x->>'verdict' verdict, count(*) from (select public.products_check((select array_agg(sku) from (select sku from public.products order by id limit 300) s)) j) q,
       jsonb_array_elements(q.j->'items') x group by 1 order by 2 desc;
\timing off
rollback;
