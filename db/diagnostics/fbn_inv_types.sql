-- the inventory_type values seen in the FBN detail report sample (discovery run; the type labels only)
with r as (select report from public.noon_discovery_reports order by id desc limit 1)
select jsonb_path_query(report, 'strict $.**.inventory_type') #>> '{}' as inventory_type, count(*)
from r group by 1 order by 2 desc;
