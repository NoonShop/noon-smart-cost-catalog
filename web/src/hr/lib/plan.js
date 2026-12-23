import { scheduleOf, teamName } from './data.js';
import { REQUEST_LABELS, weekday } from './engine.js';

const LEAVES = ['annual', 'casual', 'sick', 'unpaid', 'mission'];
// الموظف في يوم معين (حتى لو لسه ماجاش): إجازة، إذن، يوم راحة، إجازة رسمية، ولا شغل
export function dayPlan(ctx, emp, day) {
  if ((emp.hire_date && day < emp.hire_date) || (emp.end_date && day > emp.end_date)) return { kind: 'none', label: '—' };
  const reqs = ctx.requests.filter((r) => r.employee_id === emp.id && ['approved', 'pending'].includes(r.status) && r.start_date <= day && r.end_date >= day);
  const sch = scheduleOf(ctx, emp, day);
  const swaps = (ctx.swaps || []).filter((w) => w.employee_id === emp.id);
  const holiday = ctx.holidays.find((h) => h.day === day);
  if (swaps.some((w) => w.taken_on === day)) return { kind: 'off', label: 'بدل إجازة رسمية' };
  if (holiday && !swaps.some((w) => w.holiday_day === day)) return { kind: 'off', label: holiday.name };
  if (!sch.work_days.includes(weekday(day))) return { kind: 'off', label: 'راحة' };
  const leave = reqs.find((r) => LEAVES.includes(r.type) && r.status === 'approved') || reqs.find((r) => LEAVES.includes(r.type));
  if (leave) return { kind: leave.type === 'mission' ? 'mission' : leave.status === 'pending' ? 'pending' : 'leave', label: `${REQUEST_LABELS[leave.type]}${leave.status === 'pending' ? ' (مستني الموافقة)' : ''}` };
  const perm = reqs.find((r) => r.status === 'approved');
  return { kind: 'work', label: perm ? REQUEST_LABELS[perm.type] : 'موجود', perm: !!perm };
}

// زمايله في نفس الفريق اللي ليهم إجازة (متوافق عليها أو مستنية) في نفس أيام الطلب
export function teamOverlap(ctx, r) {
  const emp = ctx.employees.find((e) => e.id === r.employee_id);
  if (!emp?.team_id || !['annual', 'casual', 'sick', 'unpaid'].includes(r.type)) return [];
  return ctx.requests.filter((x) => x.id !== r.id && x.employee_id !== r.employee_id && ['approved', 'pending'].includes(x.status) && ['annual', 'casual', 'sick', 'unpaid'].includes(x.type)
    && x.start_date <= r.end_date && x.end_date >= r.start_date).map((x) => ({ r: x, e: ctx.employees.find((e) => e.id === x.employee_id) })).filter((x) => x.e?.active && x.e.team_id === emp.team_id).map((x) => ({ ...x, team: teamName(ctx, emp.team_id) }));
}
