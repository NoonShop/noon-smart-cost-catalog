-- =====================================================================
-- Noon Smart Cost Catalog — 0007: read helpers for the web UI
-- Both run with the caller's permissions (RLS applies).
-- =====================================================================

create view public.v_categories with (security_invoker = true) as
  select category, count(*)::int as products
    from public.products
   where category is not null
   group by category;

create or replace function public.status_counts()
returns table (match_status public.match_status, products bigint)
language sql stable security invoker set search_path = '' as $$
  select p.match_status, count(*) from public.products p group by p.match_status
$$;

revoke all on public.v_categories from anon, authenticated;
grant select on public.v_categories to authenticated;
revoke all on function public.status_counts() from anon, authenticated, public;
grant execute on function public.status_counts() to authenticated;
