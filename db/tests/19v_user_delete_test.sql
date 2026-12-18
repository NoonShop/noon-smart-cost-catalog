-- Tests for 0079: a switched-off account can be deleted; its access-log history stays
\set ON_ERROR_STOP 1
set client_min_messages = warning;
insert into auth.users (id, email) values ('00000000-0000-0000-0000-0000000000d1', 'wrong@gmial.com');
insert into public.profiles (id, email, full_name, role, active) values ('00000000-0000-0000-0000-0000000000d1', 'wrong@gmial.com', 'x', 'editor', false)
  on conflict (id) do update set active = false;
insert into public.user_access_log (user_id, email, action, new_value) values ('00000000-0000-0000-0000-0000000000d1', 'wrong@gmial.com', 'invited', '{}');
delete from public.profiles where id = '00000000-0000-0000-0000-0000000000d1';
do $$ begin
  assert not exists (select 1 from public.profiles where id = '00000000-0000-0000-0000-0000000000d1'), 'deleted';
  assert exists (select 1 from public.user_access_log where user_id = '00000000-0000-0000-0000-0000000000d1'), 'history kept';
end $$;
\echo 'user delete tests passed'
