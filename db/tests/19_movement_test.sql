-- =====================================================================
-- Tests for 0028: growth and stagnation per product (owner rules 2026-12-01, project doc 06).
-- Its own products M01.. with sales up to 2027-06-30 (the newest day in the sales table → the reference day).
-- =====================================================================
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
select set_config('request.jwt.claim.role', '', false);

create function pg_temp.sale(p_sku text, p_day date, p_units int) returns void language sql as $$
  insert into public.noon_daily_sales (sku, day, gross_units) values (p_sku, p_day, p_units)
  on conflict (sku, day) do update set gross_units = excluded.gross_units
$$;
create function pg_temp.mv(p_sku text) returns public.product_movement language sql as $$
  select m.* from public.product_movement m join public.products p on p.id = m.product_id where p.sku = p_sku
$$;

do $$
declare R date := '2027-06-30'; m public.product_movement; j jsonb; i int;
begin
  perform public.import_noon_catalog('excel', 'movement.xlsx', null, '{}', (select jsonb_agg(jsonb_build_object(
      'row_no', n + 1, 'sku', 'M' || lpad(n::text, 2, '0'), 'product_name', 'Movement ' || n,
      'barcode', case when n = 29 then null else 'MB' || lpad(n::text, 2, '0') end))
    from generate_series(1, 30) n));
  update public.products set barcode = null where sku = 'M29';

  -- stock on the reference day (the newest stock day): every M product has 10 unless said otherwise
  insert into public.noon_daily_stock (sku, day, qty)
  select 'M' || lpad(n::text, 2, '0'), R, case when n in (6, 30) then 0 when n = 14 then 20 else 10 end
    from generate_series(1, 30) n;

  -- ---------------------------------------------------------------- growth (last 30 vs the 30 before)
  -- (sales 35 and 5 days back: a 30-day gap, not more → not "sold again after a stop")
  perform pg_temp.sale('M01', R - 35, 10); perform pg_temp.sale('M01', R - 5, 16);    -- +60 %
  perform pg_temp.sale('M02', R - 35, 100); perform pg_temp.sale('M02', R - 5, 120);  -- +20 %
  perform pg_temp.sale('M03', R - 35, 100); perform pg_temp.sale('M03', R - 5, 110);  -- +10 %
  perform pg_temp.sale('M04', R - 35, 100); perform pg_temp.sale('M04', R - 5, 103);  -- +3 %
  perform pg_temp.sale('M05', R - 35, 100); perform pg_temp.sale('M05', R - 5, 60);   -- −40 %
  perform pg_temp.sale('M07', R - 35, 100); perform pg_temp.sale('M07', R - 5, 40);   -- −60 %
  perform pg_temp.sale('M06', R - 35, 100); perform pg_temp.sale('M06', R - 5, 20);   -- down, stock 0
  perform pg_temp.sale('M08', R - 5, 5);                                               -- first sale ever
  perform pg_temp.sale('M09', R - 100, 3); perform pg_temp.sale('M09', R - 10, 1);    -- 89 days without a sale
  perform pg_temp.sale('M10', R - 40, 5);                                              -- stopped
  -- M11: no sales at all
  perform pg_temp.sale('M12', R - 100, 300); perform pg_temp.sale('M12', R - 35, 4); perform pg_temp.sale('M12', R - 5, 5);
  perform pg_temp.sale('M13', R - 35, 100); perform pg_temp.sale('M13', R - 5, 50);   -- exactly −50 %

  -- ---------------------------------------------------------------- inbound transfers (Odoo)
  perform public.apply_odoo_noon_transfers((select jsonb_agg(jsonb_build_object(
      'move_id', 9000 + n, 'picking_id', 800 + n, 'picking_name', 'WH/INT/' || n, 'direction', 'in',
      'done_at', ((R - d) + time '09:00') at time zone 'Asia/Riyadh', 'odoo_product_id', 100 + n,
      'barcode', ' MB' || lpad(n::text, 2, '0') || ' ', 'qty', 12, 'uom', 'Units'))
    from (values (1, 200), (14, 100), (15, 120), (16, 120), (17, 200), (18, 10), (19, 40), (20, 60),
                 (21, 100), (30, 300)) v(n, d)));
  -- a transfer back from Noon is not an inbound one
  perform public.apply_odoo_noon_transfers(jsonb_build_array(jsonb_build_object('move_id', 9999, 'direction', 'out',
      'done_at', (R - 1) || ' 09:00+03', 'barcode', 'MB22', 'qty', 5)));
  -- the same move read again is updated, not added
  perform public.apply_odoo_noon_transfers(jsonb_build_array(jsonb_build_object('move_id', 9014, 'direction', 'in',
      'done_at', ((R - 100) + time '09:00') at time zone 'Asia/Riyadh', 'barcode', 'MB14', 'qty', 24, 'uom', 'Units')));
  assert (select count(*) from public.odoo_noon_transfers where barcode like 'MB%') = 11, 'one row per Odoo move';

  -- stagnation scenarios
  for i in 1 .. 50 loop perform pg_temp.sale('M14', R - 100 + 2 * i, 1); end loop;         -- 50 since day −100, stock 20
  -- M15: in 120 days ago, nothing sold since
  perform pg_temp.sale('M16', R - 40, 2);                                                    -- in 120 days ago, last sale 40 days ago
  perform pg_temp.sale('M17', R - 100, 2);                                                   -- in 200 days ago, last sale 100 days ago
  -- M18: in 10 days ago, nothing sold yet; M19: in 40 days ago, nothing sold
  perform pg_temp.sale('M20', R - 50, 1);                                                    -- in 60 days ago, last sale 50 days ago
  perform pg_temp.sale('M21', R - 95, 1); perform pg_temp.sale('M21', R - 2, 1);            -- in 100 days ago, sold again after 92 days

  perform public.refresh_movement();

  -- growth
  m := pg_temp.mv('M01'); assert m.growth_status = 'strong_growth' and m.growth_pct = 60, format('M01 %s', m);
  m := pg_temp.mv('M02'); assert m.growth_status = 'growth', format('M02 %s', m);
  m := pg_temp.mv('M03'); assert m.growth_status = 'stable', format('M03 %s', m);
  m := pg_temp.mv('M04'); assert m.growth_status = 'unstable', format('M04 %s', m);
  m := pg_temp.mv('M05'); assert m.growth_status = 'decline', format('M05 %s', m);
  m := pg_temp.mv('M07'); assert m.growth_status = 'strong_decline', format('M07 %s', m);
  m := pg_temp.mv('M13'); assert m.growth_status = 'decline' and m.growth_pct = -50, format('M13 exactly -50 %% %s', m);
  m := pg_temp.mv('M06'); assert m.growth_status = 'out_of_stock' and m.stag_status = 'no_stock', format('M06 %s', m);
  m := pg_temp.mv('M08'); assert m.growth_status = 'started' and not m.resumed, format('M08 %s', m);
  m := pg_temp.mv('M09'); assert m.growth_status = 'resumed' and m.resumed, format('M09 %s', m);
  m := pg_temp.mv('M10'); assert m.growth_status = 'stopped', format('M10 %s', m);
  m := pg_temp.mv('M11'); assert m.growth_status = 'no_sales' and m.units_30 = 0, format('M11 %s', m);
  m := pg_temp.mv('M12'); assert m.below_usual and m.usual_monthly > 9, format('M12 below its usual %s', m);
  m := pg_temp.mv('M01'); assert m.below_usual is not true, 'M01 has no earlier history → not "below usual"';

  -- stagnation (stock > 0 and a recorded inbound)
  m := pg_temp.mv('M14');
  assert m.stag_status = 'good' and m.days_since_in = 100 and m.sold_since_in = 50 and m.cover_days <= 60
     and m.last_in_qty = 24, format('M14 good %s', m);
  m := pg_temp.mv('M15'); assert m.stag_status = 'high' and m.sold_since_in = 0, format('M15 nothing since inbound %s', m);
  m := pg_temp.mv('M16'); assert m.stag_status = 'medium' and m.days_no_sale = 40, format('M16 %s', m);
  m := pg_temp.mv('M17'); assert m.stag_status = 'high' and m.days_no_sale = 100, format('M17 %s', m);
  m := pg_temp.mv('M01'); assert m.stag_status = 'mild' and m.cover_days > 60, format('M01 sells, slowly for its stock %s', m);
  m := pg_temp.mv('M18'); assert m.stag_status = 'recent', format('M18 %s', m);
  m := pg_temp.mv('M19'); assert m.stag_status = 'mild', format('M19 <90 days: no sale after 30 days → mild at most %s', m);
  m := pg_temp.mv('M20'); assert m.stag_status = 'mild', format('M20 <90 days: never medium %s', m);
  m := pg_temp.mv('M21'); assert m.stag_status = 'resumed', format('M21 %s', m);
  m := pg_temp.mv('M22'); assert m.stag_status = 'no_transfer' and m.last_in_day is null and m.last_out_day = R - 1,
                            format('M22 only a transfer back from Noon %s', m);
  m := pg_temp.mv('M29'); assert m.stag_status = 'no_barcode', format('M29 %s', m);
  m := pg_temp.mv('M30'); assert m.stag_status = 'no_stock' and m.last_in_day = R - 300, format('M30 zero stock, old inbound %s', m);
  assert m.action = 'راجع التوريد';

  -- the rules never break: zero stock is never stagnant, under 90 days never medium / high, no inbound never judged
  assert not exists (select 1 from public.product_movement where stock_qty = 0 and stag_status in ('mild', 'medium', 'high')),
         'zero stock judged stagnant';
  assert not exists (select 1 from public.product_movement where days_since_in < 90 and stag_status in ('medium', 'high')),
         'under 90 days judged medium / high';
  assert not exists (select 1 from public.product_movement where last_in_day is null and stag_status in ('good', 'mild', 'medium', 'high')),
         'judged without an inbound transfer';
end $$;

-- the engine only writes; members read
select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000f1', false);
set role authenticated;
do $$
declare j jsonb;
begin
  j := public.product_movement('M14');
  assert j->>'stag_label' = 'حركة جيدة' and j->>'barcode' = 'MB14' and jsonb_array_length(j->'transfers') = 1, format('page %s', j);
  -- in the catalog: filters, columns and sorts
  assert exists (select 1 from public.search_products('{"stagnation":"stagnant","q":"M15"}') where stag_status = 'high');
  assert not exists (select 1 from public.search_products('{"stagnation":"stagnant","q":"M14"}'));
  assert exists (select 1 from public.search_products('{"growth":"growing","q":"M01"}') where growth_pct = 60);
  assert not exists (select 1 from public.search_products('{"growth":"growing","q":"M05"}'));
  assert exists (select 1 from public.search_products('{"growth":"declining","q":"M10"}'));
  assert exists (select 1 from public.search_products('{"below_usual":true,"q":"M12"}'));
  assert exists (select 1 from public.search_products('{"stagnation":"not_assessable","q":"M29"}'));
  assert (select stag_status from public.search_products('{"q":"M"}', 1, 0, 'stagnation')) = 'high', 'worst first';
  j := public.movement_summary();
  assert (j->'growth'->>'strong_growth')::int >= 1 and (j->'stagnation'->>'high')::int >= 2, format('summary %s', j);
  begin
    perform public.refresh_movement();
    assert false, 'a member refreshed';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.apply_odoo_noon_transfers('[]');
    assert false, 'a member wrote transfers';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;
select set_config('request.jwt.claim.role', '', false);
select 'MOVEMENT TESTS PASSED';
