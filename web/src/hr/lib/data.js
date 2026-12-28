import { supabase, fetchAll, must } from './supabase.js';
import { periodFor, cairoToday, computeDays, summarize, annualBalance, scheduleOn, leaveYearOf, leaveYearRange } from './engine.js';

// بيجيب كل اللي الصفحات محتاجاه. الموظف العادي بيشوف بياناته بس (الصلاحيات في قاعدة البيانات).
export async function loadContext(since) {
  const today = cairoToday();
  const access = await must(supabase.rpc('hr_access'));
  const [settings, shifts, holidays, employees, teams] = await Promise.all([
    must(supabase.from('hr_settings').select('*').eq('id', 1).single()),
    must(supabase.from('hr_shifts').select('*').order('name')),
    must(supabase.from('hr_holidays').select('*').order('day')),
    fetchAll(() => supabase.from('hr_employees').select('*').order('full_name')),
    supabase.from('hr_teams').select('*').order('sort').then((r) => r.data || []),
  ]);
  // من أول السنة؛ وفي أول 3 شهور بنحمّل السنة اللي فاتت كمان (رصيدها بيتقفل: ترحيل أو فلوس)
  const year = Number(periodFor(today, settings.payroll_start_day).from.slice(0, 4));
  const cal = `${today.slice(5, 7) <= '03' ? Math.min(year, Number(today.slice(0, 4)) - 1) : year}-01-01`;
  // سنة الإجازات بتبدأ مع شهور المرتب (يوم 28 ديسمبر): نحمّل من أولها، وأول 3 شهور منها السنة اللي قبلها كمان
  const ly = leaveYearOf(today, settings.payroll_start_day ?? 28);
  const lyFrom = leaveYearRange(periodFor(today, settings.payroll_start_day ?? 28).key.slice(5, 7) <= '03' ? ly - 1 : ly, settings.payroll_start_day ?? 28).from;
  const start = since || (lyFrom < cal ? lyFrom : cal);
  const [devices, deviceUsers] = await Promise.all([
    supabase.from('hr_devices').select('*').order('created_at').then((r) => r.data || []),
    supabase.from('hr_device_users').select('*').then((r) => r.data || []),
  ]);
  const soft = (q) => q.then((r) => r.data || []);   // جداول 0095: لو التحديث لسه ما اتطبقش ترجع فاضية
  const [loans, salaryChanges, documents, letters] = await Promise.all([
    soft(supabase.from('hr_loans').select('*').order('created_at')),
    soft(supabase.from('hr_salary_changes').select('*').order('effective_from')),
    soft(supabase.from('hr_documents').select('*').order('created_at', { ascending: false })),
    soft(supabase.from('hr_letters').select('*').order('letter_date', { ascending: false })),
  ]);
  // جداول 0119
  const [assignments, seasons, swaps, leaveYears] = await Promise.all([
    soft(supabase.from('hr_shift_assignments').select('*').order('from_date')),
    soft(supabase.from('hr_season_hours').select('*').order('from_date')),
    soft(supabase.from('hr_holiday_swaps').select('*')),
    soft(supabase.from('hr_leave_years').select('*')),
  ]);
  // جداول 0122
  const [appeals, announcements, announcementReads, assets, onboarding] = await Promise.all([
    soft(supabase.from('hr_appeals').select('*').order('created_at', { ascending: false })),
    soft(supabase.from('hr_announcements').select('*').order('created_at', { ascending: false }).limit(50)),
    soft(supabase.from('hr_announcement_reads').select('*').order('read_at', { ascending: false })),
    soft(supabase.from('hr_assets').select('*').order('given_on')),
    soft(supabase.from('hr_onboarding').select('employee_id,step')),
  ]);
  // جداول 0124
  const [info, services, complaints, policies, policyReads, reviews, trainings] = await Promise.all([
    soft(supabase.from('hr_employee_info').select('*')),
    soft(supabase.from('hr_services').select('*').order('created_at', { ascending: false }).limit(500)),
    soft(supabase.from('hr_complaints').select('*').order('sent_on', { ascending: false }).limit(300)),
    soft(supabase.from('hr_policies').select('*').order('created_at')),
    soft(supabase.from('hr_policy_reads').select('*')),
    soft(supabase.from('hr_reviews').select('*').order('review_date', { ascending: false })),
    soft(supabase.from('hr_trainings').select('*').order('start_on', { ascending: false })),
  ]);
  const [punches, requests, exceptions, adjustments, firstPunches] = await Promise.all([
    fetchAll(() => supabase.from('hr_punches').select('id,device_sn,device_user_id,punched_at,source,note').gte('punched_at', start).order('punched_at')),
    fetchAll(() => supabase.from('hr_requests').select('*').gte('end_date', start).order('created_at', { ascending: false })),
    fetchAll(() => supabase.from('hr_exceptions').select('*').gte('day', start)),
    fetchAll(() => supabase.from('hr_adjustments').select('*').order('created_at')),
    // 0105: لو التحديث لسه ما اتطبقش ترجع null والغياب يتحسب زي الأول
    supabase.rpc('hr_first_punches').then((r) => (r.error ? null : r.data || []), () => null),
  ]);
  return { today, since: start, access, settings, shifts, holidays, employees, teams, loans, salaryChanges, documents, letters, assignments, seasons, swaps, leaveYears, appeals, announcements, announcementReads, assets, onboarding, info, services, complaints, policies, policyReads, reviews, trainings, punches, requests, exceptions, adjustments, firstPunches, devices, deviceUsers };
}

// رقم الموظف على جهاز البصمة، والجهاز اللي متسجل عليه (نفس الرقم ممكن يتكرر على جهازين)
export const empPin = (e) => e.device_user_id || e.code || '';
export const teamName = (ctx, id) => ctx.teams?.find((t) => t.id === id)?.name || '';
export const punchBelongs = (e, p) => p.device_user_id === empPin(e) && (!e.device_sn || p.device_sn === e.device_sn);
export function findEmployee(ctx, sn, pin) {
  const same = ctx.employees.filter((e) => empPin(e) === pin);
  return same.find((e) => e.device_sn === sn) || same.find((e) => !e.device_sn) || null;
}
export const deviceName = (ctx, sn) => (sn ? ctx.devices?.find((d) => d.serial === sn)?.name || `جهاز ${sn}` : 'من غير جهاز');

// يوم أول بصمة للموظف (أقدم يوم على أي جهاز بتاعه)، null لو عمره ما بصم، undefined لو مش معروف
export function firstPunchOf(ctx, emp) {
  if (!ctx.firstPunches) return undefined;
  const days = ctx.firstPunches.filter((p) => punchBelongs(emp, p)).map((p) => p.first_day).sort();
  return days[0] || null;
}

export function engineInput(ctx, emp, from, to) {
  return {
    firstPunch: firstPunchOf(ctx, emp),
    emp, settings: ctx.settings, from, to, today: ctx.today,
    shift: ctx.shifts.find((s) => s.id === emp.shift_id),
    punches: ctx.punches.filter((p) => punchBelongs(emp, p)),
    requests: ctx.requests.filter((r) => r.employee_id === emp.id),
    exceptions: ctx.exceptions.filter((x) => x.employee_id === emp.id),
    holidays: ctx.holidays,
    shifts: ctx.shifts,
    assignments: (ctx.assignments || []).filter((a) => a.employee_id === emp.id),
    seasons: ctx.seasons || [],
    swaps: (ctx.swaps || []).filter((w) => w.employee_id === emp.id),
    leaveYears: (ctx.leaveYears || []).filter((y) => y.employee_id === emp.id),
  };
}

// مواعيد الموظف في يوم معين (الوردية بتاريخها، ورمضان)
export const scheduleOf = (ctx, emp, day) => scheduleOn(engineInput(ctx, emp, day, day), day);
// رصيد سنة كاملة (للسنة اللي خلصت): محتاج ctx متحمّل من أول السنة دي
// المواعيد الجديدة من يوم: 0119
export const setSchedule = (ids, from, to, row) => supabase.rpc('hr_set_schedule', { p_employees: ids, p_from: from, p_to: to || null, p_row: row });
// سنة الإجازات = شهور المرتب يناير…ديسمبر (لو المرتب من 28: من 28 ديسمبر اللي قبلها لـ 27 ديسمبر)
const sd = (ctx) => ctx.settings?.payroll_start_day ?? 28;
export const leaveYearNow = (ctx) => leaveYearOf(ctx.today, sd(ctx));
export const leaveYearSpan = (ctx, year) => leaveYearRange(year, sd(ctx));
export const leaveYearMonth = (ctx) => periodFor(ctx.today, sd(ctx)).key.slice(5, 7);   // شهر المرتب الحالي في السنة
export const yearBalance = (ctx, emp, year) => {
  const r = leaveYearSpan(ctx, year);
  return annualBalance({ ...engineInput(ctx, emp, r.from, r.to), to: r.to });
};

// المرتب الأساسي اللي كان شغال في يوم معين (من سجل المرتب، وإلا الحالي)
export function salaryAt(ctx, emp, date) {
  const rows = (ctx.salaryChanges || []).filter((c) => c.employee_id === emp.id && c.effective_from <= date);
  return rows.length ? Number(rows[rows.length - 1].base_salary) : Number(emp.base_salary || 0);
}

// settle = true: المرتبات بتشيل الخصومات بالأذونات الفاضلة حتى لو اتعملت قبل آخر يوم
export function employeePeriod(ctx, emp, period, settle) {
  const e = { ...emp, base_salary: salaryAt(ctx, emp, period.to) };
  const input = engineInput(ctx, e, period.from, period.to);
  if (settle != null) input.settle = settle;
  const days = computeDays(input);
  const adj = ctx.adjustments.filter((a) => a.employee_id === emp.id && a.period_key === period.key);
  const sum = summarize(days, e, ctx.settings, adj, { periodKey: period.key, loans: ctx.loans });
  return { input, days, adj, ...sum };
}

export function employeeBalance(ctx, emp) {
  return annualBalance({ ...engineInput(ctx, emp, leaveYearSpan(ctx, leaveYearNow(ctx)).from, ctx.today), to: ctx.today });
}
