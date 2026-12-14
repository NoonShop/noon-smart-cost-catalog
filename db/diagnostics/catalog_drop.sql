-- Today's short catalog report: is Noon really showing those products? (counts only)
select count(*) filter (where o.listed) as listed_now, count(*) filter (where not o.listed) as unlisted_now,
       count(*) filter (where not o.listed and o.updated_at > now() - interval '1 day') as unlisted_today
  from public.noon_offers o;
select count(*) filter (where s.live) as live_by_offer_api, count(*) filter (where s.live is false) as not_live,
       count(*) filter (where s.checked_at > now() - interval '1 day') as checked_today
  from public.noon_listing_status s;
select count(*) as unlisted_today_but_live_by_offer_api
  from public.noon_offers o join public.noon_listing_status s on upper(s.sku) = upper(o.sku)
 where not o.listed and o.updated_at > now() - interval '1 day' and s.live;
select count(*) as notifications_today_not_live from public.notifications
 where created_at > now() - interval '14 hours' and code ilike '%live%';
