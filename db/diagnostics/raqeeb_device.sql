-- read-only: how each «رقيب» PC is doing today (Cairo): version, last contact, minutes, events, breaks, screenshots, alerts
\pset pager off
\x auto
select now() at time zone 'Africa/Cairo' cairo_now;
select d.hostname, d.agent_version, d.ring, d.status, d.employee_id,
       d.last_seen_at at time zone 'Africa/Cairo' last_seen_cairo, round(extract(epoch from now() - d.last_seen_at) / 60) minutes_ago,
       d.boot_at at time zone 'Africa/Cairo' boot_cairo, d.clock_skew_ms, d.config_sent, d.health, d.health_at at time zone 'Africa/Cairo' health_at
  from monitor.devices d order by d.enrolled_at;
select version, ring, rollout_percent, yanked, created_at at time zone 'Africa/Cairo' created from monitor.releases order by created_at desc limit 3;
-- today's minutes by hour
select d.hostname, to_char(date_trunc('hour', m.minute at time zone 'Africa/Cairo'), 'HH24:MI') at_hour, count(*) minutes,
       count(*) filter (where m.active_seconds > 0 and not m.locked) active, count(*) filter (where m.locked) locked,
       sum(m.mouse_injected + m.keys_injected) injected, count(distinct m.employee_id) employees
  from monitor.activity_minutes m join monitor.devices d on d.id = m.device_id
 where m.minute >= ((now() at time zone 'Africa/Cairo')::date) at time zone 'Africa/Cairo'
 group by 1, 2 order by 1, 2;
select 'apps today' t, m.app, count(*) from monitor.activity_minutes m
 where m.minute >= ((now() at time zone 'Africa/Cairo')::date) at time zone 'Africa/Cairo' group by 2 order by 3 desc limit 8;
select 'events today' t, e.kind, count(*), min(e.at at time zone 'Africa/Cairo') first, max(e.at at time zone 'Africa/Cairo') last,
       max(extract(epoch from e.received_at - e.at))::int max_delay_s
  from monitor.events e where e.at >= ((now() at time zone 'Africa/Cairo')::date) at time zone 'Africa/Cairo' group by 2 order by 3 desc;
select 'breaks today' t, a.kind, a.reason, a.source, a.started_at at time zone 'Africa/Cairo' started, a.ended_at at time zone 'Africa/Cairo' ended, a.auto_ended
  from monitor.away_periods a where a.started_at >= ((now() at time zone 'Africa/Cairo')::date) at time zone 'Africa/Cairo' order by a.started_at;
select 'shots today' t, count(*), count(*) filter (where stored) stored, count(*) filter (where is_black) black,
       min(taken_at at time zone 'Africa/Cairo') first, max(taken_at at time zone 'Africa/Cairo') last
  from monitor.screenshots where taken_at >= ((now() at time zone 'Africa/Cairo')::date) at time zone 'Africa/Cairo';
select 'batches today' t, count(*), sum(minutes) minutes, sum(events) events, sum(rejected) rejected, max(received_at at time zone 'Africa/Cairo') last
  from monitor.batches where received_at >= ((now() at time zone 'Africa/Cairo')::date) at time zone 'Africa/Cairo';
select 'alerts today' t, kind, severity, status, title, started_at at time zone 'Africa/Cairo' started
  from monitor.alerts where day = (now() at time zone 'Africa/Cairo')::date order by started_at;
select 'logs' t, at at time zone 'Africa/Cairo' at, (select string_agg(k, ',') from jsonb_object_keys(files) k) files from monitor.device_logs order by at desc limit 2;
select 'update_failed' t, e.at at time zone 'Africa/Cairo' at, e.data from monitor.events e where e.kind like 'update%' order by e.at desc limit 4;
select 'release 1.0.2' t, r.url, r.size, left(r.sha256, 12) sha from monitor.releases r where r.version = '1.0.2';
