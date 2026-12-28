-- Noon Smart Cost Catalog — 0134: notifications of every Noon account, in the one bell (owner, 2026-12-28).
-- A notification raised by ستوركو's checks (its team tasks, its business alerts) carries its account: its own key
-- (so it never takes the place of شوب's notification on the same product number), «[ستوركو]» before the title,
-- and a link «@storeco/…» that opens ستوركو first. Each account's checks close only their own notifications.

alter table public.notifications add column if not exists account_code text not null default 'shop';

-- which account the running code belongs to: the first schema of the search path (an account's copied functions
-- put theirs first). Plain SQL with no search path of its own, so it sees its caller's.
create or replace function app_private.account_of_path() returns text
language sql stable as $$
  select coalesce((select a.code from public.accounts a where a.schema_name = (current_schemas(false))[1]), 'shop')
$$;

create or replace function app_private.notify_push(p_user uuid, p_code text, p_key text, p_title text, p_body text,
                                                   p_link text, p_data jsonb default '{}'::jsonb, p_add boolean default false)
returns void language plpgsql security definer set search_path = public, app_private as $$
declare t public.notify_types; v_acc text := app_private.account_here(); v_name text;
begin
  select * into t from public.notify_types where code = p_code;
  if not found or not t.active or p_user is null then return; end if;
  if not exists (select 1 from public.profiles where id = p_user and active) then return; end if;
  if v_acc <> 'shop' then   -- another Noon account: its own key, its name on the title, its link opens it
    select name_ar into v_name from public.accounts where code = v_acc;
    p_key := v_acc || ':' || p_key;
    p_title := format('[%s] %s', coalesce(v_name, v_acc), p_title);
    p_link := '@' || v_acc || '/' || coalesce(p_link, '');
  end if;
  insert into public.notifications (user_id, code, key, title, body, link, data, account_code)
  values (p_user, p_code, p_key, left(p_title, 300), left(p_body, 1000), p_link, coalesce(p_data, '{}'), v_acc)
  on conflict (user_id, key) where resolved_at is null do update
     set n = case when p_add then public.notifications.n + 1 else public.notifications.n end,
         title = excluded.title, body = excluded.body, data = excluded.data,
         -- the same thing again with nothing new (every tick re-checks): leave it as it is, read stays read
         updated_at = case when p_add or (excluded.title, excluded.body) is distinct from (public.notifications.title, public.notifications.body)
                           then now() else public.notifications.updated_at end,
         seen_at = case when p_add or excluded.title is distinct from public.notifications.title then null else public.notifications.seen_at end,
         emailed_at = case when p_add then null else public.notifications.emailed_at end;
end $$;
revoke all on function app_private.notify_push(uuid, text, text, text, text, text, jsonb, boolean) from public, anon, authenticated;

-- the checks (no signed-in person) close only their own account's notifications; a person's own actions are not limited
create or replace function app_private.notifications_account_guard() returns trigger
language plpgsql as $$
begin
  if new.resolved_at is not null and old.resolved_at is null and auth.uid() is null
     and app_private.account_of_path() <> old.account_code then
    return null;
  end if;
  return new;
end $$;
drop trigger if exists notifications_account_guard on public.notifications;
create trigger notifications_account_guard before update on public.notifications
  for each row execute function app_private.notifications_account_guard();

select app_private.accounts_sync();
