-- =====================================================================
-- Noon Smart Cost Catalog — 0045: team task reports, archive, log by date, capacity (2026-12-08)
--
--   * profiles.team_capacity: how many open tasks a member can carry (default 8); admins / team managers set it.
--   * team_tasks_between(from, to): every task sent or finished in a period, plus the ones still open
--     (reports «التقارير» and the archive «الأرشيف»). Up to 400 days.
--   * team_activity_range(from, to): the activity log for any period (filters «من / لحد»).
-- =====================================================================

alter table public.profiles add column team_capacity int not null default 8 check (team_capacity between 1 and 200);

drop function public.team_task_members();
create function public.team_task_members()
returns table (id uuid, name text, role public.app_role, is_me boolean, can_send boolean, can_work boolean, can_manage boolean,
               capacity int)
language plpgsql stable security definer set search_path = public, app_private as $$
begin
  perform app_private.team_actor(false);
  return query
    select p.id, coalesce(nullif(btrim(p.full_name), ''), p.email), p.role, p.id = auth.uid(),
           app_private.team_can(p.id, 'team_send'), app_private.team_can(p.id, 'team_work'), app_private.team_can(p.id, 'team_manage'),
           p.team_capacity
      from public.profiles p where p.active
     order by (p.role = 'viewer'), coalesce(nullif(btrim(p.full_name), ''), p.email);
end $$;
revoke all on function public.team_task_members() from public, anon;
grant execute on function public.team_task_members() to authenticated;

create or replace function public.set_team_capacity(p_user uuid, p_capacity int)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid;
begin
  v_me := app_private.team_actor(true);
  if not app_private.team_can(v_me, 'team_manage') then
    raise exception 'ليس لديك صلاحية: %', app_private.permission_label('team_manage') using errcode = '42501';
  end if;
  if p_capacity is null or p_capacity not between 1 and 200 then
    raise exception 'الطاقة من 1 لـ 200 مهمة' using errcode = '22023';
  end if;
  update public.profiles set team_capacity = p_capacity, updated_at = now() where id = p_user and active;
  if not found then raise exception 'المستخدم غير موجود' using errcode = 'P0002'; end if;
end $$;
revoke all on function public.set_team_capacity(uuid, int) from public, anon;
grant execute on function public.set_team_capacity(uuid, int) to authenticated;

create or replace function public.team_tasks_between(p_from timestamptz, p_to timestamptz)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
begin
  perform app_private.team_actor(false);
  if p_from is null or p_to is null or p_to < p_from then raise exception 'الفترة غلط' using errcode = '22023'; end if;
  if p_to - p_from > interval '400 days' then raise exception 'أقصى فترة 400 يوم' using errcode = '22023'; end if;
  return coalesce((select jsonb_agg(app_private.team_task_json(t) order by t.created_at desc)
                     from public.team_tasks t
                    where coalesce(t.send_at, t.created_at) between p_from and p_to
                       or t.done_at between p_from and p_to
                       or (t.status <> 'done' and coalesce(t.send_at, t.created_at) <= p_to)), '[]');
end $$;
revoke all on function public.team_tasks_between(timestamptz, timestamptz) from public, anon;
grant execute on function public.team_tasks_between(timestamptz, timestamptz) to authenticated;

create or replace function public.team_activity_range(p_from timestamptz, p_to timestamptz)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
begin
  perform app_private.team_actor(false);
  if p_from is null or p_to is null or p_to < p_from then raise exception 'الفترة غلط' using errcode = '22023'; end if;
  if p_to - p_from > interval '400 days' then raise exception 'أقصى فترة 400 يوم' using errcode = '22023'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'task_id', e.task_id, 'actor', e.actor, 'kind', e.kind,
                                                       'body', e.body, 'to_user', e.to_user, 'created_at', e.created_at,
                                                       'type', t.type, 'task_from', t.from_user, 'task_to', t.to_user)
                                    order by e.id desc)
                     from public.team_task_events e left join public.team_tasks t on t.id = e.task_id
                    where e.created_at between p_from and p_to), '[]');
end $$;
revoke all on function public.team_activity_range(timestamptz, timestamptz) from public, anon;
grant execute on function public.team_activity_range(timestamptz, timestamptz) to authenticated;
