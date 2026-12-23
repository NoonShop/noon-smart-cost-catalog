import { addDays } from './engine.js';
import { empPin, punchBelongs } from './data.js';
// الخطوات اللي السيستم بيعرفها لوحده من البيانات، والباقي بتتعلّم بالإيد (hr_settings.onboarding_steps)
export function autoSteps(ctx, e) {
  const docs = (ctx.documents || []).filter((d) => d.employee_id === e.id);
  return [
    ['بياناته كاملة (الكود والموبايل والفريق)', !!(e.code && e.phone && e.team_id)],
    ['المرتب متسجل', +e.base_salary > 0 || +e.daily_rate > 0 || +e.hourly_rate > 0],
    ['الوردية متحددة', !!(e.shift_id || e.custom_start)],
    ['بصم على الجهاز', !!empPin(e) && ctx.punches.some((p) => punchBelongs(e, p))],
    ['ليه حساب على الموقع', !!e.profile_id],
    ['صورة البطاقة مرفوعة', docs.some((d) => d.kind === 'id')],
    ['العقد مرفوع', docs.some((d) => d.kind === 'contract')],
  ];
}
export function progress(ctx, e) {
  const done = new Set((ctx.onboarding || []).filter((o) => o.employee_id === e.id).map((o) => o.step));
  const auto = autoSteps(ctx, e); const manual = (ctx.settings.onboarding_steps || []).map((s) => [s, done.has(s)]);
  const all = [...auto, ...manual];
  return { auto, manual, done: all.filter(([, d]) => d).length, total: all.length };
}
// جديد: اتعيّن في آخر 4 شهور، أو ليه فترة اختبار لسه ماتقفلتش
export const isNew = (ctx, e) => e.active && ((e.hire_date && e.hire_date >= addDays(ctx.today, -120)) || (e.probation_end && e.probation_result !== 'passed'));
export const probationDue = (ctx, days = 7) => ctx.employees.filter((e) => e.active && e.probation_end && e.probation_result !== 'passed' && e.probation_end <= addDays(ctx.today, days));
