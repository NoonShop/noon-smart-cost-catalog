-- =====================================================================
-- Noon Smart Cost Catalog — 0101: fixes found by testing the site against a real database (2026-12-21)
--  * KPI attendance: someone who never uses the fingerprint device was counted absent every day.
--    Attendance now counts from the person's first punch; no punch ever = not measured (null).
--  * The team KPI lists only people who do the team's work (a section employee, or given items),
--    not every account allowed to receive tasks (they showed with a score of 0).
--  * movement_summary: a product not yet measured (null status) broke the dashboard summary.
--  * products_check_all (0089) was marked stable, so PostgREST ran it read-only: whenever the kept copy was older
--    than the data, the live check (which makes a temp table) failed and «فحص المنتجات» showed an error.
-- =====================================================================

create or replace function app_private.team_attendance(p uuid, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare e public.hr_employees; sh public.hr_shifts; st public.hr_settings; k jsonb := app_private.team_kpi_opts();
        v_start time; v_grace int; v_days int[]; d date; v_pin text; v_first timestamp; v_since date;
        n_work int := 0; n_abs int := 0; n_late int := 0; v_to date := least(p_to, app_private.cairo_today() - 1);
begin
  select * into e from public.hr_employees where profile_id = p and active;
  if not found then return null; end if;
  select * into sh from public.hr_shifts where id = e.shift_id;
  select * into st from public.hr_settings where id = 1;
  v_start := coalesce(e.custom_start, sh.start_time, time '09:00');
  v_grace := coalesce(e.custom_grace, sh.grace_minutes, 15);
  v_days := coalesce(nullif(e.custom_work_days, '{}'), nullif(sh.work_days, '{}'),
                     array(select x from unnest(array[0, 1, 2, 3, 4, 5, 6]) x where not x = any (coalesce(st.weekend_days, '{5}'))));
  v_pin := coalesce(nullif(btrim(e.device_user_id), ''), e.code);
  -- attendance counts from the person's first fingerprint: someone who never punches (no device) is not "absent"
  select min(pu.punched_at)::date into v_since from public.hr_punches pu
   where pu.device_user_id = v_pin and (e.device_sn is null or pu.device_sn = e.device_sn);
  if v_since is null then return null; end if;
  for d in select g::date from generate_series(greatest(p_from, coalesce(e.hire_date, p_from), v_since), v_to, interval '1 day') g loop
    continue when not extract(dow from d)::int = any (v_days);
    continue when exists (select 1 from public.hr_holidays h where h.day = d);
    continue when exists (select 1 from public.hr_requests r where r.employee_id = e.id and r.status = 'approved'
                            and r.type not in ('late', 'early') and d between r.start_date and r.end_date);
    continue when exists (select 1 from public.hr_exceptions x where x.employee_id = e.id and x.day = d);
    n_work := n_work + 1;
    select min(pu.punched_at) into v_first from public.hr_punches pu
     where pu.device_user_id = v_pin and (e.device_sn is null or pu.device_sn = e.device_sn)
       and pu.punched_at >= d and pu.punched_at < d + 1;
    if v_first is null then
      n_abs := n_abs + 1;
    elsif v_first::time > v_start + make_interval(mins => v_grace)
          and not exists (select 1 from public.hr_requests r where r.employee_id = e.id and r.status = 'approved'
                            and r.type = 'late' and d between r.start_date and r.end_date) then
      n_late := n_late + 1;
    end if;
  end loop;
  return jsonb_build_object('work_days', n_work, 'absent', n_abs, 'late', n_late,
    'score', case when n_work = 0 then null
                  else greatest(0, 100 - n_abs * coalesce((k->>'absence_penalty')::numeric, 10)
                                       - n_late * coalesce((k->>'late_penalty')::numeric, 3)) end);
end $$;
revoke all on function app_private.team_attendance(uuid, date, date) from public, anon, authenticated;

-- one person's KPI between two days (Cairo), from the items closed with evidence
create or replace function app_private.team_kpi_calc(p uuid, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare k jsonb := app_private.team_kpi_opts(); w jsonb; v_a timestamptz; v_b timestamptz; v_cap int; v_days int;
        n_success int; n_unrev int; n_closed_q int; n_first int; n_sub int; n_ontime int; n_better int; n_worse int;
        n_bounced int; n_back int; n_audit_bad int;
        c_ach numeric; c_q numeric; c_t numeric; c_imp numeric; c_att numeric; v_att jsonb; v_sum numeric := 0; v_wsum numeric := 0;
        v_last date := least(p_to, app_private.cairo_today());
begin
  w := k->'weights';
  v_a := (p_from + time '00:00') at time zone 'Africa/Cairo';
  v_b := (p_to + 1 + time '00:00') at time zone 'Africa/Cairo';
  v_cap := coalesce((select sum(m.daily_cap) from public.team_section_members m where m.user_id = p and m.daily_cap is not null),
                    (select team_capacity from public.profiles where id = p), 8);
  -- work days the person could work: the company's calendar, minus official holidays and their own leave
  select count(*) into v_days
    from generate_series(p_from, v_last, interval '1 day') g
   where (app_private.work_hours()->'days') @> to_jsonb(extract(dow from g)::int)
     and not exists (select 1 from public.hr_holidays h where h.day = g::date)
     and not exists (select 1 from public.hr_requests r join public.hr_employees e on e.id = r.employee_id
                      where e.profile_id = p and r.status = 'approved' and r.type in ('annual', 'casual', 'sick', 'unpaid', 'mission')
                        and g::date between r.start_date and r.end_date);
  with done as (
    select i.* from public.team_work_items i
     where i.assignee = p and i.outcome in ('verified', 'unreviewed', 'approved', 'improved', 'not_improved')
       and coalesce(i.confirmed_at, i.closed_at) >= v_a and coalesce(i.confirmed_at, i.closed_at) < v_b)
  select count(*) filter (where outcome in ('verified', 'unreviewed', 'approved', 'improved')),
         count(*) filter (where outcome = 'unreviewed'),
         count(*) filter (where outcome <> 'unreviewed'),
         count(*) filter (where outcome <> 'unreviewed' and returns = 0 and bounces = 0 and audit is distinct from 'bad'),
         count(*) filter (where outcome = 'improved'), count(*) filter (where outcome = 'not_improved'),
         count(*) filter (where audit = 'bad')
    into n_success, n_unrev, n_closed_q, n_first, n_better, n_worse, n_audit_bad from done;
  select count(*), count(*) filter (where on_time) into n_sub, n_ontime from public.team_work_items
   where assignee = p and submitted_at >= v_a and submitted_at < v_b and on_time is not null;
  select count(*) filter (where e.kind = 'bounced'), count(*) filter (where e.kind in ('return', 'escalated'))
    into n_bounced, n_back
    from public.team_work_events e join public.team_work_items i on i.id = e.item_id
   where i.assignee = p and e.created_at >= v_a and e.created_at < v_b;

  c_ach := case when v_days > 0 then least(100, round(n_success * 100.0 / (v_cap * v_days), 1)) end;
  c_q   := case when n_closed_q > 0 then round(n_first * 100.0 / n_closed_q, 1) end;
  c_t   := case when n_sub > 0 then round(n_ontime * 100.0 / n_sub, 1) end;
  c_imp := case when n_better + n_worse > 0 then round(n_better * 100.0 / (n_better + n_worse), 1) end;
  v_att := app_private.team_attendance(p, p_from, p_to);
  c_att := (v_att->>'score')::numeric;
  -- the score: weighted average of the parts that have data
  if c_ach is not null then v_sum := v_sum + c_ach * (w->>'achievement')::numeric; v_wsum := v_wsum + (w->>'achievement')::numeric; end if;
  if c_q   is not null then v_sum := v_sum + c_q   * (w->>'quality')::numeric;     v_wsum := v_wsum + (w->>'quality')::numeric; end if;
  if c_t   is not null then v_sum := v_sum + c_t   * (w->>'on_time')::numeric;     v_wsum := v_wsum + (w->>'on_time')::numeric; end if;
  if c_imp is not null then v_sum := v_sum + c_imp * (w->>'impact')::numeric;      v_wsum := v_wsum + (w->>'impact')::numeric; end if;
  if c_att is not null then v_sum := v_sum + c_att * (w->>'attendance')::numeric;  v_wsum := v_wsum + (w->>'attendance')::numeric; end if;
  return jsonb_build_object(
    'from', p_from, 'to', p_to, 'capacity', v_cap, 'work_days', v_days,
    'achievement', c_ach, 'quality', c_q, 'on_time', c_t, 'impact', c_imp, 'attendance', c_att,
    'score', case when v_wsum > 0 then round(v_sum / v_wsum, 1) end,
    'counts', jsonb_build_object('success', n_success, 'unreviewed', n_unrev, 'first_ok', n_first, 'judged', n_closed_q,
                                 'submitted', n_sub, 'on_time', n_ontime, 'improved', n_better, 'not_improved', n_worse,
                                 'bounced', n_bounced, 'returned', n_back, 'audit_bad', n_audit_bad),
    'hr', v_att);
end $$;
revoke all on function app_private.team_kpi_calc(uuid, date, date) from public, anon, authenticated;

-- today's numbers (no score): what was closed, submitted, returned, what is open and late now
create or replace function app_private.team_kpi_today(p uuid)
returns jsonb language sql stable security definer set search_path = public, app_private as $$
  with b as (select (app_private.cairo_today() + time '00:00') at time zone 'Africa/Cairo' a)
  select jsonb_build_object(
    'closed', (select count(*) from public.team_work_items i, b where i.assignee = p and i.confirmed_at >= b.a
                 and i.outcome in ('verified', 'unreviewed', 'approved', 'improved')),
    'submitted', (select count(*) from public.team_work_items i, b where i.assignee = p and i.submitted_at >= b.a),
    'returned', (select count(*) from public.team_work_events e join public.team_work_items i on i.id = e.item_id, b
                  where i.assignee = p and e.created_at >= b.a and e.kind in ('return', 'escalated', 'bounced')),
    'open', (select count(*) from public.team_work_items i where i.assignee = p and i.status in ('todo', 'doing', 'hold')),
    'waiting', (select count(*) from public.team_work_items i where i.assignee = p and i.status in ('checking', 'waiting', 'review')),
    'late', (select count(*) from public.team_work_items i join public.team_sections s on s.id = i.section_id
              where i.assignee = p and i.status in ('todo', 'doing')
                and case when i.due_at is not null then now() > i.due_at + make_interval(secs => i.held_ms / 1000.0)
                         else app_private.work_ms(coalesce(i.cycle_start, i.assigned_at, i.created_at), now()) - i.held_ms
                              > s.sla_hours::bigint * 3600000 end),
    'capacity', coalesce((select sum(m.daily_cap) from public.team_section_members m where m.user_id = p and m.daily_cap is not null),
                         (select team_capacity from public.profiles where id = p)))
$$;
revoke all on function app_private.team_attendance(uuid, date, date) from public, anon, authenticated;

create or replace function app_private.team_kpi_people()
returns table (id uuid, name text) language sql stable security definer set search_path = public, app_private as $$
  select p.id, coalesce(nullif(btrim(p.full_name), ''), p.email) from public.profiles p
   where p.active and app_private.team_can(p.id, 'team_work')
     -- only people who do the team's work: an employee of a section, or someone who has been given items
     and (exists (select 1 from public.team_section_members m where m.user_id = p.id and m.role = 'employee')
          or exists (select 1 from public.team_work_items i where i.assignee = p.id))
   order by 2
$$;
revoke all on function app_private.team_kpi_people() from public, anon, authenticated;

create or replace function public.movement_summary()
returns jsonb language sql stable security invoker set search_path = public, app_private as $$
  select jsonb_build_object(
    'growth', (select coalesce(jsonb_object_agg(growth_status, n), '{}') from
                (select growth_status, count(*) n from public.product_movement where growth_status is not null group by 1) g),
    'stagnation', (select coalesce(jsonb_object_agg(stag_status, n), '{}') from
                    (select stag_status, count(*) n from public.product_movement where stag_status is not null group by 1) s),
    'below_usual', (select count(*) from public.product_movement where below_usual),
    'ref_day', (select max(ref_day) from public.product_movement),
    'transfers_last', (select max(done_at) from public.odoo_noon_transfers))
$$;
revoke all on function public.movement_summary() from public, anon;
grant execute on function public.movement_summary() to authenticated;

-- «فحص المنتجات»: the live fallback writes a temp table, so the call must not be read-only
alter function public.products_check_all() volatile;
