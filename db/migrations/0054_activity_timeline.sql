-- =====================================================================
-- Noon Smart Cost Catalog — 0054: «آخر التحديثات» as a 24-hour timeline (2026-12-09)
--
-- One read for the dashboard: everything that ran in the last hours, on lanes —
--   noon    the Noon syncs (full, sales catch-up, history); single-product refreshes grouped per hour
--   odoo    the Odoo cost refreshes
--   import  catalog imports from a file
--   backup  the backups (admins only)
--   alerts  new notifications per hour (one row per thing, not per person)
-- plus the team's work per hour (items confirmed, tasks finished, and actions taken).
-- Titles and details are written here in the site's Arabic, so the page only draws.
-- =====================================================================

create or replace function public.activity_timeline(p_hours int default 24)
returns jsonb language plpgsql stable security definer set search_path = public, app_private as $$
declare
  v_from timestamptz;
  v_admin boolean;
begin
  if not app_private.is_active_member() then raise exception 'ليس لديك صلاحية لهذه العملية' using errcode = '42501'; end if;
  v_from := date_trunc('hour', now()) - make_interval(hours => greatest(6, least(coalesce(p_hours, 24), 168)) - 1);
  v_admin := app_private.has_role(array['admin']::public.app_role[]);
  return jsonb_build_object(
    'now', now(),
    'from', v_from,
    'events', coalesce((select jsonb_agg(e order by e->>'at') from (
      -- Noon: the scheduled / manual / history runs
      select jsonb_build_object('lane', 'noon', 'at', r.started_at, 'end', r.finished_at, 'status', r.status,
        'title', case when r.trigger = 'backfill' then 'سحب تاريخ مبيعات نون'
                      when r.counts ? 'only' then 'قراية مبيعات نون'
                      else 'مزامنة نون الكاملة' end
                 || case when r.trigger = 'manual' then ' (يدوي)' else '' end,
        'detail', case when r.status = 'failed' then coalesce(left(r.error, 160), 'فشلت')
                       when r.status = 'running' then 'شغالة دلوقتي…'
                       when r.counts ? 'only' then coalesce(to_char((r.counts->'sales'->>'rows')::numeric, 'FM999,999,999') || ' سطر مبيعات', 'خلصت')
                       else concat_ws(' · ',
                              (r.counts->'catalog'->>'new') || ' منتج جديد',
                              (r.counts->'catalog'->'products'->>'updated') || ' محدّث',
                              case when r.counts->'sales' ? 'rows' then to_char((r.counts->'sales'->>'rows')::numeric, 'FM999,999,999') || ' سطر مبيعات' end)
                  end) e
        from public.noon_sync_runs r
       where r.trigger <> 'product' and coalesce(r.finished_at, now()) >= v_from
      union all
      -- Noon: single-product refreshes, one mark per hour
      select jsonb_build_object('lane', 'noon', 'at', min(r.started_at), 'end', max(r.finished_at),
        'status', case when bool_or(r.status = 'running') then 'running' when bool_or(r.status = 'failed') then 'warn' else 'completed' end,
        'title', case when count(*) = 1 then 'تحديث منتج من نون' else 'تحديث ' || count(*) || ' منتجات من نون' end,
        'detail', case when count(*) filter (where r.status = 'failed') > 0
                       then count(*) filter (where r.status = 'failed') || ' منهم فشل' else 'من صفحة المنتج' end)
        from public.noon_sync_runs r
       where r.trigger = 'product' and r.started_at >= v_from
       group by date_trunc('hour', r.started_at)
      union all
      -- Odoo cost refreshes (the whole catalog; single products are grouped like Noon's)
      select jsonb_build_object('lane', 'odoo', 'at', c.started_at, 'end', c.finished_at, 'status', c.status,
        'title', 'تحديث التكلفة من Odoo' || case c.trigger::text when 'scheduled' then '' else ' (يدوي)' end,
        'detail', case when c.status = 'failed' then coalesce(left(c.error_message, 160), 'فشل')
                       when c.status = 'running' then 'شغال دلوقتي…'
                       else coalesce(c.counts->>'cost_updated', '0') || ' تكلفة جديدة · ' || coalesce(c.counts->>'review', '0') || ' تحتاج مراجعة' end)
        from public.cost_runs c
       where c.scope_sku is null and coalesce(c.finished_at, now()) >= v_from
      union all
      select jsonb_build_object('lane', 'odoo', 'at', min(c.started_at), 'end', max(c.finished_at),
        'status', case when bool_or(c.status = 'running') then 'running' when bool_or(c.status = 'failed') then 'warn' else 'completed' end,
        'title', case when count(*) = 1 then 'تكلفة منتج من Odoo' else 'تكلفة ' || count(*) || ' منتجات من Odoo' end,
        'detail', string_agg(distinct c.scope_sku, '، '))
        from public.cost_runs c
       where c.scope_sku is not null and c.started_at >= v_from
       group by date_trunc('hour', c.started_at)
      union all
      -- imports
      select jsonb_build_object('lane', 'import', 'at', i.started_at, 'end', i.finished_at,
        'status', case when i.status = 'completed' and i.error_count > 0 then 'warn' else i.status::text end,
        'title', 'استيراد ' || coalesce(i.file_name, i.source::text),
        'detail', i.new_count || ' جديد · ' || i.updated_count || ' محدّث' || case when i.error_count > 0 then ' · ' || i.error_count || ' أخطاء' else '' end)
        from public.import_runs i
       where coalesce(i.finished_at, now()) >= v_from
      union all
      -- backups (admins only)
      select jsonb_build_object('lane', 'backup', 'at', coalesce(b.started_at, b.requested_at), 'end', b.finished_at,
        'status', case b.status when 'success' then (case when b.on_drive then 'completed' else 'warn' end)
                                when 'failed' then 'failed' else 'running' end,
        'title', 'نسخة احتياطية',
        'detail', case when b.status = 'success' then concat_ws(' · ', case when b.size_bytes > 0 then to_char(b.size_bytes / 1048576.0, 'FM9990.0') || ' ميجا' end,
                                                         case when b.on_drive then 'على Google Drive' else 'على GitHub بس' end)
                       when b.status = 'failed' then coalesce(left(b.message, 160), 'فشلت') else 'شغالة دلوقتي…' end)
        from public.db_backups b
       where v_admin and coalesce(b.finished_at, now()) >= v_from
      union all
      -- new alerts, one mark per hour
      select jsonb_build_object('lane', 'alerts', 'at', min(x.created_at), 'end', null,
        'status', 'info',
        'title', case when count(*) = 1 then 'تنبيه جديد' else count(*) || ' تنبيهات جديدة' end,
        'detail', (select string_agg(t.label || case when y.n > 1 then ' (' || y.n || ')' else '' end, '، ' order by y.n desc)
                     from (select z.code, count(*) n from (select distinct n2.code, n2.key from public.notifications n2
                            where date_trunc('hour', n2.created_at) = date_trunc('hour', min(x.created_at))) z group by z.code) y
                     join public.notify_types t on t.code = y.code))
        from (select distinct on (n.code, n.key) n.code, n.key, n.created_at from public.notifications n
               where n.created_at >= v_from order by n.code, n.key, n.created_at) x
       group by date_trunc('hour', x.created_at)
    ) s(e)), '[]'::jsonb),
    -- the team, per hour
    'team', coalesce((select jsonb_agg(jsonb_build_object('at', h.at, 'done', h.done, 'acts', h.acts) order by h.at) from (
      select hr at,
             (select count(*) from public.team_work_items w where w.confirmed_at >= hr and w.confirmed_at < hr + interval '1 hour')
           + (select count(*) from public.team_tasks t where t.done_at >= hr and t.done_at < hr + interval '1 hour') done,
             (select count(*) from public.team_work_events e where e.actor is not null and e.created_at >= hr and e.created_at < hr + interval '1 hour')
           + (select count(*) from public.team_task_events e where e.actor is not null and e.created_at >= hr and e.created_at < hr + interval '1 hour') acts
        from generate_series(v_from, date_trunc('hour', now()), interval '1 hour') hr) h
     where h.done > 0 or h.acts > 0), '[]'::jsonb)
  );
end $$;
revoke all on function public.activity_timeline(int) from public, anon;
grant execute on function public.activity_timeline(int) to authenticated;
