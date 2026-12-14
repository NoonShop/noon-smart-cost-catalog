-- Why Noon shows products as not live today (reason counts only)
select coalesce(i->>'reason', '(no reason given)') as reason, coalesce(i->>'subreason', '') as subreason, count(*) as products
  from public.noon_listing_status s
  left join lateral jsonb_array_elements(case when jsonb_typeof(s.issues) = 'array' then s.issues else '[]' end) i on true
 where s.live is false and s.checked_at > now() - interval '1 day'
 group by 1, 2 order by 3 desc limit 15;
select count(*) filter (where is_active is false) as inactive_flag, count(*) filter (where is_active) as active_flag,
       count(*) filter (where error is not null) as with_error
  from public.noon_listing_status where live is false and checked_at > now() - interval '1 day';
select min(checked_at at time zone 'Africa/Cairo') first_check, max(checked_at at time zone 'Africa/Cairo') last_check,
       min(checked_at at time zone 'Africa/Cairo') filter (where live is false) first_down
  from public.noon_listing_status where checked_at > now() - interval '1 day';
