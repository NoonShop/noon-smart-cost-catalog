-- Column names of each Noon report from discovery runs (names only, no values)
select distinct on (e->>'code') e->>'code' report,
       array_to_string(array(select jsonb_array_elements_text(e->'main'->'columns')), ', ') columns
  from public.noon_discovery_reports r, jsonb_array_elements(r.report->'categories') e
 where jsonb_typeof(e->'main'->'columns') = 'array'
 order by e->>'code', r.id desc;
