-- =====================================================================
-- Tests for 0101: KPI attendance without a fingerprint, who is on the KPI list, movement_summary with null statuses.
-- Reuses the people of 19zb (e1, e2; e2 punches as KPI-E2).
-- =====================================================================
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
select set_config('request.jwt.claim.role', '', false);

do $$
declare e1 uuid := '00000000-0000-0000-0000-0000000000e1'; e2 uuid := '00000000-0000-0000-0000-0000000000e2';
        v_none uuid := '00000000-0000-0000-0000-0000000000f9'; a jsonb;
        v_from date := date_trunc('month', app_private.cairo_today())::date;
begin
  -- someone who never punched is not measured (not "absent every day")
  if not exists (select 1 from public.hr_employees where profile_id = e1) then
    insert into public.hr_employees (profile_id, code, full_name) values (e1, 'KPI-E1-NONE', 'e1');
  end if;
  update public.hr_employees set active = true, device_sn = null, device_user_id = 'KPI-NO-PUNCH', hire_date = null where profile_id = e1;
  assert app_private.team_attendance(e1, v_from - 60, app_private.cairo_today()) is null, 'no punch ever = not measured';
  -- counting starts at the first punch: e2's first punch is in 19zb's week, the days before it are not absences
  a := app_private.team_attendance(e2, v_from - 60, app_private.cairo_today());
  assert a is not null and (a->>'work_days')::int >= 3, 'e2 is measured from the first punch: ' || a::text;
  assert (select min(punched_at)::date from public.hr_punches where device_user_id = 'KPI-E2')
         >= app_private.cairo_today() - 14, 'the first punch is recent, so 60 days back were not all counted';
  assert (a->>'work_days')::int <= 14, 'days before the first punch are not counted: ' || a::text;

  -- the KPI list: only people who do the team's work
  insert into auth.users (id, email) values (v_none, 'no-team-work@test') on conflict do nothing;
  update public.profiles set active = true, role = 'editor', permissions = array['team_work'] where id = v_none;
  assert not exists (select 1 from app_private.team_kpi_people() where id = v_none), 'allowed but no section and no items: not listed';
  assert exists (select 1 from app_private.team_kpi_people() where id = e2), 'e2 has items: listed';
end $$;

-- the dashboard summary survives a product that was not measured yet
insert into public.product_movement (product_id, growth_status, stag_status)
select id, null, null from public.products where id not in (select product_id from public.product_movement) limit 1;
do $$ declare j jsonb; begin
  j := public.movement_summary();
  assert not (j->'growth') ? '' and jsonb_typeof(j->'stagnation') = 'object', 'summary ok: ' || j::text;
end $$;
-- «فحص المنتجات» works from an empty kept copy inside a read-write call (PostgREST runs stable functions read-only)
do $$ begin
  assert (select provolatile from pg_proc where oid = 'public.products_check_all()'::regprocedure) = 'v', 'products_check_all is volatile';
end $$;
delete from app_private.page_cache;
select set_config('request.jwt.claim.role', 'authenticated', false), set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-0000000000a1', false);
set role authenticated;
do $$ begin assert public.products_check_all() is not null, 'live check from an empty copy'; end $$;
reset role;
select set_config('request.jwt.claim.role', '', false);
\echo 'team KPI fixes tests passed'
