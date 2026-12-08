-- =====================================================================
-- Noon Smart Cost Catalog — 0044: scheduled team tasks (2026-12-08)
--
-- «إمتى تتبعت؟»: a task can be sent now or at a time the sender picks (up to 90 days ahead).
-- Until then it waits on the sender's side: the person it goes to doesn't have it on their list yet, its clock hasn't
-- started (the deadline counts from send_at), and only comments / «ابعتها دلوقتي» / delete apply to it.
-- =====================================================================

alter table public.team_tasks add column send_at timestamptz;
create index team_tasks_send_at_idx on public.team_tasks (send_at) where send_at is not null;


drop function public.create_team_task(uuid, text, jsonb, text, boolean, timestamptz);
create function public.create_team_task(p_to uuid, p_type text, p_items jsonb, p_note text default null,
                                       p_urgent boolean default false, p_due timestamptz default null,
                                       p_send_at timestamptz default null)
returns bigint language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid; v_id bigint; v_dup text; v_type text := btrim(coalesce(p_type, ''));
begin
  v_me := app_private.team_actor(true);
  if not app_private.team_can(v_me, 'team_send') then
    raise exception 'ليس لديك صلاحية: %', app_private.permission_label('team_send') using errcode = '42501';
  end if;
  perform app_private.team_check_assignee(p_to);
  if v_type = '' then raise exception 'اكتب المطلوب' using errcode = '22023'; end if;
  if p_send_at is not null and p_send_at > now() + interval '90 days' then
    raise exception 'الجدولة لحد 90 يوم قدام بس' using errcode = '22023';
  end if;
  if p_send_at is not null and p_due is not null and p_due < p_send_at then
    raise exception 'ميعاد «مطلوبة قبل» لازم يكون بعد ميعاد الإرسال' using errcode = '22023';
  end if;
  if p_items is not null and jsonb_typeof(p_items) <> 'array' then raise exception 'المنتجات لازم تكون قايمة' using errcode = '22023'; end if;
  if jsonb_array_length(coalesce(p_items, '[]')) > 500 then raise exception 'أقصى عدد 500 منتج في المهمة' using errcode = '22023'; end if;
  if jsonb_array_length(coalesce(p_items, '[]')) = 0 and nullif(btrim(coalesce(p_note, '')), '') is null then
    raise exception 'ضيف منتج واحد على الأقل أو اكتب ملاحظة' using errcode = '22023';
  end if;
  select string_agg(distinct upper(btrim(x->>'sku')), '، ') into v_dup
    from jsonb_array_elements(coalesce(p_items, '[]')) x
    join public.team_task_items i on upper(btrim(i.sku)) = upper(btrim(x->>'sku'))
    join public.team_tasks t on t.id = i.task_id
   where t.to_user = p_to and t.type = v_type and t.status <> 'done';
  if v_dup is not null then
    raise exception 'نفس المهمة لسه مفتوحة عند %: %', app_private.team_name(p_to), v_dup using errcode = '23505';
  end if;

  insert into public.team_tasks (from_user, to_user, type, note, urgent, due_at, status_by, send_at)
  values (v_me, p_to, v_type, nullif(btrim(coalesce(p_note, '')), ''), coalesce(p_urgent, false), p_due, v_me,
          case when p_send_at > now() then p_send_at end)
  returning id into v_id;
  insert into public.team_task_items (task_id, line_no, sku, qty, price, reason)
  select v_id, ord, btrim(x->>'sku'), nullif(btrim(coalesce(x->>'qty', '')), ''), nullif(btrim(coalesce(x->>'price', '')), ''),
         nullif(btrim(coalesce(x->>'reason', '')), '')
    from jsonb_array_elements(coalesce(p_items, '[]')) with ordinality as e(x, ord)
   where nullif(btrim(coalesce(x->>'sku', '')), '') is not null;
  insert into public.team_task_events (task_id, actor, kind, to_user, body)
  values (v_id, v_me, 'created', p_to, case when p_send_at > now() then to_char(p_send_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') end);
  return v_id;
end $$;
revoke all on function public.create_team_task(uuid, text, jsonb, text, boolean, timestamptz, timestamptz) from public, anon;
grant execute on function public.create_team_task(uuid, text, jsonb, text, boolean, timestamptz, timestamptz) to authenticated;

create or replace function public.team_task_action(p_id bigint, p_action text, p_body text default null, p_to uuid default null)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare
  v_me uuid; t public.team_tasks; v_admin boolean; v_body text := nullif(btrim(coalesce(p_body, '')), '');
  v_is_to boolean; v_is_from boolean; v_held bigint;
begin
  v_me := app_private.team_actor(true);
  select * into t from public.team_tasks where id = p_id for update;
  if not found then raise exception 'المهمة دي مش موجودة' using errcode = 'P0002'; end if;
  v_admin := app_private.team_can(v_me, 'team_manage');   -- admin, or an editor allowed to manage the team's tasks
  v_is_to := t.to_user = v_me; v_is_from := t.from_user = v_me;
  v_held := t.held_ms + case when t.hold_at is not null then (extract(epoch from now() - t.hold_at) * 1000)::bigint else 0 end;

  if p_action = 'comment' then
    if v_body is null then raise exception 'اكتب التعليق' using errcode = '22023'; end if;
    insert into public.team_task_events (task_id, actor, kind, body) values (p_id, v_me, 'comment', left(v_body, 2000));
    update public.team_tasks set updated_at = now() where id = p_id;
    return;
  end if;

  if p_action = 'delete' then
    if not (v_admin or (v_is_from and t.status = 'new')) then
      raise exception 'المسح للي بعت المهمة وهي لسه جديدة، أو لمتابع الفريق' using errcode = '42501';
    end if;
    insert into public.team_task_events (task_id, actor, kind, body, to_user)
    values (null, v_me, 'deleted', t.type || coalesce(' — ' || v_body, ''), t.to_user);
    delete from public.team_tasks where id = p_id;
    return;
  end if;

  -- a scheduled task (not sent yet): only its sender / a team manager can send it now, edit nothing else
  if t.send_at is not null and t.send_at > now() then
    if p_action = 'send_now' and (v_is_from or v_admin) then
      update public.team_tasks set send_at = null, created_at = now(), status_at = now(), updated_at = now() where id = p_id;
      insert into public.team_task_events (task_id, actor, kind, to_user) values (p_id, v_me, 'send_now', t.to_user);
      return;
    end if;
    raise exception 'المهمة دي لسه مجدولة ومتبعتتش' using errcode = '22023';
  end if;
  if p_action = 'send_now' then raise exception 'المهمة اتبعتت فعلًا' using errcode = '22023'; end if;

  if p_action in ('start', 'submit', 'hold', 'resume') and not (v_is_to or v_admin) then
    raise exception 'دي مش مهمتك' using errcode = '42501';
  end if;
  if p_action in ('approve', 'return', 'reopen') and not (v_is_from or v_admin) then
    raise exception 'المراجعة للي بعت المهمة أو لمتابع الفريق' using errcode = '42501';
  end if;
  if p_action in ('done', 'reassign') and not (v_is_to or v_is_from or v_admin) then
    raise exception 'دي مش مهمتك' using errcode = '42501';
  end if;

  case p_action
    when 'start' then
      if t.status <> 'new' then raise exception 'المهمة مش جديدة' using errcode = '22023'; end if;
      update public.team_tasks set status = 'doing', status_at = now(), status_by = v_me, updated_at = now() where id = p_id;
    when 'submit' then
      if t.status not in ('new', 'doing') then raise exception 'المهمة مش شغالة' using errcode = '22023'; end if;
      update public.team_tasks set status = 'review', status_at = now(), status_by = v_me, updated_at = now(),
                                   held_ms = v_held, hold_at = null, hold_reason = null where id = p_id;
    when 'done' then
      if t.status = 'done' then raise exception 'المهمة خلصت قبل كده' using errcode = '22023'; end if;
      update public.team_tasks set status = 'done', status_at = now(), status_by = v_me, done_at = now(), updated_at = now(),
                                   held_ms = v_held, hold_at = null, hold_reason = null where id = p_id;
    when 'approve' then
      if t.status <> 'review' then raise exception 'المهمة مش مستنية مراجعة' using errcode = '22023'; end if;
      update public.team_tasks set status = 'done', status_at = now(), status_by = v_me, done_at = now(), updated_at = now()
       where id = p_id;
    when 'return' then
      if t.status <> 'review' then raise exception 'المهمة مش مستنية مراجعة' using errcode = '22023'; end if;
      if v_body is null then raise exception 'اكتب إيه اللي محتاج يتعدل' using errcode = '22023'; end if;
      update public.team_tasks set status = 'doing', status_at = now(), status_by = v_me, updated_at = now(),
                                   returned_count = returned_count + 1 where id = p_id;
    when 'hold' then
      if t.status not in ('new', 'doing') then raise exception 'الانتظار للمهام المفتوحة بس' using errcode = '22023'; end if;
      if t.hold_at is not null then raise exception 'المهمة في الانتظار فعلًا' using errcode = '22023'; end if;
      if v_body is null then raise exception 'اختار سبب الانتظار' using errcode = '22023'; end if;
      update public.team_tasks set hold_at = now(), hold_reason = left(v_body, 200), updated_at = now() where id = p_id;
    when 'resume' then
      if t.hold_at is null then raise exception 'المهمة مش في الانتظار' using errcode = '22023'; end if;
      update public.team_tasks set held_ms = v_held, hold_at = null, hold_reason = null, updated_at = now() where id = p_id;
      v_body := coalesce(v_body, round(extract(epoch from now() - t.hold_at) / 60)::text || ' دقيقة');
    when 'reassign' then
      if t.status = 'done' then raise exception 'المهمة خلصت' using errcode = '22023'; end if;
      if p_to is null or p_to = t.to_user then raise exception 'اختار حد تاني' using errcode = '22023'; end if;
      perform app_private.team_check_assignee(p_to);
      update public.team_tasks set to_user = p_to, status = 'new', status_at = now(), status_by = v_me, updated_at = now(),
                                   held_ms = v_held, hold_at = null, hold_reason = null where id = p_id;
    when 'reopen' then
      if t.status <> 'done' then raise exception 'المهمة مفتوحة أصلًا' using errcode = '22023'; end if;
      update public.team_tasks set status = 'doing', status_at = now(), status_by = v_me, done_at = null, updated_at = now()
       where id = p_id;
    else
      raise exception 'إجراء مش معروف: %', p_action using errcode = '22023';
  end case;
  insert into public.team_task_events (task_id, actor, kind, body, to_user)
  values (p_id, v_me, p_action, left(v_body, 2000), case when p_action = 'reassign' then p_to end);
end $$;
revoke all on function public.team_task_action(bigint, text, text, uuid) from public, anon;
grant execute on function public.team_task_action(bigint, text, text, uuid) to authenticated;
