// شيت الحضور والانصراف لأي فترة: نفس حساب صفحة الحضور والمرتبات بالظبط
import { employeePeriod, teamName, leaveYearSpan } from './data.js';
import { periodFor, eachDay, leaveYearOf, STATUS_LABELS } from './engine.js';
import { WEEKDAYS } from './format.js';

const SKIP = ['future', 'before_hire', 'after_end'];
const isLate = (d) => d.lateMin > 0 && !d.flags.includes('في السماح');
export const workedMin = (d) => (d && d.in != null && d.out != null && d.out > d.in ? d.out - d.in : 0);

// البصمات لازم تكون محمّلة من أول سنة الإجازات اللي فيها البداية (الرصيد بيتحسب من أولها)
export const neededFrom = (ctx, from) => leaveYearSpan(ctx, leaveYearOf(from, ctx.settings.payroll_start_day)).from;

export function attendanceRows(ctx, { from, to, team = '', emp = '' }) {
  const end = to > ctx.today ? ctx.today : to;
  const dates = eachDay(from, end);
  const list = ctx.employees.filter((e) => (emp ? e.id === emp : (e.active || (e.end_date && e.end_date >= from))
    && (!team || (team === 'none' ? !e.team_id : e.team_id === +team))));
  const days = []; const sums = [];
  for (const e of list) {
    const cache = {}; const own = [];
    for (const date of dates) {
      const per = periodFor(date, ctx.settings.payroll_start_day);
      cache[per.key] ||= new Map(employeePeriod(ctx, e, per).days.map((d) => [d.date, d]));
      const d = cache[per.key].get(date);
      if (d && !SKIP.includes(d.status)) own.push(d);
    }
    if (!own.length) continue;
    const n = (f) => own.filter(f).length; const sum = (f) => own.reduce((s, d) => s + (f(d) || 0), 0);
    const team_ = teamName(ctx, e.team_id);
    for (const d of own) days.push({ e, team: team_, d });
    sums.push({ e, team: team_, present: n((d) => ['present', 'mission'].includes(d.status)), absent: n((d) => d.status === 'absent'),
      leave: n((d) => ['leave', 'sick', 'unpaid'].includes(d.status)), late: n(isLate), lateMin: sum((d) => isLate(d) && d.lateMin),
      early: n((d) => d.earlyMin), earlyMin: sum((d) => d.earlyMin), missing: n((d) => d.flags.includes('بصمة ناقصة')),
      permHours: sum((d) => d.permHours), noPunch: n((d) => d.status === 'no_punch'), worked: sum(workedMin) });
  }
  return { days, sums };
}

const day = (s) => ({ value: new Date(`${s}T00:00:00Z`), format: 'yyyy-mm-dd' });
const clock = (min) => (min == null ? null : { value: (min % 1440) / 1440, format: 'hh:mm AM/PM' });
const dur = (min) => (min ? { value: min / 1440, format: '[h]:mm' } : null);
const status = (d) => (isLate(d) && d.status === 'present' ? 'متأخر' : STATUS_LABELS[d.status]);
const notes = (d) => [d.note, ...d.flags, d.out >= 1440 ? 'انصراف بعد نص الليل' : ''].filter(Boolean).join(' · ') || null;

const DAYS = [
  ['التاريخ', 13, ({ d }) => day(d.date)], ['اليوم', 10, ({ d }) => WEEKDAYS[new Date(`${d.date}T00:00:00Z`).getUTCDay()]],
  ['الكود', 10, ({ e }) => e.code || null], ['الموظف', 26, ({ e }) => e.full_name], ['الفريق', 16, (r) => r.team || null],
  ['حضور', 12, ({ d }) => clock(d.in)], ['انصراف', 12, ({ d }) => clock(d.out)], ['ساعات الشغل', 13, ({ d }) => dur(workedMin(d))],
  ['الحالة', 16, ({ d }) => status(d)], ['تأخير (دقيقة)', 14, ({ d }) => (isLate(d) ? d.lateMin : null)],
  ['انصراف بدري (دقيقة)', 20, ({ d }) => d.earlyMin || null], ['ملاحظات', 44, ({ d }) => notes(d)],
];
const SUMS = [
  ['الكود', 10, (r) => r.e.code || null], ['الموظف', 26, (r) => r.e.full_name], ['الفريق', 16, (r) => r.team || null],
  ['أيام الحضور', 13, (r) => r.present], ['أيام الغياب', 13, (r) => r.absent], ['إجازات', 10, (r) => r.leave],
  ['مرات التأخير', 13, (r) => r.late], ['دقايق التأخير', 14, (r) => r.lateMin], ['انصراف بدري', 13, (r) => r.early], ['دقايق الانصراف البدري', 21, (r) => r.earlyMin],
  ['بصمة ناقصة', 13, (r) => r.missing], ['ساعات أذونات', 14, (r) => r.permHours], ['مش على البصمة', 15, (r) => r.noPunch], ['ساعات الشغل', 13, (r) => dur(r.worked) || 0],
];
const table = (cols, rows) => [cols.map(([h]) => ({ value: h, fontWeight: 'bold', backgroundColor: '#E9EEEA' })), ...rows.map((r) => cols.map(([, , get]) => get(r)))];
const sheet = (name, cols, rows) => ({ sheet: name, data: table(cols, rows), columns: cols.map(([, width]) => ({ width })), stickyRowsCount: 1, rightToLeft: true });

export async function downloadAttendance({ days, sums }, from, to) {
  const { default: write } = await import('write-excel-file/browser');
  await write([sheet('ملخص', SUMS, sums), sheet('يوم بيوم', DAYS, days)]).toFile(`attendance-${from}-to-${to}.xlsx`);
}
