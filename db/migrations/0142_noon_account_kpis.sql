-- Noon Smart Cost Catalog — 0142: «متابعة الحساب» — the account's 15 figures by month (owner, 2027-01)
--
-- Sources, all official (Noon reports, Odoo read-only) — no scraping:
--   * sold pieces / value per day: noon_daily_sales (gross_units, revenue_shipped), as everywhere on the site
--   * stored pieces / number of storages per day, returned pieces: NEW noon_ledger, from Noon's FBN inventory ledger
--     (fbn_inventoryv2_ledgerdetailedview, transaction_type inbound [reference = ASN] and customer_return)
--   * new products per day: noon_product_changes field 'listed' false → true (the day the product appeared on Noon)
--   * not sellable now: noon_listing_status.live is false
--   * values at cost: products.final_cost; stock ÷ sales is against the 30 days of sales up to the month's last sales day
--   * bought for the account and not stored yet: Odoo transfers into the Noon store in the last 60 days minus what Noon
--     received (ledger inbound) for the same barcode since then — what left for Noon and is not in a Noon warehouse yet
--   * ratings under 3: Noon's partner API has no ratings → null («مش متاح من نون»)
-- Like every account table/function in public, both are copied into each account's schema (0130).

create table if not exists public.noon_ledger (
  id            bigint generated always as identity primary key,
  day           date not null,
  kind          text not null check (kind in ('inbound', 'customer_return')),
  reference_nr  text,                 -- inbound: the ASN; return: the sale item
  warehouse     text,
  sku           text,
  partner_sku   text,
  barcode       text,
  qty           integer not null,     -- pieces in (positive)
  run_id        bigint references public.noon_sync_runs (id)
);
create index if not exists noon_ledger_day_idx on public.noon_ledger (kind, day);
create index if not exists noon_ledger_bc_idx on public.noon_ledger (btrim(barcode), day) where kind = 'inbound';
alter table public.noon_ledger enable row level security;
do $$ begin
  if not exists (select 1 from pg_policies where tablename = 'noon_ledger' and policyname = 'members_read') then
    create policy members_read on public.noon_ledger for select to authenticated using ((select app_private.is_active_member()));
  end if;
end $$;
revoke all on public.noon_ledger from anon, authenticated;
grant select on public.noon_ledger to authenticated;

-- Noon's ledger report has the whole history (no date filter): each run replaces the kind's rows from the report's
-- first day on, so a row Noon corrects is corrected here too, and nothing older is lost if a report comes back short.
create or replace function public.apply_noon_ledger(p_run bigint, p_kind text, p_rows jsonb)
returns jsonb language plpgsql security definer set search_path = public, app_private as $$
declare v_from date; v_rows int;
begin
  perform app_private.require_system();
  if p_kind not in ('inbound', 'customer_return') then raise exception 'unknown ledger kind %', p_kind using errcode = '22023'; end if;
  select min(nullif(r->>'day', '')::date) into v_from from jsonb_array_elements(coalesce(p_rows, '[]')) r;
  if v_from is null then return jsonb_build_object('rows', 0); end if;
  delete from public.noon_ledger where kind = p_kind and day >= v_from;
  insert into public.noon_ledger (day, kind, reference_nr, warehouse, sku, partner_sku, barcode, qty, run_id)
  select (r->>'day')::date, p_kind, nullif(btrim(r->>'reference_nr'), ''), nullif(r->>'warehouse', ''),
         nullif(btrim(r->>'sku'), ''), nullif(btrim(r->>'partner_sku'), ''), nullif(btrim(r->>'barcode'), ''),
         abs(coalesce(nullif(r->>'qty', '')::numeric, 0))::int, p_run
    from jsonb_array_elements(p_rows) r
   where nullif(r->>'day', '') is not null and coalesce(nullif(r->>'qty', '')::numeric, 0) <> 0;
  get diagnostics v_rows = row_count;
  return jsonb_build_object('rows', v_rows, 'from', v_from);
end $$;
revoke all on function public.apply_noon_ledger(bigint, text, jsonb) from public, anon, authenticated;
grant execute on function public.apply_noon_ledger(bigint, text, jsonb) to service_role;

-- The month's figures (p_month: any day of the month; null = this month). Days after the last data day stay empty.
create or replace function public.noon_account_kpis(p_month date default null)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare
  v_from date := date_trunc('month', coalesce(p_month, (now() at time zone 'Africa/Cairo')::date))::date;
  v_to date; v_stock_day date; v_sales numeric; v_sales30 numeric; v_last date; v_stock numeric; j jsonb;
begin
  if not app_private.has_role(array['admin']::public.app_role[]) then
    raise exception 'ليس لديك صلاحية' using errcode = '42501';
  end if;
  v_to := (v_from + interval '1 month')::date - 1;

  -- the days
  with d as (select g::date as day from generate_series(v_from, v_to, interval '1 day') g),
  s as (select day, sum(gross_units) units, sum(revenue_shipped) revenue from public.noon_daily_sales
         where day between v_from and v_to group by day),
  i as (select day, sum(qty) units, count(distinct reference_nr) storages from public.noon_ledger
         where kind = 'inbound' and day between v_from and v_to group by day),
  r as (select day, sum(qty) units from public.noon_ledger where kind = 'customer_return' and day between v_from and v_to group by day),
  fs as (select upper(sku) k, min(day) first_day from public.noon_daily_sales where gross_units > 0 group by 1),
  ns as (select first_day as day, count(*) n from fs where first_day between v_from and v_to group by 1),
  na as (select day, count(distinct upper(sku)) n from public.noon_product_changes
          where field = 'listed' and new_value = 'true' and day between v_from and v_to group by day)
  select jsonb_agg(jsonb_build_object(
           'day', d.day, 'units', s.units, 'revenue', round(s.revenue), 'stored', i.units, 'storages', i.storages,
           'returns', r.units, 'new_sold', ns.n, 'new_added', na.n) order by d.day)
    into j
    from d left join s using (day) left join i using (day) left join r using (day) left join ns using (day) left join na using (day);

  select coalesce(sum(revenue_shipped), 0) into v_sales from public.noon_daily_sales where day between v_from and v_to;
  -- the ratio is against a whole month of sales: the 30 days up to the month's last sales day (early in a month the
  -- month's own sales are only a few days)
  select max(day) into v_last from public.noon_daily_sales where day <= v_to;
  select coalesce(sum(revenue_shipped), 0) into v_sales30 from public.noon_daily_sales where day > v_last - 30 and day <= v_last;
  select max(day) into v_stock_day from public.noon_daily_stock where day <= v_to;
  select coalesce(sum(s.qty * p.final_cost), 0) into v_stock
    from (select upper(sku) k, sum(qty) qty from public.noon_daily_stock where day = v_stock_day group by 1) s
    join public.products p on upper(p.sku) = s.k;

  return jsonb_build_object(
    'month', to_char(v_from, 'YYYY-MM'), 'from', v_from, 'to', v_to,
    'data', jsonb_build_object('sales', (select max(day) from public.noon_daily_sales),
                               'ledger', (select max(day) from public.noon_ledger), 'stock', v_stock_day),
    'days', j,
    'month_totals', jsonb_build_object(
      'units', (select coalesce(sum(gross_units), 0) from public.noon_daily_sales where day between v_from and v_to),
      'revenue', round(v_sales),
      'stored', (select coalesce(sum(qty), 0) from public.noon_ledger where kind = 'inbound' and day between v_from and v_to),
      'storages', (select count(distinct (day, reference_nr)) from public.noon_ledger where kind = 'inbound' and day between v_from and v_to),
      'returns', (select coalesce(sum(qty), 0) from public.noon_ledger where kind = 'customer_return' and day between v_from and v_to),
      'selling', (select count(distinct upper(sku)) from public.noon_daily_sales where day between v_from and v_to and gross_units > 0),
      'over_1000', (select count(*) from (select upper(sku) from public.noon_daily_sales where day between v_from and v_to
                                          group by 1 having sum(revenue_shipped) > 1000) x),
      'new_sold', (select count(*) from (select upper(sku) from public.noon_daily_sales where gross_units > 0
                                         group by 1 having min(day) between v_from and v_to) x),
      'new_added', (select count(distinct upper(sku)) from public.noon_product_changes
                     where field = 'listed' and new_value = 'true' and day between v_from and v_to),
      'purchases_value', (select round(coalesce(sum(l.qty * c.cost), 0)) from public.noon_ledger l
                            cross join lateral (select max(p.final_cost) cost from public.products p
                                                 where upper(p.sku) = upper(l.sku) or btrim(p.barcode) = l.barcode) c
                           where l.kind = 'inbound' and l.day between v_from and v_to),
      'stock_value', round(v_stock),
      'sales_30', round(v_sales30), 'stock_to_sales_pct', case when v_sales30 > 0 then round(100 * v_stock / v_sales30, 1) end),
    'now', jsonb_build_object(
      'not_sellable', (select count(*) from public.noon_listing_status where live is false),
      'not_sellable_with_stock', (select count(*) from public.noon_listing_status where live is false and coalesce(net_stock, 0) > 0),
      'low_rated', null,
      'not_stored_value', (
        select round(coalesce(sum(greatest(0, t.qty - coalesce(n.qty, 0)) * c.cost), 0))
          from (select btrim(barcode) bc, sum(qty) qty from public.odoo_noon_transfers
                 where direction = 'in' and done_at >= now() - interval '60 days' group by 1) t
          join lateral (select max(p.final_cost) cost from public.products p where btrim(p.barcode) = t.bc) c on c.cost is not null
          left join (select barcode bc, sum(qty) qty from public.noon_ledger
                      where kind = 'inbound' and day >= (now() - interval '60 days')::date group by 1) n on n.bc = t.bc)));
end $$;
revoke all on function public.noon_account_kpis(date) from public, anon;
grant execute on function public.noon_account_kpis(date) to authenticated;

-- every account side by side (admins), like accounts_overview (0133)
create or replace function public.accounts_kpis(p_month date default null)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare a record; out jsonb := '[]'; v jsonb; fn text := 'noon_account_' || 'kpis';
begin
  if not app_private.has_role(array['admin']::public.app_role[]) then
    raise exception 'ليس لديك صلاحية' using errcode = '42501';
  end if;
  for a in select x.code, x.name_ar, x.schema_name from public.accounts x
            where x.active and (x.schema_name = 'public' or exists (select 1 from pg_namespace n where n.nspname = x.schema_name))
            order by x.sort loop
    begin
      execute format('select %I.%I($1)', a.schema_name, fn) into v using p_month;
      v := v - 'days';
    exception when others then
      v := jsonb_build_object('error', left(sqlerrm, 200));
    end;
    out := out || jsonb_build_array(jsonb_build_object('code', a.code, 'name_ar', a.name_ar, 'kpis', v));
  end loop;
  return out;
end $$;
revoke all on function public.accounts_kpis(date) from public, anon;
grant execute on function public.accounts_kpis(date) to authenticated;
