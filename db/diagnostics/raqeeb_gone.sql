-- read-only: the trial PC stopped on 2026-12-21 at about 19:23 — what it said and did in its last hours
\pset pager off
select 'commands' t, c.kind, c.created_at at time zone 'Africa/Cairo' created, c.delivered_at at time zone 'Africa/Cairo' delivered,
       c.done_at at time zone 'Africa/Cairo' done, c.ok, c.result, p.full_name by_who
  from monitor.commands c left join public.profiles p on p.id = c.created_by order by c.created_at desc limit 12;
select 'events 21-22/12' t, e.kind, count(*), min(e.at at time zone 'Africa/Cairo') first, max(e.at at time zone 'Africa/Cairo') last
  from monitor.events e where e.at >= '2026-12-21 12:00+02' group by e.kind order by 4 desc;
select 'last minutes' t, m.minute at time zone 'Africa/Cairo' at_min, m.locked, m.mouse + m.keys input, m.app, left(m.title, 70) title
  from monitor.activity_minutes m order by m.minute desc limit 25;
select 'last batches' t, received_at at time zone 'Africa/Cairo' received, minutes, events, rejected from monitor.batches order by received_at desc limit 8;
select 'alerts since 21/12' t, kind, severity, status, title, started_at at time zone 'Africa/Cairo' started
  from monitor.alerts where day >= '2026-12-21' order by started_at desc limit 20;
select 'audit since 21/12' t, a.action, a.target, a.at at time zone 'Africa/Cairo' at, left(a.detail::text, 120) detail
  from monitor.audit_log a where a.at >= '2026-12-21' order by a.at desc limit 20;
select 'event kinds ever' t, kind, count(*), max(at at time zone 'Africa/Cairo') last from monitor.events group by kind order by 4 desc;
