-- 0129: قراءة البصمات أسرع.
-- سياسة القراءة كانت بتسأل «ده HR؟» مع كل بصمة (عشرات الآلاف في السنة). دلوقتي بتسأل مرة واحدة في الطلب.
-- نفس الصلاحيات بالظبط: الـ HR بيشوف الكل، والموظف بصماته بس.
alter policy hr_punches_read on public.hr_punches using (
  (select app_private.hr_is_manager())
  or exists (select 1 from public.hr_employees e
              where e.profile_id = (select auth.uid())
                and coalesce(e.device_user_id, e.code) = hr_punches.device_user_id
                and (e.device_sn is null or e.device_sn = hr_punches.device_sn)));
alter policy hr_punches_write on public.hr_punches
  using ((select app_private.hr_is_manager())) with check ((select app_private.hr_is_manager()));
