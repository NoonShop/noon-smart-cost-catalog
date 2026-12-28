import { supabase, fetchAll, ask, read } from './supabase.js';
import { addDays, periodFor, cairoToday, computeDays, summarize, annualBalance, scheduleOn, leaveYearOf, leaveYearRange } from './engine.js';

// بيجيب كل اللي الصفحات محتاجاه. الموظف العادي بيشوف بياناته بس (الصلاحيات في قاعدة البيانات).
// كله بيتطلب مرة واحدة سوا؛ البصمات والطلبات بس بتستنى القواعد (منها أول السنة).
// prev: التحديث اللي من ورا بيجيب بصمات آخر 40 يوم بس، والأقدم من اللي متحمّل.
export async function loadContext(since, prev) {
  const today = cairoToday(); const db = supabase;
  const soft = (build) => ask(build).then((r) => r.data || []);   // جدول لسه مااتعملش أو مش مسموح: فاضي. النت قاطع: خطأ
  const all = (t, order, asc = true) => soft(() => db.from(t).select('*').order(order, { ascending: asc }));
  const settingsP = read(() => db.from('hr_settings').select('*').eq('id', 1).single());
  const datedP = settingsP.then(async (settings) => {
    const start = since || loadFrom(today, settings.payroll_start_day ?? 28);
    const cut = prev?.since === start && addDays(today, -40) > start ? addDays(today, -40) : null;
    const [punches, requests, exceptions] = await Promise.all([
      fetchAll(() => db.from('hr_punches').select('id,device_sn,device_user_id,punched_at,source,note').gte('punched_at', cut || start).order('punched_at').order('id')),
      fetchAll(() => db.from('hr_requests').select('*').gte('end_date', start).order('created_at', { ascending: false }).order('id')),
      fetchAll(() => db.from('hr_exceptions').select('*').gte('day', start).order('id')),
    ]);
    return { since: start, punches: cut ? prev.punches.filter((p) => p.punched_at < cut).concat(punches) : punches, requests, exceptions };
  });
  const rest = {
    access: read(() => db.rpc('hr_access')),
    shifts: read(() => db.from('hr_shifts').select('*').order('name')),
    holidays: read(() => db.from('hr_holidays').select('*').order('day')),
    employees: fetchAll(() => db.from('hr_employees').select('*').order('full_name').order('id')),
    adjustments: fetchAll(() => db.from('hr_adjustments').select('*').order('created_at').order('id')),
    // 0105: لو التحديث لسه ما اتطبقش ترجع null والغياب يتحسب زي الأول
    firstPunches: ask(() => db.rpc('hr_first_punches')).then((r) => (r.error ? null : r.data || [])),
    teams: all('hr_teams', 'sort'),
    devices: all('hr_devices', 'created_at'),
    deviceUsers: soft(() => db.from('hr_device_users').select('*')),
    loans: all('hr_loans', 'created_at'),
    salaryChanges: all('hr_salary_changes', 'effective_from'),
    documents: all('hr_documents', 'created_at', false),
    letters: all('hr_letters', 'letter_date', false),
    // 0119
    assignments: all('hr_shift_assignments', 'from_date'),
    seasons: all('hr_season_hours', 'from_date'),
    swaps: soft(() => db.from('hr_holiday_swaps').select('*')),
    leaveYears: soft(() => db.from('hr_leave_years').select('*')),
    // 0122
    appeals: all('hr_appeals', 'created_at', false),
    announcements: soft(() => db.from('hr_announcements').select('*').order('created_at', { ascending: false }).limit(50)),
    announcementReads: all('hr_announcement_reads', 'read_at', false),
    assets: all('hr_assets', 'given_on'),
    onboarding: soft(() => db.from('hr_onboarding').select('employee_id,step')),
    // 0124
    info: soft(() => db.from('hr_employee_info').select('*')),
    services: soft(() => db.from('hr_services').select('*').order('created_at', { ascending: false }).limit(500)),
    complaints: soft(() => db.from('hr_complaints').select('*').order('sent_on', { ascending: false }).limit(300)),
    policies: all('hr_policies', 'created_at'),
    policyReads: soft(() => db.from('hr_policy_reads').select('*')),
    reviews: all('hr_reviews', 'review_date', false),
    trainings: all('hr_trainings', 'start_on', false),
  };
  const keys = Object.keys(rest);
  const [settings, dated, ...got] = await Promise.all([settingsP, datedP, ...keys.map((k) => rest[k])]);
  return { today, settings, ...dated, ...Object.fromEntries(keys.map((k, i) => [k, got[i]])) };
}

// أول يوم نحمّل منه: من أول السنة؛ وفي أول 3 شهور السنة اللي فاتت كمان (رصيدها بيتقفل: ترحيل أو فلوس).
// سنة الإجازات بتبدأ مع شهور المرتب (يوم 28 ديسمبر)، فنحمّل من أولها هي كمان.
export function loadFrom(today, startDay) {
  const p = periodFor(today, startDay); const year = Number(p.from.slice(0, 4));
  const cal = `${today.slice(5, 7) <= '03' ? Math.min(year, Number(today.slice(0, 4)) - 1) : year}-01-01`;
  const ly = leaveYearOf(today, startDay);
  const lyFrom = leaveYearRange(p.key.slice(5, 7) <= '03' ? ly - 1 : ly, startDay).from;
  return lyFrom < cal ? lyFrom : cal;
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
