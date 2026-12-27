import { addDays, daysBetween } from './engine.js';
import { empPin } from './data.js';

export const LABELS = {
  gender: { male: 'ذكر', female: 'أنثى' },
  marital_status: { single: 'أعزب', married: 'متجوز', divorced: 'مطلّق', widowed: 'أرمل' },
  military_status: { done: 'أدّى الخدمة', exempt: 'إعفاء', postponed: 'مؤجل', none: 'مش مطلوب' },
  contract_type: { permanent: 'دايم (مفتوح)', fixed: 'محدد المدة', temporary: 'مؤقت', part_time: 'نص وقت', training: 'تدريب' },
  pay_method: { cash: 'كاش', instapay: 'InstaPay', transfer: 'تحويل بنكي' },
};
export const infoOf = (ctx, id) => (ctx.info || []).find((i) => i.employee_id === id) || {};

// الرقم القومي المصري: القرن، تاريخ الميلاد، ورقم النوع
export function fromNationalId(v) {
  if (!/^[23]\d{13}$/.test(v || '')) return null;
  const d = `${v[0] === '2' ? '19' : '20'}${v.slice(1, 3)}-${v.slice(3, 5)}-${v.slice(5, 7)}`;
  const t = new Date(`${d}T00:00:00Z`);
  if (isNaN(t) || t.toISOString().slice(0, 10) !== d) return null;
  return { birth_date: d, gender: +v[12] % 2 ? 'male' : 'female' };
}

// اللي ناقص في ملف الموظف
export function missingOf(ctx, e) {
  const i = infoOf(ctx, e.id);
  const c = [['الكود', e.code], ['الموبايل', e.phone], ['الفريق', e.team_id], ['الوظيفة', e.job_title], ['تاريخ التعيين', e.hire_date],
    ['المرتب', +e.base_salary || +e.daily_rate || +e.hourly_rate], ['الوردية', e.shift_id || e.custom_start], ['رقم البصمة', empPin(e)],
    ['الرقم القومي', i.national_id], ['تاريخ الميلاد', i.birth_date], ['العنوان', i.address], ['رقم للطوارئ', i.emergency_phone], ['نوع العقد', i.contract_type], ['طريقة صرف المرتب', i.pay_method]];
  const missing = c.filter(([, v]) => !v).map(([l]) => l);
  return { missing, done: c.length - missing.length, total: c.length, pct: Math.round(((c.length - missing.length) / c.length) * 100) };
}

export const endingContracts = (ctx, days = 30) => (ctx.info || []).filter((i) => i.contract_end && i.contract_end <= addDays(ctx.today, days))
  .map((i) => ({ ...i, emp: ctx.employees.find((e) => e.id === i.employee_id) })).filter((i) => i.emp?.active).sort((a, b) => (a.contract_end < b.contract_end ? -1 : 1));

// أقرب مرة جاية لنفس اليوم من السنة
export function nextYearly(today, date) {
  const md = date.slice(5) === '02-29' ? '02-28' : date.slice(5); const y = +today.slice(0, 4);
  return `${md >= today.slice(5) ? y : y + 1}-${md}`;
}

// اللي جاي في الأيام اللي جاية: أعياد ميلاد، سنين شغل، إجازات رسمية، تدريب، آخر يوم لحد مستقيل
export function upcoming(ctx, days = 14) {
  const out = []; const years = {}; const lim = addDays(ctx.today, days); const inR = (d) => d >= ctx.today && d <= lim;
  for (const e of ctx.employees) {
    if (!e.active) continue;
    const i = infoOf(ctx, e.id);
    if (i.birth_date) { const d = nextYearly(ctx.today, i.birth_date); if (inR(d)) out.push({ d, icon: '🎂', t: `عيد ميلاد ${e.full_name}`, href: `#/hr/employee/${e.id}` }); }
    if (e.hire_date && e.hire_date < ctx.today) { const d = nextYearly(ctx.today, e.hire_date); const n = +d.slice(0, 4) - +e.hire_date.slice(0, 4); if (n > 0 && inR(d)) (years[`${d}|${n}`] ||= []).push(e); }
  }
  // اللي اتعيّنوا في نفس اليوم في سطر واحد
  for (const [k, l] of Object.entries(years)) { const n = +k.slice(11); const names = l.length > 3 ? `${l.slice(0, 3).map((e) => e.full_name).join('، ')} و${l.length - 3} كمان` : l.map((e) => e.full_name).join('، '); out.push({ d: k.slice(0, 10), icon: '🏅', t: `${names}: ${n === 1 ? 'سنة' : n === 2 ? 'سنتين' : n <= 10 ? `${n} سنين` : `${n} سنة`} معانا`, href: l.length === 1 ? `#/hr/employee/${l[0].id}` : '#/hr/employees' }); }
  for (const h of ctx.holidays) if (inR(h.day)) out.push({ d: h.day, icon: '🏖️', t: `إجازة رسمية: ${h.name}`, href: '#/hr/rules' });
  const name = (id) => ctx.employees.find((e) => e.id === id);
  const tr = {};
  for (const t of ctx.trainings || []) if (t.status === 'planned' && inR(t.start_on) && name(t.employee_id)?.active) (tr[`${t.start_on}|${t.title}`] ||= []).push(name(t.employee_id).full_name);
  for (const [k, l] of Object.entries(tr)) out.push({ d: k.slice(0, 10), icon: '🎓', t: `تدريب ${k.slice(11)}: ${l.join('، ')}`, href: '#/hr/training' });
  for (const s of ctx.services || []) if (s.kind === 'resignation' && s.status === 'approved' && inR(s.on_date) && name(s.employee_id)?.active) out.push({ d: s.on_date, icon: '👋', t: `آخر يوم لـ ${name(s.employee_id).full_name}`, href: `#/hr/employee/${s.employee_id}` });
  return out.sort((a, b) => (a.d < b.d ? -1 : a.d > b.d ? 1 : 0));
}
export const nDays = (n) => (n === 2 ? 'يومين' : n > 2 && n < 11 ? `${n} أيام` : `${n} يوم`);
export const inDays = (today, d) => { const n = daysBetween(today, d); return n === 0 ? 'النهارده' : n === 1 ? 'بكرة' : n < 0 ? `من ${nDays(-n)}` : `بعد ${nDays(n)}`; };

// مين اترد عليه ومين لسه: لايحة بنسختها الحالية
// حالة الموظف في يوم، في كلمة واحدة
export const bucket = (d) => {
  const s = d?.status;
  if (s === 'present' || s === 'mission') return d.lateMin && !d.flags.includes('في السماح') ? 'late' : 'ontime';
  if (s === 'absent') return 'absent';
  if (['leave', 'sick', 'unpaid'].includes(s)) return 'leave';
  return s === 'today' ? 'notYet' : s === 'no_punch' ? 'noPunch' : 'off';
};
export const policyRead = (ctx, p, empId) => (ctx.policyReads || []).some((r) => r.policy_id === p.id && r.employee_id === empId && r.version === p.version);
