-- The server's API refuses UPDATE/DELETE without WHERE (pg-safeupdate); 0081 fixed the two monitor functions that did it,
-- and this keeps every «رقيب» function (agent_*, monitor_*, monitor.*) from doing it again.
\set ON_ERROR_STOP 1
\pset tuples_only on
set client_min_messages = warning;
reset role;

do $$
declare r record; v_bad text := '';
begin
  for r in
    select p.oid::regprocedure fn, m[1] stmt
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace,
           regexp_matches(p.prosrc, '((?:\mupdate\s+[a-z_.]+(?:\s+(?:as\s+)?\w+)?\s+set\M|\mdelete\s+from\s+[a-z_.]+)[^;]*;)', 'gi') m
     where (n.nspname = 'monitor' or p.proname ~ '^(agent|monitor)_')
       and m[1] !~* '\mwhere\M'
  loop
    v_bad := v_bad || format(E'\n  %s: %s', r.fn, left(r.stmt, 80));
  end loop;
  assert v_bad = '', 'UPDATE/DELETE without WHERE (the server refuses these):' || v_bad;
end $$;

select '19y monitor safeupdate: ok';
