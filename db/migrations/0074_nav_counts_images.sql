-- =====================================================================
-- Noon Smart Cost Catalog — 0074: sidebar counts + product pictures (2026-12-16)
-- 1. public.nav_counts(): the small numbers beside the sidebar links (catalog size, losing products,
--    costs to review, running offers that lose money, my open team work). One cheap call per page load.
-- 2. public.noon_product_images: the main picture of each product, read from Noon's Content API by the
--    daily listing step (the same read that gets the product type), so the catalog can show a thumbnail.
--    public.product_images(skus) hands the pictures of one catalog page to the site.
-- =====================================================================

create table public.noon_product_images (
  sku        text primary key,
  url        text check (url is null or (length(url) <= 1000 and url like 'https://%')),   -- null = Noon has no picture (asked again after 30 days)
  updated_at timestamptz not null default now()
);
create index noon_product_images_usku_idx on public.noon_product_images (upper(sku));
alter table public.noon_product_images enable row level security;
create policy members_read on public.noon_product_images for select to authenticated using ((select app_private.is_active_member()));
revoke all on public.noon_product_images from anon, authenticated;
grant select on public.noon_product_images to authenticated;

-- the engine sends [{sku, url}]; no url = "Noon has no picture" (kept only where no picture is known)
create or replace function public.apply_noon_product_images(p_rows jsonb)
returns integer language plpgsql security definer set search_path = public, app_private as $$
declare n int;
begin
  perform app_private.require_system();
  insert into public.noon_product_images as t (sku, url, updated_at)
  select distinct on (upper(r->>'sku')) r->>'sku',
         case when btrim(coalesce(r->>'url', '')) like 'https://%' and length(btrim(r->>'url')) <= 1000 then btrim(r->>'url') end, now()
    from jsonb_array_elements(coalesce(p_rows, '[]')) r
   where coalesce(r->>'sku', '') <> ''
  on conflict (sku) do update set url = coalesce(excluded.url, t.url), updated_at = now()
  where excluded.url is distinct from t.url or t.url is null;
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.apply_noon_product_images(jsonb) from public, anon, authenticated;
grant execute on function public.apply_noon_product_images(jsonb) to service_role;

create or replace function public.product_images(p_skus text[])
returns table (sku text, url text) language sql stable security definer set search_path = public, app_private as $$
  select i.sku, i.url
    from public.noon_product_images i
   where (select app_private.is_active_member()) and i.url is not null
     and upper(i.sku) in (select upper(s) from unnest(coalesce(p_skus, '{}'::text[])) s limit 500)
$$;
revoke all on function public.product_images(text[]) from public, anon;
grant execute on function public.product_images(text[]) to authenticated;

create or replace function public.nav_counts()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare me uuid := auth.uid();
begin
  if not app_private.is_active_member() then raise exception 'غير مصرح' using errcode = '42501'; end if;
  return jsonb_build_object(
    'catalog', (select count(*) from public.products),
    'noon_at', (select max(finished_at) from public.noon_sync_runs where status = 'completed'),
    'losing', (select count(*) from public.product_prices pp join public.product_movement m on m.product_id = pp.product_id
                where pp.margin_now < 0 and coalesce(m.stock_qty, 0) > 0),
    'review', (select count(*) from public.products where public.is_review_status(match_status)),
    'offers_losing', (select count(*) from public.running_offers() o where o.status = 'running' and o.profit < 0),
    'team', (select count(*) from public.team_tasks t where t.to_user = me and t.status <> 'done')
          + (select count(*) from public.team_work_items w where w.assignee = me
               and w.status not in ('confirmed', 'closed')));
end $$;
revoke all on function public.nav_counts() from public, anon;
grant execute on function public.nav_counts() to authenticated;

-- 3. «فحص المنتجات» opens on the whole catalog: products_check over every SKU, 3,000 at a time
create or replace function public.products_check_all()
returns jsonb language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_skus text[]; j jsonb; part jsonb; i int := 1; n int;
begin
  if not app_private.is_active_member() then raise exception 'ليس لديك صلاحية لهذه العملية' using errcode = '42501'; end if;
  select array_agg(sku order by sku) into v_skus from public.products;
  n := coalesce(array_length(v_skus, 1), 0);
  if n = 0 then return jsonb_build_object('items', '[]'::jsonb, 'not_found', '[]'::jsonb); end if;
  while i <= n loop
    part := public.products_check(v_skus[i:i + 2999]);
    j := case when j is null then part else j || jsonb_build_object('items', (j->'items') || (part->'items')) end;
    i := i + 3000;
  end loop;
  return j || jsonb_build_object('not_found', '[]'::jsonb, 'whole_catalog', true);
end $$;
revoke all on function public.products_check_all() from public, anon;
grant execute on function public.products_check_all() to authenticated;
