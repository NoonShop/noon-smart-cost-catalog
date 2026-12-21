-- =====================================================================
-- Noon Smart Cost Catalog — 0101: «رقيب» which programs and sites count as work (2026-12-21)
--
-- The manager marks a program (EXCEL.EXE) or a word in the window title (youtube) as
-- productive / unproductive; everything else is neutral. A title word wins over the program
-- (chrome.exe on «Noon Seller Center» is work, chrome.exe on «YouTube» is not), the longest
-- matching word wins among title words.
--
--   monitor.app_categories               the list (a few common ones to start with, all editable)
--   app_private.monitor_app_kind         one (app, title) → productive | unproductive | neutral
--   public.monitor_app_categories()      the list, for anyone who may view monitoring
--   public.monitor_app_category_set()    add / change / remove one (monitor_manage), audited
--   public.monitor_apps()                each program now carries minutes per kind
--   public.monitor_productivity()        per employee: active minutes split by kind
--
-- Only active minutes count (idle and suspicious minutes are never "productive").
-- =====================================================================

create table monitor.app_categories (
  id         bigint generated always as identity primary key,
  match      text not null check (match in ('app', 'title')),
  pattern    text not null check (pattern = lower(btrim(pattern)) and length(pattern) between 2 and 80),
  kind       text not null check (kind in ('productive', 'unproductive', 'neutral')),
  updated_at timestamptz not null default now(),
  updated_by uuid references public.profiles(id) on delete set null,
  unique (match, pattern)
);
alter table monitor.app_categories enable row level security;

insert into monitor.app_categories (match, pattern, kind) values
  ('app', 'excel.exe', 'productive'), ('app', 'winword.exe', 'productive'),
  ('title', 'noon seller', 'productive'), ('title', 'odoo', 'productive'),
  ('title', 'youtube', 'unproductive'), ('title', 'facebook', 'unproductive'),
  ('title', 'tiktok', 'unproductive'), ('title', 'instagram', 'unproductive'),
  ('title', 'netflix', 'unproductive');

create function app_private.monitor_app_kind(p_app text, p_title text)
returns text language sql stable security definer set search_path = '' as $$
  select coalesce(
    (select c.kind from monitor.app_categories c
      where c.match = 'title' and p_title is not null and strpos(lower(p_title), c.pattern) > 0
      order by length(c.pattern) desc, c.id limit 1),
    (select c.kind from monitor.app_categories c where c.match = 'app' and c.pattern = lower(p_app)),
    'neutral')
$$;
revoke all on function app_private.monitor_app_kind(text, text) from public, anon, authenticated;

create function public.monitor_app_categories()
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
begin
  perform app_private.monitor_viewer();
  return coalesce((select jsonb_agg(jsonb_build_object('id', id, 'match', match, 'pattern', pattern, 'kind', kind,
                                                       'updated_at', updated_at) order by match, kind, pattern)
                     from monitor.app_categories), '[]');
end $$;

-- p_kind null removes the entry
create function public.monitor_app_category_set(p_match text, p_pattern text, p_kind text)
returns void language plpgsql volatile security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_require('monitor_manage'); v_pattern text := lower(btrim(coalesce(p_pattern, '')));
begin
  if p_match not in ('app', 'title') then raise exception 'النوع لازم يكون برنامج أو كلمة في العنوان' using errcode = '22023'; end if;
  if length(v_pattern) not between 2 and 80 then raise exception 'الاسم لازم يكون من 2 لـ 80 حرف' using errcode = '22023'; end if;
  if p_kind is null then
    delete from monitor.app_categories where match = p_match and pattern = v_pattern;
  elsif p_kind not in ('productive', 'unproductive', 'neutral') then
    raise exception 'التصنيف لازم يكون منتج أو غير منتج أو محايد' using errcode = '22023';
  else
    insert into monitor.app_categories (match, pattern, kind, updated_by) values (p_match, v_pattern, p_kind, v_me)
    on conflict (match, pattern) do update set kind = excluded.kind, updated_at = now(), updated_by = excluded.updated_by;
  end if;
  perform app_private.monitor_audit(v_me, 'app_category_set', p_match || ':' || v_pattern, jsonb_build_object('kind', p_kind));
end $$;

-- the programs, as before, with minutes per kind (a browser can be both work and not)
create or replace function public.monitor_apps(p_from date, p_to date, p_employee bigint default null)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_viewer(); v_scope bigint[] := app_private.monitor_scope(v_me);
begin
  if p_to < p_from or p_to - p_from > 62 then raise exception 'اختار فترة لحد 62 يوم' using errcode = '22023'; end if;
  if p_employee is not null then perform app_private.monitor_check_employee(v_me, p_employee); end if;
  return coalesce((
    with m as (
      select e.id emp, m.app, m.title
        from monitor.employees e
        cross join lateral app_private.monitor_minutes(e.id, app_private.monitor_day_start(p_from), app_private.monitor_day_start(p_to + 1)) m
       where (v_scope is null or e.id = any (v_scope)) and (p_employee is null or e.id = p_employee) and m.state = 'active'),
    g as (select app, title, count(*) n from m group by 1, 2),
    p as (select coalesce(app, '—') app, count(distinct emp)::int employees from m group by 1),
    k as (select g.*, app_private.monitor_app_kind(g.app, g.title) kind from g),
    a as (
      select coalesce(app, '—') app, sum(n)::int minutes,
             (array_agg(distinct left(title, 80)) filter (where title is not null))[1:5] titles,
             coalesce(sum(n) filter (where kind = 'productive'), 0)::int productive,
             coalesce(sum(n) filter (where kind = 'unproductive'), 0)::int unproductive,
             (select c.kind from monitor.app_categories c where c.match = 'app' and c.pattern = lower(min(app))) app_kind
        from k group by coalesce(app, '—') order by 2 desc limit 60)
    select jsonb_agg(jsonb_build_object('app', app, 'minutes', minutes, 'employees', employees, 'titles', titles,
                                        'productive', productive, 'unproductive', unproductive,
                                        'neutral', minutes - productive - unproductive, 'app_kind', app_kind)
                     order by minutes desc) from a join p using (app)), '[]');
end $$;

-- per employee: how much of the active time was work
create function public.monitor_productivity(p_from date, p_to date, p_employee bigint default null)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare v_me uuid := app_private.monitor_viewer(); v_scope bigint[] := app_private.monitor_scope(v_me);
begin
  if p_to < p_from or p_to - p_from > 62 then raise exception 'اختار فترة لحد 62 يوم' using errcode = '22023'; end if;
  if p_employee is not null then perform app_private.monitor_check_employee(v_me, p_employee); end if;
  return coalesce((
    with m as (
      select e.id emp, m.app, m.title
        from monitor.employees e
        cross join lateral app_private.monitor_minutes(e.id, app_private.monitor_day_start(p_from), app_private.monitor_day_start(p_to + 1)) m
       where e.active and (v_scope is null or e.id = any (v_scope)) and (p_employee is null or e.id = p_employee) and m.state = 'active'),
    g as (select emp, app, title, count(*) n from m group by 1, 2, 3),
    k as (select emp, n, app_private.monitor_app_kind(app, title) kind from g),
    s as (select emp, sum(n)::int active,
                 coalesce(sum(n) filter (where kind = 'productive'), 0)::int productive,
                 coalesce(sum(n) filter (where kind = 'unproductive'), 0)::int unproductive
            from k group by emp)
    select jsonb_agg(jsonb_build_object('employee_id', s.emp, 'full_name', e.full_name, 'active', s.active,
                                        'productive', s.productive, 'unproductive', s.unproductive,
                                        'neutral', s.active - s.productive - s.unproductive,
                                        'pct', round(100.0 * s.productive / nullif(s.active, 0)))
                     order by s.productive * 1.0 / nullif(s.active, 0) desc nulls last, e.full_name)
      from s join monitor.employees e on e.id = s.emp), '[]');
end $$;

do $$ declare f text; begin
  foreach f in array array[
      'public.monitor_app_categories()', 'public.monitor_app_category_set(text, text, text)',
      'public.monitor_productivity(date, date, bigint)'] loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated, service_role', f);
  end loop;
end $$;
