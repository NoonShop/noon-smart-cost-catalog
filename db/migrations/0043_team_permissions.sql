-- =====================================================================
-- Noon Smart Cost Catalog — 0043: «مهام الفريق» permissions in Settings (2026-12-08)
--
-- Three new editor permissions (an admin always has them, a viewer never — a viewer follows everything read-only):
--   team_send   : يبعت مهام للفريق
--   team_work   : يستلم مهام ويشتغل عليها (only these people show up in «لمين؟»)
--   team_manage : يتابع ويدير مهام الفريق — reviews / reassigns / deletes any task, ticks any product
-- Existing editors get team_send + team_work (what they could do in 0042); team_manage only when the admin gives it.
-- =====================================================================

create or replace function app_private.all_permissions()
returns text[] language sql immutable set search_path = '' as $$
  select array['import', 'sync_catalog', 'sync_product', 'edit_details',
               'edit_quantity_discount', 'manual_cost', 'noon_price', 'team_send', 'team_work', 'team_manage']
$$;
revoke all on function app_private.all_permissions() from public, anon, authenticated;

create or replace function app_private.permission_label(p_permission text)
returns text language sql immutable set search_path = '' as $$
  select case p_permission
    when 'import'                 then 'استيراد كتالوج Noon'
    when 'sync_catalog'           then 'مزامنة الكتالوج كله من Odoo'
    when 'sync_product'           then 'مزامنة منتج واحد'
    when 'edit_details'           then 'تعديل بيانات المنتج'
    when 'edit_quantity_discount' then 'تعديل عدد القطع والخصم'
    when 'manual_cost'            then 'التكلفة اليدوية'
    when 'noon_price'             then 'تعديل سعر Noon'
    when 'team_send'              then 'يبعت مهام للفريق'
    when 'team_work'              then 'يستلم مهام ويشتغل عليها'
    when 'team_manage'            then 'يتابع ويدير كل مهام الفريق'
    else p_permission
  end
$$;
revoke all on function app_private.permission_label(text) from public, anon, authenticated;

alter table public.profiles drop constraint profiles_permissions_known;
alter table public.profiles add constraint profiles_permissions_known check (permissions <@ app_private.all_permissions());
alter table public.profiles alter column permissions set default
  array['import', 'sync_catalog', 'sync_product', 'edit_details', 'edit_quantity_discount', 'manual_cost', 'noon_price',
        'team_send', 'team_work'];
-- editors keep what they could do yesterday
update public.profiles set permissions = (select array_agg(distinct x order by x) from unnest(permissions || array['team_send', 'team_work']) x)
 where role = 'editor';

-- admin: everything; editor: the permission; viewer / inactive: no
create or replace function app_private.team_can(p_uid uuid, p_permission text)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.profiles p where p.id = p_uid and p.active
                  and (p.role = 'admin' or (p.role = 'editor' and p_permission = any (p.permissions))))
$$;
revoke all on function app_private.team_can(uuid, text) from public, anon, authenticated;

create or replace function app_private.team_check_assignee(p_to uuid)
returns void language plpgsql stable security definer set search_path = public, app_private as $$
begin
  if not app_private.team_can(p_to, 'team_work') then
    raise exception 'الشخص ده مش معاه صلاحية يستلم مهام' using errcode = '22023';
  end if;
end $$;
revoke all on function app_private.team_check_assignee(uuid) from public, anon, authenticated;

-- the team, with what each one may do in tasks
drop function public.team_task_members();
create function public.team_task_members()
returns table (id uuid, name text, role public.app_role, is_me boolean, can_send boolean, can_work boolean, can_manage boolean)
language plpgsql stable security definer set search_path = public, app_private as $$
begin
  perform app_private.team_actor(false);
  return query
    select p.id, coalesce(nullif(btrim(p.full_name), ''), p.email), p.role, p.id = auth.uid(),
           app_private.team_can(p.id, 'team_send'), app_private.team_can(p.id, 'team_work'), app_private.team_can(p.id, 'team_manage')
      from public.profiles p where p.active
     order by (p.role = 'viewer'), coalesce(nullif(btrim(p.full_name), ''), p.email);
end $$;
revoke all on function public.team_task_members() from public, anon;
grant execute on function public.team_task_members() to authenticated;

create or replace function public.create_team_task(p_to uuid, p_type text, p_items jsonb, p_note text default null,
                                                   p_urgent boolean default false, p_due timestamptz default null)
returns bigint language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid; v_id bigint; v_dup text; v_type text := btrim(coalesce(p_type, ''));
begin
  v_me := app_private.team_actor(true);
  if not app_private.team_can(v_me, 'team_send') then
    raise exception 'ليس لديك صلاحية: %', app_private.permission_label('team_send') using errcode = '42501';
  end if;
  perform app_private.team_check_assignee(p_to);
  if v_type = '' then raise exception 'اكتب المطلوب' using errcode = '22023'; end if;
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

  insert into public.team_tasks (from_user, to_user, type, note, urgent, due_at, status_by)
  values (v_me, p_to, v_type, nullif(btrim(coalesce(p_note, '')), ''), coalesce(p_urgent, false), p_due, v_me)
  returning id into v_id;
  insert into public.team_task_items (task_id, line_no, sku, qty, price, reason)
  select v_id, ord, btrim(x->>'sku'), nullif(btrim(coalesce(x->>'qty', '')), ''), nullif(btrim(coalesce(x->>'price', '')), ''),
         nullif(btrim(coalesce(x->>'reason', '')), '')
    from jsonb_array_elements(coalesce(p_items, '[]')) with ordinality as e(x, ord)
   where nullif(btrim(coalesce(x->>'sku', '')), '') is not null;
  insert into public.team_task_events (task_id, actor, kind, to_user) values (v_id, v_me, 'created', p_to);
  return v_id;
end $$;
revoke all on function public.create_team_task(uuid, text, jsonb, text, boolean, timestamptz) from public, anon;
grant execute on function public.create_team_task(uuid, text, jsonb, text, boolean, timestamptz) to authenticated;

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

create or replace function public.team_task_item_done(p_item_id bigint, p_done boolean)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid; t public.team_tasks;
begin
  v_me := app_private.team_actor(true);
  select tt.* into t from public.team_tasks tt join public.team_task_items i on i.task_id = tt.id where i.id = p_item_id;
  if not found then raise exception 'المنتج ده مش موجود' using errcode = 'P0002'; end if;
  if not (t.to_user = v_me or app_private.team_can(v_me, 'team_manage')) then
    raise exception 'دي مش مهمتك' using errcode = '42501';
  end if;
  if t.status = 'done' then raise exception 'المهمة خلصت' using errcode = '22023'; end if;
  update public.team_task_items set done = coalesce(p_done, false) where id = p_item_id;
  update public.team_tasks set updated_at = now() where id = t.id;
end $$;
revoke all on function public.team_task_item_done(bigint, boolean) from public, anon;
grant execute on function public.team_task_item_done(bigint, boolean) to authenticated;
