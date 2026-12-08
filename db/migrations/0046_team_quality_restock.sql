-- =====================================================================
-- Noon Smart Cost Catalog — 0046: quality rating + restock tasks that close themselves (2026-12-08)
--
--   * team_tasks.quality (1–5): given when the sender / a team manager approves («اعتمد» with a rating), or later
--     on a finished task («قيّم»). Reports show the average.
--   * Restock tasks («توريد لنون», sent from «قرارات المخزون» → التوريد): each product line carries the packs to send.
--     Every morning after the Odoo transfers are read, a line is ticked once the pieces moved into the Noon store
--     since the task was sent reach packs × pieces-per-pack; when every line is ticked the task closes by itself
--     (logged as «النظام»).
-- =====================================================================

alter table public.team_tasks add column quality smallint check (quality between 1 and 5);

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
  if p_action in ('approve', 'return', 'reopen', 'rate') and not (v_is_from or v_admin) then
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
      if v_body is not null and v_body !~ '^[1-5]$' then raise exception 'التقييم من 1 لـ 5' using errcode = '22023'; end if;
      update public.team_tasks set status = 'done', status_at = now(), status_by = v_me, done_at = now(), updated_at = now(),
                                   quality = v_body::smallint
       where id = p_id;
    when 'rate' then
      if t.status <> 'done' then raise exception 'التقييم بعد ما المهمة تخلص' using errcode = '22023'; end if;
      if v_body is null or v_body !~ '^[1-5]$' then raise exception 'التقييم من 1 لـ 5' using errcode = '22023'; end if;
      update public.team_tasks set quality = v_body::smallint, updated_at = now() where id = p_id;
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


-- restock tasks: tick lines whose goods reached the Noon store, close tasks with every line ticked
create or replace function app_private.team_auto_close_restock()
returns integer language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_closed int := 0; r record;
begin
  update public.team_task_items i set done = true
    from public.team_tasks t, public.products p
   where t.id = i.task_id and t.type = 'توريد لنون' and t.status in ('new', 'doing') and not i.done
     and (t.send_at is null or t.send_at <= now())
     and upper(p.sku) = upper(btrim(i.sku)) and nullif(btrim(p.barcode), '') is not null
     and i.qty ~ '^[0-9]+(\.[0-9]+)?$'
     and (select coalesce(sum(x.qty), 0) from public.odoo_noon_transfers x
           where x.direction = 'in' and btrim(x.barcode) = btrim(p.barcode) and x.done_at >= t.created_at)
         >= i.qty::numeric * greatest(coalesce(p.quantity, 1), 1);
  for r in
    select t.id, t.to_user from public.team_tasks t
     where t.type = 'توريد لنون' and t.status in ('new', 'doing')
       and exists (select 1 from public.team_task_items i where i.task_id = t.id)
       and not exists (select 1 from public.team_task_items i where i.task_id = t.id and not i.done)
  loop
    update public.team_tasks set status = 'done', status_at = now(), status_by = null, done_at = now(), updated_at = now(),
                                 held_ms = held_ms + case when hold_at is not null then (extract(epoch from now() - hold_at) * 1000)::bigint else 0 end,
                                 hold_at = null, hold_reason = null
     where id = r.id;
    insert into public.team_task_events (task_id, actor, kind, body) values (r.id, null, 'auto_done', 'الكميات وصلت مستودع نون');
    v_closed := v_closed + 1;
  end loop;
  return v_closed;
end $$;
revoke all on function app_private.team_auto_close_restock() from public, anon, authenticated;

create or replace function public.refresh_movement()
returns integer language plpgsql security definer set search_path = public, app_private as $$
declare v int;
begin
  perform app_private.require_system();
  perform app_private.refresh_noon_stats();
  perform app_private.refresh_order_sku_map();
  perform app_private.refresh_supply_stats();
  v := app_private.refresh_movement();
  perform app_private.team_auto_close_restock();
  return v;
end $$;
