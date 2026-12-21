-- =====================================================================
-- 0109: تطبيق BeCare: «مهامي» جوه التطبيق (عرض بس).
-- hr_my_work بترجع تفاصيل المهمة (مين بعتها، الملاحظة، سبب الانتظار) وبنود الأقسام بالمنتج،
-- والمهمة المجدولة اللي ميعادها لسه ماجاش مابتظهرش.
-- =====================================================================
create or replace function public.hr_my_work() returns jsonb
language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'tasks', coalesce((select jsonb_agg(jsonb_build_object('id', t.id, 'type', t.type, 'status', t.status, 'urgent', t.urgent, 'due_at', t.due_at,
                                'note', t.note, 'hold_reason', t.hold_reason, 'created_at', t.created_at,
                                'from', (select p.full_name from public.profiles p where p.id = t.from_user)) order by t.urgent desc, t.due_at nulls last, t.id)
                         from public.team_tasks t
                        where t.to_user = auth.uid() and t.status <> 'done' and (t.send_at is null or t.send_at <= now())), '[]'),
    'items', coalesce((select jsonb_agg(jsonb_build_object('section', s.name, 'n', x.n, 'late', x.late) order by x.n desc)
                         from (select i.section_id, count(*) n, count(*) filter (where i.status <> 'hold' and i.due_at < now()) late
                                 from public.team_work_items i
                                where i.assignee = auth.uid() and i.status in ('todo', 'doing', 'hold') group by 1) x
                         join public.team_sections s on s.id = x.section_id), '[]'),
    'work', coalesce((select jsonb_agg(jsonb_build_object('id', w.id, 'section', w.section, 'sku', w.sku, 'name', w.title, 'reason', w.reason, 'status', w.status,
                               'urgent', w.urgent, 'due_at', w.due_at, 'hold_reason', w.hold_reason, 'returned', w.returned) order by w.urgent desc, w.due_at nulls last, w.id)
                        from (select i.id, s.name section, i.sku, pr.product_name title, i.reason, i.status, i.urgent, i.due_at, i.hold_reason, i.returned
                                from public.team_work_items i
                                join public.team_sections s on s.id = i.section_id
                                left join public.products pr on pr.id = i.product_id
                               where i.assignee = auth.uid() and i.status in ('todo', 'doing', 'hold')
                               order by i.urgent desc, i.due_at nulls last, i.id limit 100) w), '[]'))
$$;
revoke all on function public.hr_my_work() from public, anon;
grant execute on function public.hr_my_work() to authenticated;
