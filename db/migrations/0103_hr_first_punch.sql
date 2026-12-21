-- 0103: أول بصمة لكل رقم على كل جهاز.
-- شؤون الموظفين بقت زي المؤشر (0101): الحضور بيتحسب من أول بصمة.
-- أيام الشغل قبل أول بصمة (أو كلها لو مفيش بصمة خالص) بتظهر «مش على البصمة»
-- مش «غياب»، ومن غير خصم ولا رصيد ولا جزاء.
-- الصفحة بتحمّل البصمات من أول السنة بس، فأول بصمة لازم تيجي من هنا.
-- security invoker: صلاحيات hr_punches نفسها شغالة (HR كله، والموظف بصماته بس).

create or replace function public.hr_first_punches()
returns table (device_sn text, device_user_id text, first_day date)
language sql stable security invoker set search_path = public as $$
  select p.device_sn, p.device_user_id, min(p.punched_at)::date
    from public.hr_punches p
   group by p.device_sn, p.device_user_id
$$;

revoke all on function public.hr_first_punches() from public, anon;
grant execute on function public.hr_first_punches() to authenticated;
