-- Tests for 0140: products that aren't live on Noon are kept by the runs that read only the live report.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;
select set_config('request.jwt.claim.role', '', false);
select set_config('request.jwt.claim.sub', '', false);

do $$
declare v_run bigint; res jsonb;
begin
  update public.noon_sync_runs set status = 'completed', finished_at = now() where status = 'running';
  v_run := public.start_noon_sync('manual');
  -- full run: live + not-live report together
  res := public.apply_noon_offers(v_run, '2026-12-29',
    '[{"sku":"NL-LIVE","price":"10","is_active":"true","noon_status":"live"},
      {"sku":"NL-OUT","price":"20","is_active":"true","noon_status":"not_live","stock_fbn_net":"0"}]', true, true);
  assert res->>'new' = '2', format('both in: %s', res);
  -- a live-only run (12:03 / 21:03): the not-live product is not «gone from Noon»
  res := public.apply_noon_offers(v_run, '2026-12-30', '[{"sku":"NL-LIVE","price":"10","is_active":"true","noon_status":"live"}]', true, false);
  assert (select listed from public.noon_offers where sku = 'NL-OUT'), format('not-live kept: %s', res);
  -- a live product missing from a live-only run still is
  res := public.apply_noon_offers(v_run, '2026-12-30', '[{"sku":"NL-OUT","price":"20","is_active":"true","noon_status":"not_live"}]', true, false);
  assert not (select listed from public.noon_offers where sku = 'NL-LIVE'), format('live one gone: %s', res);
  -- the full run sees all: a product in neither report is gone
  res := public.apply_noon_offers(v_run, '2026-12-31', '[{"sku":"NL-LIVE","price":"10","is_active":"true","noon_status":"live"}]', true, true);
  assert not (select listed from public.noon_offers where sku = 'NL-OUT'), format('full run: %s', res);
  perform public.finish_noon_sync(v_run, 'completed', '{"ok":1}');
end $$;
select 'not-live catalog: ok';
