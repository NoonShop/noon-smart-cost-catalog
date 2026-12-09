-- Read-only: results of the pieces-from-name scan and the products-check timing (counts only)
\pset footer off
begin;   -- not read-only: the check keeps its list in a temp table; everything is rolled back
select quantity_source, count(*) products, count(*) filter (where quantity > 1) qty_gt1 from public.products group by 1 order by 1;
select status, count(*) from public.pack_qty_reviews group by 1;
select set_config('request.jwt.claim.sub', (select id::text from public.profiles where role = 'admin' and active order by created_at limit 1), true);
select count(*) cost_alerts from public.cost_alerts(90);
\timing on
create temp table _r as select public.products_check((select array_agg(sku) from (select sku from public.products order by id limit 1000) s)) j;
\timing off
select jsonb_array_length(j->'items') items,
       (select count(*) from jsonb_array_elements(j->'items') x where x->>'level' = 'bad') bad,
       (select count(*) from jsonb_array_elements(j->'items') x where x->>'level' = 'warn') warn,
       (select count(*) from jsonb_array_elements(j->'items') x where x->>'level' = 'ok') ok from _r;
select x->>'verdict' verdict, count(*) from _r, jsonb_array_elements(_r.j->'items') x group by 1 order by 2 desc;
select x->>'reason' reason, count(*) from _r, jsonb_array_elements(_r.j->'items') x group by 1 order by 2 desc;
select c->>'k' k, count(*) from _r, jsonb_array_elements(_r.j->'items') x, jsonb_array_elements(x->'checks') c group by 1 order by 2 desc;
rollback;
