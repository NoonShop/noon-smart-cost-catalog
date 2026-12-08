-- =====================================================================
-- Noon Smart Cost Catalog — 0042: «مهام الفريق» inside the site (2026-12-08)
--
-- The team task board («لوحة أداء الفريق») moves into the site. Members are the site's own users:
--   * admin / editor: send tasks, work on the ones sent to them, comment.
--   * viewer (e.g. the follow-up member): reads everything, changes nothing.
-- A task goes to one person, carries any number of products (SKU | qty | price | reason) and moves
--   new → doing → review → done. «انتظار» stops the clock (held time is added to the deadline), a task can be
--   returned from review, handed to someone else, reopened, or deleted (by its sender while still new, or by an admin).
-- Every step is written to team_task_events (the activity log). All changes go through the functions below.
-- =====================================================================

create table public.team_tasks (
  id             bigint generated always as identity primary key,
  from_user      uuid not null references public.profiles (id),
  to_user        uuid not null references public.profiles (id),
  type           text not null check (length(btrim(type)) between 1 and 80),
  note           text check (length(note) <= 2000),
  urgent         boolean not null default false,
  due_at         timestamptz,
  status         text not null default 'new' check (status in ('new', 'doing', 'review', 'done')),
  hold_reason    text,
  hold_at        timestamptz,
  held_ms        bigint not null default 0,
  returned_count int not null default 0,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  status_at      timestamptz not null default now(),
  status_by      uuid references public.profiles (id),
  done_at        timestamptz
);
create index team_tasks_to_idx on public.team_tasks (to_user) where status <> 'done';
create index team_tasks_done_idx on public.team_tasks (done_at);

create table public.team_task_items (
  id       bigint generated always as identity primary key,
  task_id  bigint not null references public.team_tasks (id) on delete cascade,
  line_no  int not null,
  sku      text not null check (length(btrim(sku)) between 1 and 80),
  qty      text,
  price    text,
  reason   text,
  done     boolean not null default false
);
create index team_task_items_task_idx on public.team_task_items (task_id);
create index team_task_items_sku_idx on public.team_task_items (upper(btrim(sku)));

create table public.team_task_events (
  id         bigint generated always as identity primary key,
  task_id    bigint references public.team_tasks (id) on delete set null,
  actor      uuid references public.profiles (id),
  kind       text not null,
  body       text,
  to_user    uuid references public.profiles (id),
  created_at timestamptz not null default now()
);
create index team_task_events_task_idx on public.team_task_events (task_id);
create index team_task_events_at_idx on public.team_task_events (created_at);

do $$
declare t text;
begin
  foreach t in array array['team_tasks', 'team_task_items', 'team_task_events'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
    execute format('grant select on public.%I to authenticated', t);
    execute format('create policy members_read on public.%I for select to authenticated '
                   'using ((select app_private.is_active_member()))', t);
  end loop;
end $$;

-- ---------- who is acting ----------
-- p_write: admin / editor only (a viewer reads). The engine (no user) can't act on tasks.
create or replace function app_private.team_actor(p_write boolean)
returns uuid language plpgsql volatile security definer set search_path = public, app_private as $$
declare v uuid;
begin
  v := app_private.require_role(case when p_write then array['admin', 'editor']::public.app_role[]
                                     else array['admin', 'editor', 'viewer']::public.app_role[] end);
  if v is null then
    raise exception 'المهام بتتعمل من حساب مستخدم' using errcode = '42501';
  end if;
  return v;
end $$;
revoke all on function app_private.team_actor(boolean) from public, anon, authenticated;

create or replace function app_private.team_check_assignee(p_to uuid)
returns void language plpgsql stable security definer set search_path = public as $$
begin
  if not exists (select 1 from public.profiles where id = p_to and active and role in ('admin', 'editor')) then
    raise exception 'الشخص ده مش عضو شغّال في الفريق (لازم يكون مدير أو محرر)' using errcode = '22023';
  end if;
end $$;
revoke all on function app_private.team_check_assignee(uuid) from public, anon, authenticated;

create or replace function app_private.team_name(p uuid)
returns text language sql stable security definer set search_path = public as $$
  select coalesce(nullif(btrim(full_name), ''), email, 'عضو') from public.profiles where id = p
$$;
revoke all on function app_private.team_name(uuid) from public, anon, authenticated;

-- ---------- the team (active users) ----------
create or replace function public.team_task_members()
returns table (id uuid, name text, role public.app_role, is_me boolean)
language plpgsql stable security definer set search_path = public, app_private as $$
begin
  perform app_private.team_actor(false);
  return query
    select p.id, coalesce(nullif(btrim(p.full_name), ''), p.email), p.role, p.id = auth.uid()
      from public.profiles p where p.active
     order by (p.role = 'viewer'), coalesce(nullif(btrim(p.full_name), ''), p.email);
end $$;
revoke all on function public.team_task_members() from public, anon;
grant execute on function public.team_task_members() to authenticated;

-- ---------- one task as JSON (items with the catalog product, events) ----------
create or replace function app_private.team_task_json(t public.team_tasks)
returns jsonb language sql stable security definer set search_path = public as $$
  select to_jsonb(t) || jsonb_build_object(
    'items', coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'sku', i.sku, 'qty', i.qty, 'price', i.price,
                                                           'reason', i.reason, 'done', i.done,
                                                           'product_name', p.product_name, 'product_sku', p.sku)
                                        order by i.line_no)
                         from public.team_task_items i
                         left join lateral (select pp.product_name, pp.sku from public.products pp
                                             where upper(pp.sku) = upper(btrim(i.sku)) limit 1) p on true
                        where i.task_id = t.id), '[]'),
    'events', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'actor', e.actor, 'kind', e.kind, 'body', e.body,
                                                            'to_user', e.to_user, 'created_at', e.created_at)
                                         order by e.id)
                          from public.team_task_events e where e.task_id = t.id), '[]'))
$$;
revoke all on function app_private.team_task_json(public.team_tasks) from public, anon, authenticated;

-- open tasks + tasks finished in the last p_days days
create or replace function public.team_tasks_list(p_days int default 30)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
begin
  perform app_private.team_actor(false);
  return coalesce((select jsonb_agg(app_private.team_task_json(t) order by t.created_at desc)
                     from public.team_tasks t
                    where t.status <> 'done' or t.done_at > now() - make_interval(days => greatest(1, least(coalesce(p_days, 30), 366)))),
                  '[]');
end $$;
revoke all on function public.team_tasks_list(int) from public, anon;
grant execute on function public.team_tasks_list(int) to authenticated;

-- tasks on one product (for the product page), newest first
create or replace function public.team_tasks_for_sku(p_sku text)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
begin
  perform app_private.team_actor(false);
  return coalesce((select jsonb_agg(x order by x->>'created_at' desc) from (
    select jsonb_build_object('id', t.id, 'type', t.type, 'status', t.status, 'urgent', t.urgent, 'hold_reason', t.hold_reason,
                              'from_user', t.from_user, 'to_user', t.to_user,
                              'from_name', app_private.team_name(t.from_user), 'to_name', app_private.team_name(t.to_user),
                              'created_at', t.created_at, 'done_at', t.done_at, 'due_at', t.due_at,
                              'qty', i.qty, 'price', i.price, 'reason', i.reason, 'item_done', i.done) as x
      from public.team_task_items i join public.team_tasks t on t.id = i.task_id
     where upper(btrim(i.sku)) = upper(btrim(p_sku))
     order by t.created_at desc limit 50) s), '[]');
end $$;
revoke all on function public.team_tasks_for_sku(text) from public, anon;
grant execute on function public.team_tasks_for_sku(text) to authenticated;

-- activity log (newest first)
create or replace function public.team_activity(p_days int default 14)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
begin
  perform app_private.team_actor(false);
  return coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'task_id', e.task_id, 'actor', e.actor, 'kind', e.kind,
                                                       'body', e.body, 'to_user', e.to_user, 'created_at', e.created_at,
                                                       'type', t.type) order by e.id desc)
                     from public.team_task_events e left join public.team_tasks t on t.id = e.task_id
                    where e.created_at > now() - make_interval(days => greatest(1, least(coalesce(p_days, 14), 366)))), '[]');
end $$;
revoke all on function public.team_activity(int) from public, anon;
grant execute on function public.team_activity(int) to authenticated;

-- ---------- send a task ----------
-- p_items: [{sku, qty, price, reason}]. The same product can't be sent twice to the same person for the same
-- job while that task is still open (it's already on their list).
create or replace function public.create_team_task(p_to uuid, p_type text, p_items jsonb, p_note text default null,
                                                   p_urgent boolean default false, p_due timestamptz default null)
returns bigint language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid; v_id bigint; v_dup text; v_type text := btrim(coalesce(p_type, ''));
begin
  v_me := app_private.team_actor(true);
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

-- ---------- work on a task ----------
-- start / submit (for review) / done / approve / return / hold / resume / reassign / reopen / comment / delete
create or replace function public.team_task_action(p_id bigint, p_action text, p_body text default null, p_to uuid default null)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare
  v_me uuid; t public.team_tasks; v_admin boolean; v_body text := nullif(btrim(coalesce(p_body, '')), '');
  v_is_to boolean; v_is_from boolean; v_held bigint;
begin
  v_me := app_private.team_actor(true);
  select * into t from public.team_tasks where id = p_id for update;
  if not found then raise exception 'المهمة دي مش موجودة' using errcode = 'P0002'; end if;
  v_admin := exists (select 1 from public.profiles where id = v_me and role = 'admin');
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
      raise exception 'المسح للي بعت المهمة وهي لسه جديدة، أو للمدير' using errcode = '42501';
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
    raise exception 'المراجعة للي بعت المهمة أو للمدير' using errcode = '42501';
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

-- tick a product inside a task (the person doing it, or an admin)
create or replace function public.team_task_item_done(p_item_id bigint, p_done boolean)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid; t public.team_tasks;
begin
  v_me := app_private.team_actor(true);
  select tt.* into t from public.team_tasks tt join public.team_task_items i on i.task_id = tt.id where i.id = p_item_id;
  if not found then raise exception 'المنتج ده مش موجود' using errcode = 'P0002'; end if;
  if not (t.to_user = v_me or exists (select 1 from public.profiles where id = v_me and role = 'admin')) then
    raise exception 'دي مش مهمتك' using errcode = '42501';
  end if;
  if t.status = 'done' then raise exception 'المهمة خلصت' using errcode = '22023'; end if;
  update public.team_task_items set done = coalesce(p_done, false) where id = p_item_id;
  update public.team_tasks set updated_at = now() where id = t.id;
end $$;
revoke all on function public.team_task_item_done(bigint, boolean) from public, anon;
grant execute on function public.team_task_item_done(bigint, boolean) to authenticated;
