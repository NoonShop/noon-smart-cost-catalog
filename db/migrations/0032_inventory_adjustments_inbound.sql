-- =====================================================================
-- Noon Smart Cost Catalog — 0032: inventory adjustments into the Noon Shop Store count as inbound (owner 2026-12-07)
--
-- The Odoo check of 2026-12-07 found products whose stock entered "WH2/مستودع نون شوب استور" by an inventory
-- adjustment, not by a transfer from the showroom. The owner agreed they count as an inbound transfer:
-- the engine reads them (source = 'adjustment', direction = 'in'); the movement rules use them like transfers
-- (and split them between SKUs that share a barcode, 0031). Products with the barcode "#N/A" stay as they are.
-- =====================================================================

alter table public.odoo_noon_transfers add column if not exists source text not null default 'showroom';
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'odoo_noon_transfers_source_check') then
    alter table public.odoo_noon_transfers add constraint odoo_noon_transfers_source_check
      check (source in ('showroom', 'adjustment'));
  end if;
end $$;

create or replace function public.apply_odoo_noon_transfers(p_rows jsonb)
returns integer language plpgsql security definer set search_path = public, app_private as $$
declare n int;
begin
  perform app_private.require_system();
  insert into public.odoo_noon_transfers as t (move_id, picking_id, picking_name, direction, done_at, odoo_product_id,
                                               barcode, product_name, qty, uom, source)
  select (r->>'move_id')::bigint, (r->>'picking_id')::bigint, r->>'picking_name', r->>'direction',
         (r->>'done_at')::timestamptz, (r->>'odoo_product_id')::bigint, nullif(btrim(r->>'barcode'), ''),
         r->>'product_name', (r->>'qty')::numeric, r->>'uom', coalesce(r->>'source', 'showroom')
    from jsonb_array_elements(coalesce(p_rows, '[]')) r
   where r->>'move_id' is not null and r->>'done_at' is not null and r->>'direction' in ('in', 'out')
     and coalesce(r->>'source', 'showroom') in ('showroom', 'adjustment')
  on conflict (move_id) do update set picking_name = excluded.picking_name, done_at = excluded.done_at,
    barcode = excluded.barcode, product_name = excluded.product_name, qty = excluded.qty, uom = excluded.uom,
    source = excluded.source,
    read_at = now();
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.apply_odoo_noon_transfers(jsonb) from public, anon, authenticated;

create or replace function public.product_movement(p_sku text)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_id bigint; v_bc text; j jsonb;
begin
  if not app_private.is_active_member() then raise exception 'غير مصرح' using errcode = '42501'; end if;
  select id, nullif(btrim(barcode), '') into v_id, v_bc from public.products where sku = p_sku;
  if v_id is null then return null; end if;
  select to_jsonb(m) || jsonb_build_object(
           'growth_label', app_private.movement_label('growth', m.growth_status),
           'stag_label', app_private.movement_label('stag', m.stag_status))
    into j from public.product_movement m where m.product_id = v_id;
  return coalesce(j, '{}'::jsonb) || jsonb_build_object(
    'barcode', v_bc,
    'same_barcode_skus', (select coalesce(jsonb_agg(p.sku order by p.sku), '[]') from public.products p
                           where v_bc is not null and btrim(p.barcode) = v_bc and p.id <> v_id),
    'transfers', (select coalesce(jsonb_agg(jsonb_build_object('day', (t.done_at at time zone 'Asia/Riyadh')::date,
                                                               'direction', t.direction, 'picking', t.picking_name,
                                                               'qty', t.qty, 'uom', t.uom, 'source', t.source,
                                                               'my_qty', case when t.direction = 'in' then sh.share_qty end)
                                                     order by t.done_at desc), '[]')
                    from (select * from public.odoo_noon_transfers o where v_bc is not null and btrim(o.barcode) = v_bc
                          order by o.done_at desc limit 20) t
                    left join (select a.day, a.share_qty from app_private.inbound_shares(v_bc) a where a.product_id = v_id) sh
                      on sh.day = (t.done_at at time zone 'Asia/Riyadh')::date));
end $$;
revoke all on function public.product_movement(text) from public, anon;
grant execute on function public.product_movement(text) to authenticated;
