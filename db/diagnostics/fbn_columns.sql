-- the columns Noon's FBN reports have (from the last discovery run; column names only)
select substring(summary_md from '(?s)fbn_inventory.*') is not null as has_fbn, length(summary_md) as len, created_at
from public.noon_discovery_reports order by id desc limit 1;
select regexp_split_to_table(summary_md, E'\n') as line from (select summary_md from public.noon_discovery_reports order by id desc limit 1) s
where summary_md is not null;
