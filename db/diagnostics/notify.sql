-- Read-only: notifications by kind (counts only)
\pset footer off
begin read only;
select n.code, count(*) filter (where resolved_at is null) open, count(*) filter (where emailed_at is null and resolved_at is null) not_emailed,
       count(distinct user_id) people
  from public.notifications n group by 1 order by 1;
select count(*) filter (where coalesce(email, '') like '%@%') with_email, count(*) active from public.profiles where active;
rollback;
