-- what kinds of problems Noon reports, how often (Noon's own reason labels; counts only)
select coalesce(live::text, '?') as live, i->>'reason' as reason, i->>'subreason' as subreason, left(i->>'description', 90) as description_sample, count(*) as products
from public.noon_listing_status, jsonb_array_elements(issues) i
group by 1, 2, 3, 4 order by products desc limit 40;
select count(*) filter (where content is not null) as with_content_check,
       count(*) filter (where jsonb_array_length(coalesce(content->'problems', '[]')) > 0) as with_content_problems,
       count(*) filter (where live and jsonb_array_length(issues) > 0) as live_with_issues
from public.noon_listing_status;
select e as content_problem, count(*) from public.noon_listing_status, jsonb_array_elements_text(coalesce(content->'problems', '[]')) e group by 1 order by 2 desc limit 25;
select k as content_key, count(*) from public.noon_listing_status, jsonb_object_keys(case when jsonb_typeof(content) = 'object' then content else '{}' end) k group by 1 order by 2 desc;
