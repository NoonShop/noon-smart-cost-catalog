-- Noon Smart Cost Catalog — 0132: the showroom and the open purchase orders are shared by the Noon accounts once
-- (owner, 2026-12-28): شوب counts on them first, then ستوركو on what is left, then ميجا… Each account's restock list
-- writes what it takes, by barcode, to public.odoo_showroom_claims (restock_claims_save, after the Odoo job), and
-- the next account's list subtracts what the accounts before it took. The showroom's own shortfall is bought once,
-- with the first account. شوب alone: nothing changes.

-- which Noon account this copy of the functions belongs to: the name below is swapped for the account's own
-- products table in every account's copy (0130), so each copy answers its own account
create or replace function app_private.account_here() returns text
language sql stable security definer set search_path = public, app_private as $$
  select coalesce((select a.code from public.accounts a
                    where a.schema_name = (select n.nspname from pg_class c join pg_namespace n on n.oid = c.relnamespace
                                            where c.oid = 'public.products'::regclass)), 'shop')
$$;
revoke all on function app_private.account_here() from public, anon, authenticated;

create table if not exists public.odoo_showroom_claims (
  account_code text not null references public.accounts(code) on delete cascade,
  barcode      text not null,
  transfer     integer not null default 0,     -- pieces from the showroom to this account's Noon stock
  po_used      integer not null default 0,     -- pieces of the open purchase orders this account counts on
  saved_at     timestamptz not null default now(),
  primary key (account_code, barcode)
);
alter table public.odoo_showroom_claims enable row level security;
do $$ begin
  if not exists (select 1 from pg_policies where tablename = 'odoo_showroom_claims' and policyname = 'members_read') then
    create policy members_read on public.odoo_showroom_claims for select to authenticated using ((select app_private.is_active_member()));
  end if;
end $$;
revoke all on public.odoo_showroom_claims from anon, authenticated;
grant select on public.odoo_showroom_claims to authenticated;

create or replace function app_private.restock_list_live(p_all boolean default false)
returns setof app_private.restock_list_row language sql stable security definer set search_path = public, app_private as $$
  with cfg as (
    select e.e, f.f, app_private.setting_int('restock', 'booking_days', 7) as transit,
           coalesce((app_private.check_rules()->>'low_days')::numeric, 10) as low_days
      from (select max(day) as e from public.noon_daily_sales) e, (select min(day) as f from public.noon_daily_sales) f
  ),
  base as materialized (
    select p.id, upper(p.sku) as k, p.sku, p.product_name, nullif(btrim(p.barcode), '') as bc, p.category, ls.live,
           greatest(coalesce(p.quantity, 1), 1) as q, p.final_cost, coalesce(pp.current_price, p.noon_price) as noon_price,
           greatest(coalesce(m.stock_qty, 0), 0) as stock, s.units_30, s.units_90, s.last_order_at, m.growth_status, m.stag_status
      from public.products p
      join public.product_supply_stats s on s.product_id = p.id
      left join public.product_movement m on m.product_id = p.id
      left join public.product_prices pp on pp.product_id = p.id
      left join public.noon_listing_status ls on upper(ls.sku) = upper(p.sku)
     where s.units_730 > 0 and (select app_private.is_active_member())
  ),
  keys as (select array_agg(k) as ks from base),
  sales as (
    select upper(x.sku) as k, x.day, sum(x.gross_units) as u, max(x.total_visitors) as tv, max(x.buy_box_pct) as bb
      from public.noon_daily_sales x, cfg, keys
     where x.day > cfg.e - 270 and x.day <= cfg.e and upper(x.sku) = any(keys.ks)
     group by 1, 2
  ),
  snap as (select distinct st.day from public.noon_daily_stock st, cfg where st.day > cfg.e - 270 and st.day <= cfg.e),
  stock as (
    select upper(st.sku) as k, st.day, sum(st.qty) as qty
      from public.noon_daily_stock st, cfg, keys
     where st.day > cfg.e - 270 and st.day <= cfg.e and upper(st.sku) = any(keys.ks)
     group by 1, 2
  ),
  grid as (   -- one row per product per day, 9 blocks of 30 days back from the last report day
    select b.id, d.day, ((cfg.e - d.day) / 30) + 1 as blk, coalesce(x.u, 0) as u,
           (coalesce(x.u, 0) > 0
            or case when sn.day is not null then coalesce(st.qty, 0) > 0
                    else not (coalesce(x.tv, 0) > 0 and coalesce(x.bb, 0) = 0) end) as in_stock
      from base b cross join cfg
      cross join lateral (select (cfg.e - g)::date as day from generate_series(0, 269) g) d
      left join sales x on x.k = b.k and x.day = d.day
      left join snap sn on sn.day = d.day
      left join stock st on st.k = b.k and st.day = d.day
  ),
  blocks as (
    select g.id, g.blk, sum(g.u)::int as u,
           (bool_and(g.in_stock) and min(g.day) >= cfg.f) as clean
      from grid g, cfg group by g.id, g.blk, cfg.f
  ),
  picked as (
    select bl.id, (app_private.restock_pick(array_agg(bl.clean order by bl.blk), array_agg(bl.u order by bl.blk))).*
      from blocks bl group by bl.id
  ),
  tr as (
    select a.product_id, sum(a.share_qty) as pcs
      from app_private.inbound_shares() a, cfg where a.day > current_date - cfg.transit group by 1
  ),
  po as (
    select btrim(barcode) as bc, sum(qty_ordered - qty_received) as pcs, min(date_planned) as next_date,
           string_agg(distinct po_name, '، ') as names
      from public.odoo_open_po_lines where barcode is not null and qty_ordered > qty_received group by 1
  ),
  taken as (   -- the showroom's pieces and the open orders that Noon accounts before this one already count on (0132)
    select c.barcode as bc, sum(c.transfer) as tr, sum(c.po_used) as po
      from public.odoo_showroom_claims c join public.accounts a on a.code = c.account_code
     where a.sort < (select x.sort from public.accounts x where x.code = app_private.account_here())
     group by 1
  ),
  firstacct as (select not exists (select 1 from public.accounts x where x.active and x.sort < (select y.sort from public.accounts y where y.code = app_private.account_here())) as yes),
  one as (
    select b.*, cfg.low_days, pk.step, pk.mult, pk.sold,
           case when pk.step is not null then cfg.e - (pk.b_to * 30) + 1 end as r_from,
           case when pk.step is not null then cfg.e - ((pk.b_from - 1) * 30) end as r_to,
           case when pk.step is not null then pk.sold::numeric * b.q / ((pk.b_to - pk.b_from + 1) * 30) end as rate,
           floor(coalesce(tr.pcs, 0))::int as transit,
           floor(greatest(coalesce(ss.qty, 0) - coalesce(ss.reserved, 0) - coalesce(tk.tr, 0), 0))::int as show_qty,
           case when sv.days > 0 then sv.qty / sv.days else 0 end as show_rate,
           floor(greatest(coalesce(po.pcs, 0) - coalesce(tk.po, 0), 0))::int as po_pcs, po.next_date, po.names,
           count(*) over (partition by coalesce(b.bc, b.id::text)) > 1 as shared
      from base b cross join cfg
      left join picked pk on pk.id = b.id
      left join tr on tr.product_id = b.id
      left join public.odoo_showroom_stock ss on ss.barcode = b.bc
      left join public.odoo_showroom_sales sv on sv.barcode = b.bc
      left join po on po.bc = b.bc
      left join taken tk on tk.bc = b.bc
  ),
  need as (
    select o.*,
           case when o.rate is not null then ceil(o.rate * o.mult)::int end as need_qty,
           greatest(coalesce(ceil(o.rate * o.mult)::int, 0) - o.stock - o.transit, 0) as rem,
           ceil(o.show_rate * 60)::int as show_need
      from one o
  ),
  alloc1 as (   -- the showroom's spare and the open orders are shared by the codes of one barcode: the biggest need first
    select n.*,
           greatest(n.show_qty - n.show_need, 0) as spare,
           greatest(n.show_need - n.show_qty, 0) as short,
           coalesce(sum(n.rem) over (partition by coalesce(n.bc, n.id::text) order by n.rem desc, n.id
                                     rows between unbounded preceding and 1 preceding), 0) as before1,
           row_number() over (partition by coalesce(n.bc, n.id::text) order by n.rem desc, n.id) as rn
      from need n
  ),
  alloc2 as (
    select a.*, least(a.rem, greatest(a.spare - a.before1, 0))::int as transfer
      from alloc1 a
  ),
  alloc3 as (
    select a.*,
           coalesce(sum(a.rem - a.transfer) over (partition by coalesce(a.bc, a.id::text) order by a.rem desc, a.id
                                                  rows between unbounded preceding and 1 preceding), 0) as before2,
           sum(a.rem - a.transfer) over (partition by coalesce(a.bc, a.id::text)) as left_all
      from alloc2 a
  ),
  done as (
    select a.*,
           least(a.rem - a.transfer, greatest(a.po_pcs - a.before2, 0))::int as po_used,
           -- the showroom's own shortfall is bought once, with the first account
           case when a.rn = 1 and (select yes from firstacct) then greatest(a.short - greatest(a.po_pcs - a.left_all, 0), 0)::int else 0 end as short_buy
      from alloc3 a
  ),
  fin as (
    select d.*,
           (d.rem - d.transfer - d.po_used) as buy_noon,
           case when d.rate > 0 then round(d.stock / d.rate, 1) end as cover,
           case when d.rate is null then case when coalesce(d.units_90, 0) > 0 then 'no_data' else 'no_rate' end
                when d.rate <= 0 then 'no_rate'
                when d.stock <= 0 then 'out'
                when d.stock / d.rate <= d.low_days then 'soon'
                else 'ok' end as status
      from done d
  )
  select f.id, f.sku, f.product_name, f.bc, f.category, f.live, f.q, f.final_cost, f.noon_price,
         f.stock, f.transit, f.units_30, f.units_90, f.last_order_at,
         round(f.rate, 3), f.step, f.r_from, f.r_to, f.mult, f.sold, f.cover, f.status,
         f.need_qty, f.rem, f.show_qty, round(f.show_rate, 3), f.show_need, f.spare, f.short_buy, f.shared,
         f.po_pcs, f.next_date, f.names, f.po_used,
         f.transfer, (f.buy_noon + f.short_buy)::int, ceil(f.buy_noon::numeric / f.q)::int,
         round((f.transfer + f.buy_noon + f.short_buy) * f.final_cost / f.q, 2),
         round((f.buy_noon + f.short_buy) * f.final_cost / f.q, 2),
         f.growth_status, f.stag_status
    from fin f
   where p_all
      or (f.status in ('out', 'soon') and (f.rem > 0 or f.short_buy > 0))
      or (f.status = 'no_data' and f.stock <= 0)
$$;
revoke all on function app_private.restock_list_live(boolean) from public, anon, authenticated;

-- this account's share, written after the Odoo job (as the first active admin: the list is for members)
create or replace function public.restock_claims_save() returns integer
language plpgsql volatile security definer set search_path = public, app_private as $$
declare me text := app_private.account_here(); n int;
begin
  perform app_private.require_system();
  perform set_config('request.jwt.claim.role', 'authenticated', true);
  perform set_config('request.jwt.claim.sub',
    coalesce((select id::text from public.profiles where role = 'admin' and active order by created_at limit 1), ''), true);
  delete from public.odoo_showroom_claims where account_code = me;
  insert into public.odoo_showroom_claims (account_code, barcode, transfer, po_used)
  select me, r.barcode, sum(r.transfer_qty), sum(r.po_used)
    from app_private.restock_list_live(true) r
   where r.barcode is not null
   group by r.barcode
  having sum(r.transfer_qty) > 0 or sum(r.po_used) > 0;
  get diagnostics n = row_count;
  perform set_config('request.jwt.claim.sub', '', true);
  perform set_config('request.jwt.claim.role', '', true);
  return n;
end $$;
revoke all on function public.restock_claims_save() from public, anon, authenticated;

-- the account copies take the new definitions
select app_private.accounts_sync();
