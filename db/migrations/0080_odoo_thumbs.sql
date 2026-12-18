-- =====================================================================
-- Noon Smart Cost Catalog — 0080: product pictures from Odoo where Noon has none (2026-12-18)
-- Noon's Content API gives no picture for a listing another seller created (we only sell on it), and no Noon report
-- carries a picture link. Odoo keeps a small picture on most products: it is read (read-only) and kept here, and the
-- catalog shows it when Noon has no picture. Noon's picture always wins.
-- =====================================================================
create table if not exists public.product_thumbs (
  sku        text primary key,
  mime       text,                      -- null = Odoo has no picture for it (asked again after 30 days)
  data       text,                      -- base64 of a small (128 px) picture
  updated_at timestamptz not null default now(),
  constraint product_thumbs_data check ((mime is null) = (data is null) and (mime is null or mime like 'image/%'))
);
alter table public.product_thumbs enable row level security;   -- read only through product_images()

create or replace function public.apply_product_thumbs(p_rows jsonb)
returns integer language plpgsql security definer set search_path = public, app_private as $$
declare n int;
begin
  perform app_private.require_system();
  insert into public.product_thumbs as t (sku, mime, data, updated_at)
  select btrim(r->>'sku'), nullif(r->>'mime', ''), nullif(r->>'data', ''), now()
    from jsonb_array_elements(coalesce(p_rows, '[]')) r
   where coalesce(btrim(r->>'sku'), '') <> ''
     and (nullif(r->>'data', '') is null or (r->>'mime' like 'image/%' and length(r->>'data') < 400000))
  on conflict (sku) do update set mime = excluded.mime, data = excluded.data, updated_at = now();
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.apply_product_thumbs(jsonb) from public, anon, authenticated;

create or replace function public.product_images(p_skus text[])
returns table (sku text, url text) language sql stable security definer set search_path = public, app_private as $$
  with want as (select distinct upper(s) u from unnest(coalesce(p_skus, '{}'::text[])) s limit 500),
       noon as (select upper(i.sku) u, i.sku, i.url from public.noon_product_images i
                 where i.url is not null and upper(i.sku) in (select u from want)),
       odoo as (select upper(t.sku) u, t.sku, 'data:' || t.mime || ';base64,' || t.data url from public.product_thumbs t
                 where t.data is not null and upper(t.sku) in (select u from want))
  select coalesce(n.sku, o.sku), coalesce(n.url, o.url)              -- Noon's picture wins
    from noon n full join odoo o on o.u = n.u
   where (select app_private.is_active_member())
$$;
revoke all on function public.product_images(text[]) from public, anon;
grant execute on function public.product_images(text[]) to authenticated;
