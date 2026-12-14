-- How much the site is used (aggregate counts only — no names, no emails)
select
  (select count(*) from public.profiles) as members,
  (select count(*) from public.profiles where coalesce(active, true)) as active_members,
  (select count(*) from auth.users where last_sign_in_at > now() - interval '7 days') as signed_in_7d,
  (select count(*) from public.team_work_items) as work_items,
  (select count(*) from public.team_work_items where created_at > now() - interval '7 days') as work_items_7d,
  (select count(*) from public.team_work_events where created_at > now() - interval '7 days') as work_events_7d,
  (select count(*) from public.team_tasks where created_at > now() - interval '7 days') as general_tasks_7d,
  (select count(*) from public.cost_history where created_at > now() - interval '7 days' and change_type::text like 'manual%') as manual_cost_edits_7d,
  (select count(*) from public.products) as products,
  (select count(*) from public.products where final_cost is null) as no_cost,
  (select count(*) from public.product_prices where profit_now < 0) as losing_now,
  (select count(*) from public.notifications where created_at > now() - interval '7 days') as notifications_7d,
  (select count(*) from public.notifications where created_at > now() - interval '7 days' and read_at is null) as unread_7d;
