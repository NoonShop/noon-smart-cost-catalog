-- =====================================================================
-- Noon Smart Cost Catalog — 0098: the PC knows its person's days off (2026-12-21)
--
-- The agent decides by itself what is «work time» (the «كنت فين؟» question, screenshots, when to update). It knew
-- the week's work days only: on an official holiday or during an approved leave it still asked «كنت فين؟» and took
-- screenshots as on a work day. Its settings now carry «off_days»: the holidays (HR) and the approved whole-day leaves
-- of the PC's person, from yesterday to 45 days ahead. An older agent ignores the key.
-- =====================================================================

create function app_private.monitor_off_days(p_employee bigint)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(to_char(d, 'YYYY-MM-DD') order by d), '[]')
    from generate_series((now() at time zone 'Africa/Cairo')::date - 1, (now() at time zone 'Africa/Cairo')::date + 45, interval '1 day') g(d0)
   cross join lateral (select g.d0::date d) x
   where exists (select 1 from public.hr_holidays h where h.day = x.d)
      or (p_employee is not null and app_private.monitor_off(p_employee, x.d) is not null)
$$;
revoke all on function app_private.monitor_off_days(bigint) from public, anon, authenticated;

create or replace function app_private.monitor_config(p_device uuid)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('version', md5(s::text), 'settings', s)
    from (select app_private.monitor_policy_for(d.employee_id) || jsonb_build_object('off_days', app_private.monitor_off_days(d.employee_id)) s
            from (select (select employee_id from monitor.devices where id = p_device) employee_id) d) x
$$;
