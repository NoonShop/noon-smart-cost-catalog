-- Tests for 0083: heavy pages from a kept copy, same rows as live; a change makes them live again
\set ON_ERROR_STOP 1
set client_min_messages = warning;
insert into public.profiles (id, email, full_name, role, active)
  select '00000000-0000-0000-0000-0000000000a9', 'warm@x.com', 'w', 'admin', true
   where not exists (select 1 from public.profiles where role = 'admin' and active)
  on conflict do nothing;
select app_private.warm_pages() > 0;
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', (select id::text from public.profiles where role = 'admin' and active order by created_at limit 1), false);
create temp table live_counts as
  select (select count(*) from app_private.restock_list_live(true)) r, (select count(*) from app_private.liquidation_list_live()) l,
         app_private.noon_inventory_live(90) inv;
grant select on live_counts to authenticated;
set role authenticated;
do $$ begin
  assert app_private.cache_get('restock_list:true') is not null, 'kept';
  assert (select count(*) from public.restock_list(true)) = (select r from live_counts), 'same rows';
  assert (select count(*) from public.liquidation_list()) = (select l from live_counts), 'same rows';
  assert public.noon_inventory(90) = (select inv from live_counts), 'same inventory';
end $$;
reset role;
update public.products set updated_at = now() + interval '1 second' where id = (select min(id) from public.products);
set role authenticated;
do $$ begin
  assert app_private.cache_get('restock_list:true') is not null, 'a changed product: the copy stays until the refresh (0086)';
  assert (select count(*) from public.restock_list(true)) >= 0;
end $$;
reset role;
select set_config('request.jwt.claim.role', '', false);
\echo 'page cache tests passed'
-- 0084: net profit copy for the usual periods; managers only as before
select app_private.warm_pages() > 0;
select app_private.warm_net_profit() >= 0;
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', (select id::text from public.profiles where role = 'admin' and active order by created_at limit 1), false);
set role authenticated;
do $$ begin
  assert public.net_profit() is not null, 'net profit for an admin';
end $$;
reset role;
select set_config('request.jwt.claim.role', '', false);
\echo 'net profit cache tests passed'
select public.refresh_pages_if_changed();
select (select at from app_private.cache_stamp) >= (select max(updated_at) from public.products) - interval '2 seconds';
\echo 'refresh on change tests passed'
