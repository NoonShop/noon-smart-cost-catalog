-- Read-only: 0050 on live data (counts and timings only, no names or ids)
\pset footer off
\pset tuples_only on
\timing on
begin read only;
select 'sections', count(*), count(*) filter (where auto_create) from public.team_sections;
select 'items', count(*) from public.team_work_items;
select 'rules', count(*) from public.team_assign_rules;
select 'hooked', position('team_work_check' in pg_get_functiondef('public.refresh_movement()'::regprocedure)) > 0;
select 'snapshot keys', count(*) from (select jsonb_object_keys(app_private.team_snapshot(id)) from public.products order by id limit 200) x;
select null from (select set_config('request.jwt.claim.role', 'authenticated', false),
       set_config('request.jwt.claim.sub', (select id::text from public.profiles where role = 'admin' and active limit 1), false)) x;
set role authenticated;
select 'info sections', jsonb_array_length(public.team_sections_info()->'sections');
select 'report people', jsonb_array_length(public.team_items_report(now() - interval '30 days', now())->'people');
select 'list', jsonb_array_length(public.team_items_list());
rollback;
