import test from 'node:test';
import assert from 'node:assert/strict';
import { computeDays, summarize, periodFor, periodByKey, requestImpact, annualBalance, leaveYearOf, leaveYearRange } from '../src/hr/lib/engine.js';

const settings = { payroll_start_day: 28, daily_divisor: 30, weekend_days: [5] };
const shift = { start_time: '09:00', end_time: '17:00', grace_minutes: 15, work_days: [0, 1, 2, 3, 4, 6] };
const emp = { base_salary: 6000, annual_leave_days: 21 };
const P = (d, t) => ({ punched_at: `${d}T${t}:00` });
// فترة ديسمبر: 28 نوفمبر لحد 27 ديسمبر
const per = periodByKey('2026-12', 28);
const full = (from, to, skip = []) => {
  const out = [];
  for (let d = new Date(from); d <= new Date(to); d.setUTCDate(d.getUTCDate() + 1)) {
    const s = d.toISOString().slice(0, 10);
    if (d.getUTCDay() === 5 || skip.includes(s)) continue;
    out.push(P(s, '09:00'), P(s, '17:00'));
  }
  return out;
};
const base = { emp, shift, settings, from: per.from, to: per.to, today: '2026-12-31', nowMin: 1200, holidays: [] };

test('period 28 → 27', () => {
  assert.deepEqual(periodFor('2026-12-19', 28), { key: '2026-12', from: '2026-11-28', to: '2026-12-27' });
  assert.deepEqual(periodFor('2026-12-28', 28), { key: '2027-01', from: '2026-12-28', to: '2027-01-27' });
  assert.equal(per.from, '2026-11-28');
});

test('full attendance → full salary', () => {
  const days = computeDays({ ...base, punches: full('2026-01-01', per.to) });
  const s = summarize(days, emp, settings);
  assert.equal(s.money.net, 6000);
  assert.equal(s.totals.absent, 0);
});

test('2 absences from balance, 3rd = deduct + penalty', () => {
  const skip = ['2026-12-03', '2026-12-10', '2026-12-19'];
  const days = computeDays({ ...base, punches: full('2026-01-01', per.to, skip) });
  const s = summarize(days, emp, settings);
  assert.equal(s.totals.absent, 3);
  assert.equal(s.totals.balanceDays, 2);
  assert.equal(s.money.absence, 200);
  assert.equal(s.money.penalties, 200);
  assert.equal(s.money.net, 5600);
});

test('exception waives the 3rd absence', () => {
  const skip = ['2026-12-03', '2026-12-10', '2026-12-19'];
  const ex = [{ day: '2026-12-19', reason: 'حالة وفاة', waive_deduction: true, waive_balance: true }];
  const days = computeDays({ ...base, punches: full('2026-01-01', per.to, skip), exceptions: ex });
  const s = summarize(days, emp, settings);
  assert.equal(s.money.net, 6000);
  assert.equal(s.totals.balanceDays, 2);
});

test('late tiers and grace', () => {
  const ps = full('2026-01-01', per.to, ['2026-12-01', '2026-12-02']);
  ps.push(P('2026-12-01', '09:10'), P('2026-12-01', '17:00'), P('2026-12-02', '09:40'), P('2026-12-02', '17:00'));
  const days = computeDays({ ...base, settle: false, punches: ps });
  const d1 = days.find((d) => d.date === '2026-12-01'); const d2 = days.find((d) => d.date === '2026-12-02');
  assert.equal(d1.deductDays, 0);
  assert.equal(d2.deductDays, 0.25);
});

test('approved late permission excuses; 90 minutes = 2 hours; over the 4 hours it is ordinary lateness', () => {
  const dates = ['2026-12-01', '2026-12-02', '2026-12-05'];
  const ps = full('2026-01-01', per.to, dates);
  const reqs = [];
  for (const d of dates) { ps.push(P(d, '10:30'), P(d, '17:00')); reqs.push({ type: 'late', status: 'approved', start_date: d, end_date: d, minutes: 120 }); }
  const days = computeDays({ ...base, punches: ps, requests: reqs });
  const s = summarize(days, emp, settings);
  assert.equal(s.totals.permissions, 2); assert.equal(s.totals.permHours, 4);
  assert.equal(s.money.late, 100);
});

test('annual leave counts in monthly allowance', () => {
  const skip = ['2026-12-24', '2026-12-26'];
  const req = { type: 'annual', status: 'approved', start_date: '2026-12-24', end_date: '2026-12-26' };
  const days = computeDays({ ...base, punches: full('2026-01-01', per.to, skip), requests: [req] });
  const s = summarize(days, emp, settings);
  assert.equal(s.totals.leave, 2);
  assert.equal(s.totals.balanceDays, 2);
  assert.equal(s.money.net, 6000);
});

test('impact preview', () => {
  const punches = full('2026-01-01', '2026-12-19', ['2026-12-03']);
  const input = { ...base, today: '2026-12-19', punches, requests: [] };
  const imp = requestImpact(input, { type: 'annual', start_date: '2026-12-24', end_date: '2026-12-26' });
  assert.equal(imp.workDays, 2);
  assert.equal(imp.balance, 1);
  assert.equal(imp.deduct, 1);
  assert.equal(imp.penalty, 1);
});

test('annual balance', () => {
  // the leave year follows the payroll months: 2026 runs from 28 Dec 2025 to 27 Dec 2026
  const punches = full('2025-12-28', '2026-12-19', ['2026-03-03', '2026-06-06']);
  const b = annualBalance({ ...base, today: '2026-12-19', to: '2026-12-19', punches, requests: [] });
  assert.equal(b.remaining, 19);
});
test('annual balance: from the 28th of December it is the new year, with the full balance', () => {
  const punches = full('2025-12-28', '2026-12-28', ['2026-03-03', '2026-06-06']);
  const b = annualBalance({ ...base, today: '2026-12-28', to: '2026-12-28', punches, requests: [] });
  assert.equal(b.remaining, 21);
  assert.deepEqual(leaveYearRange(2027, 28), { from: '2026-12-28', to: '2027-12-27' });
  assert.equal(leaveYearOf('2026-12-27', 28), 2026); assert.equal(leaveYearOf('2026-12-28', 28), 2027);
  assert.deepEqual(leaveYearRange(2027, 1), { from: '2027-01-01', to: '2027-12-31' });   // payroll by calendar month
});

test('adjustments add up', () => {
  const days = computeDays({ ...base, punches: full('2026-01-01', per.to) });
  const s = summarize(days, emp, settings, [{ kind: 'overtime', amount: 300 }, { kind: 'commission', amount: 450 }, { kind: 'penalty', days: 0.5 }]);
  assert.equal(s.money.net, 6650);
});

// ---------- الاستقطاعات ----------
import { statutory, progressiveTax } from '../src/hr/lib/engine.js';
const DED = [
  { id: 'insurance', name: 'تأمينات', active: true, kind: 'percent', base: 'insured', rate: 11, employer_rate: 18.75, min_base: 2700, max_base: 16700, pre_tax: true, scope: 'all' },
  { id: 'income_tax', name: 'ضريبة', active: true, kind: 'tax', exemption: 20000, scope: 'all',
    brackets: [{ upto: 40000, rate: 0 }, { upto: 55000, rate: 10 }, { upto: 70000, rate: 15 }, { upto: 200000, rate: 20 }, { upto: null, rate: 22.5 }] },
  { id: 'martyrs', name: 'شهداء', active: true, kind: 'percent', base: 'gross', rate: 0.05, scope: 'all' },
];
test('progressive tax by brackets', () => {
  assert.equal(progressiveTax(40000, DED[1].brackets), 0);
  assert.equal(progressiveTax(60000, DED[1].brackets), 1500 + 750);
});
test('insurance, tax and martyrs on a 10,000 salary', () => {
  const r = statutory({ id: 'e', base_salary: 10000 }, { deductions: DED }, 10000);
  const by = Object.fromEntries(r.lines.map((l) => [l.id, l.amount]));
  assert.equal(by.insurance, 1100);
  // (10000 - 1100) * 12 - 20000 = 86800 → 0 + 1500 + 2250 + 3360 = 7110 / 12
  assert.ok(Math.abs(by.income_tax - 7110 / 12) < 0.01);
  assert.equal(by.martyrs, 5);
  assert.equal(r.employer, 1875);
});
test('insured wage is capped and an employee can be taken off a rule', () => {
  const r = statutory({ id: 'e', base_salary: 30000, deduction_overrides: { income_tax: { off: true } } }, { deductions: DED }, 30000);
  assert.equal(r.lines.find((l) => l.id === 'insurance').amount, 1837);
  assert.ok(!r.lines.some((l) => l.id === 'income_tax'));
  const s = statutory({ id: 'e', base_salary: 5000, insured_wage: 2000 }, { deductions: [DED[0]] }, 5000);
  assert.equal(s.lines[0].amount, 297);   // raised to the 2,700 minimum
});
test('selected employees only, and a fixed amount per employee', () => {
  const rule = { ...DED[2], scope: 'selected', employees: ['a'] };
  assert.equal(statutory({ id: 'b' }, { deductions: [rule] }, 1000).lines.length, 0);
  assert.equal(statutory({ id: 'a' }, { deductions: [rule] }, 1000).lines.length, 1);
  assert.equal(statutory({ id: 'b', deduction_overrides: { martyrs: { on: true, amount: 7 } } }, { deductions: [rule] }, 1000).total, 7);
});
test('rules switched off change nothing', () => {
  assert.equal(statutory({ id: 'a', base_salary: 9000 }, { deductions: DED.map((d) => ({ ...d, active: false })) }, 9000).total, 0);
});

// ---------- إضافات المرتبات (0095) ----------
import { loanInstallment, loanLeft, loanDeferrals } from '../src/hr/lib/engine.js';
test('loan installments, a skipped month, and the last smaller one', () => {
  const loan = { amount: 2500, installment: 1000, start_period: '2026-11', skips: ['2026-12'] };
  assert.equal(loanInstallment(loan, '2026-10'), 0);
  assert.equal(loanInstallment(loan, '2026-11'), 1000);
  assert.equal(loanInstallment(loan, '2026-12'), 0);
  assert.equal(loanInstallment(loan, '2027-01'), 1000);
  assert.equal(loanInstallment(loan, '2027-02'), 500);
  assert.equal(loanInstallment(loan, '2027-03'), 0);
  assert.equal(loanLeft(loan, '2027-01'), 500);
});
test('loan comes off the salary, allowances are added', () => {
  const days = computeDays({ ...base, punches: full('2026-01-01', per.to) });
  const e = { ...emp, id: 'x', allowances: [{ name: 'مواصلات', amount: 500, taxable: false }] };
  const s = summarize(days, e, settings, [], { periodKey: '2026-12', loans: [{ employee_id: 'x', amount: 3000, installment: 1000, start_period: '2026-12', skips: [] }] });
  assert.equal(s.money.allowances, 500);
  assert.equal(s.money.loans, 1000);
  assert.equal(s.money.net, 6000 + 500 - 1000);
});
test('overtime from punches after the end of the day', () => {
  const p = full('2026-01-01', per.to).map((x) => (x.punched_at === '2026-12-02T17:00:00' ? P('2026-12-02', '19:10') : x));
  const days = computeDays({ ...base, punches: p });
  const st = { ...settings, rules: { overtime: { enabled: true, after_min: 30, round_to: 30, multiplier: 1.5 } } };
  const s = summarize(days, emp, st);
  assert.equal(s.totals.otMin, 90);   // 130 min late out − 30 → 100 → rounded down to 90
  assert.equal(s.money.overtimeAuto, Math.round(1.5 * 1.5 * (6000 / 30 / 8) * 100) / 100);
  assert.equal(summarize(days, emp, settings).money.overtimeAuto, 0, 'off by default');
});
test('paid by the day: only the days worked', () => {
  const skip = ['2026-12-03'];
  const days = computeDays({ ...base, punches: full('2026-01-01', per.to, skip) });
  const s = summarize(days, { ...emp, pay_type: 'daily', daily_rate: 300 }, settings);
  assert.equal(s.money.absence, 0);
  assert.equal(s.money.base, 300 * s.totals.paidDays);
});
test('paid by the hour', () => {
  const days = computeDays({ ...base, punches: full('2026-01-01', per.to) });
  const s = summarize(days, { ...emp, pay_type: 'hourly', hourly_rate: 50 }, settings);
  assert.equal(s.money.base, 50 * s.totals.workedMin / 60);
  assert.equal(s.totals.workedMin, s.totals.present * 480);
});
test('after the last day nothing is paid', () => {
  const days = computeDays({ ...base, emp: { ...emp, end_date: '2026-12-12' }, punches: full('2026-01-01', per.to) });
  const s = summarize(days, emp, settings);
  assert.equal(s.money.absence, 15 * 200);   // 13 → 27 December
});

test('never punched → «مش على البصمة», no absence, no deduction (like the KPI)', () => {
  const days = computeDays({ ...base, punches: [], firstPunch: null });
  const s = summarize(days, emp, settings);
  const work = days.filter((d) => d.period === '2026-12' && !['off', 'holiday'].includes(d.status));
  assert.ok(work.length > 20 && work.every((d) => d.status === 'no_punch'));
  assert.equal(s.totals.absent, 0);
  assert.equal(s.totals.absenceDeductDays + s.totals.penaltyDays + s.totals.balanceDays, 0);
  assert.equal(s.money.net, 6000);
});

test('counted from the first punch: days before it are not absences, days after it are', () => {
  const punches = full('2026-12-08', per.to, ['2026-12-10']);
  const days = computeDays({ ...base, punches, firstPunch: '2026-12-08' });
  const s = summarize(days, emp, settings);
  assert.equal(days.find((d) => d.date === '2026-12-03').status, 'no_punch');
  assert.equal(days.find((d) => d.date === '2026-12-10').status, 'absent');
  assert.equal(s.totals.absent, 1);
});

test('first punch unknown (old database) → absences as before', () => {
  const days = computeDays({ ...base, punches: [] });
  assert.ok(days.some((d) => d.status === 'absent'));
  assert.ok(!days.some((d) => d.status === 'no_punch'));
});

test('approved leave before the first punch still counts as leave', () => {
  const req = { type: 'annual', status: 'approved', start_date: '2026-12-01', end_date: '2026-12-01' };
  const days = computeDays({ ...base, punches: [], firstPunch: null, requests: [req] });
  assert.equal(days.find((d) => d.date === '2026-12-01').status, 'leave');
});

test('net never below zero: a whole month absent after the first punch → net 0, the rest is not deducted', () => {
  const punches = [P('2026-11-28', '09:00'), P('2026-11-28', '17:00')];
  const days = computeDays({ ...base, punches, firstPunch: '2026-11-28' });
  const s = summarize(days, emp, settings);
  assert.ok(s.totals.absent > 20);
  assert.equal(s.money.net, 0);
  assert.ok(s.money.cut > 0);
  assert.equal(s.money.gross - s.money.statutory - s.money.loans + s.money.cut, s.money.net);
});

test('a loan installment the pay cannot cover is cut to what is left, the rest is flagged', () => {
  const skip = ['2026-12-01', '2026-12-02', '2026-12-03', '2026-12-05', '2026-12-06', '2026-12-07', '2026-12-08', '2026-12-09'];
  const days = computeDays({ ...base, punches: full('2026-01-01', per.to, skip) });
  const loan = { employee_id: 'x', amount: 9000, installment: 5000, start_period: '2026-12', skips: [] };
  const s = summarize(days, { ...emp, id: 'x' }, settings, [], { periodKey: '2026-12', loans: [loan] });
  assert.ok(s.money.loans < 5000 && s.money.loans > 0, String(s.money.loans));
  assert.equal(s.money.loansShort, 5000 - s.money.loans);
  assert.equal(s.money.net, 0);
  assert.equal(s.money.cut, 0);
});

test('normal month: nothing cut, the full installment is taken', () => {
  const days = computeDays({ ...base, punches: full('2026-01-01', per.to) });
  const loan = { employee_id: 'x', amount: 9000, installment: 1000, start_period: '2026-12', skips: [] };
  const s = summarize(days, { ...emp, id: 'x' }, settings, [], { periodKey: '2026-12', loans: [loan] });
  assert.equal(s.money.net, 5000);
  assert.equal(s.money.cut, 0);
  assert.equal(s.money.loansShort, 0);
});

test('loan: a short month (approved) is deferred to the end by itself', () => {
  const loan = { amount: 9000, installment: 3000, start_period: '2026-11', skips: [], paid: { '2026-11': 3000, '2026-12': 1200 } };
  assert.equal(loanInstallment(loan, '2027-01'), 3000);
  assert.equal(loanLeft(loan, '2026-12'), 4800);
  assert.equal(loanLeft(loan, '2027-01'), 1800);
  assert.equal(loanInstallment(loan, '2027-02'), 1800);   // the 1800 that was not taken in December, at the end
  assert.equal(loanLeft(loan, '2027-02'), 0);
  assert.equal(loanInstallment(loan, '2027-03'), 0);
  assert.deepEqual(loanDeferrals(loan), [{ key: '2026-12', due: 3000, taken: 1200, deferred: 1800 }]);
});

test('loan: without approved months it follows the schedule as before', () => {
  const loan = { amount: 2500, installment: 1000, start_period: '2026-11', skips: ['2026-12'] };
  assert.deepEqual(['2026-11', '2026-12', '2027-01', '2027-02', '2027-03'].map((k) => loanInstallment(loan, k)), [1000, 0, 1000, 500, 0]);
  assert.equal(loanLeft(loan, '2027-01'), 500);
  assert.deepEqual(loanDeferrals(loan), []);
});

test('two loans: the pay goes to the oldest first, each one is recorded', () => {
  const skip = ['2026-12-01', '2026-12-02', '2026-12-03', '2026-12-05', '2026-12-06', '2026-12-07', '2026-12-08', '2026-12-09'];
  const days = computeDays({ ...base, punches: full('2026-01-01', per.to, skip) });
  const a = { id: 'a', employee_id: 'x', amount: 9000, installment: 3000, start_period: '2026-12', skips: [] };
  const b = { id: 'b', employee_id: 'x', amount: 2000, installment: 1000, start_period: '2026-12', skips: [] };
  const s = summarize(days, { ...emp, id: 'x' }, settings, [], { periodKey: '2026-12', loans: [a, b] });
  const room = s.money.loans;
  assert.equal(s.loanLines[0].taken, 3000);
  assert.equal(s.loanLines[1].taken, room - 3000);
  assert.equal(s.money.loansShort, 4000 - room);
});

// ---------- 0119: الورديات بتاريخ، نص الليل، رمضان، البدل، نص يوم، رصيد السنة ----------
import { scheduleOn, leaveCash, annualBalance as ab } from '../src/hr/lib/engine.js';
const S9 = { id: 'm', start_time: '09:00:00', end_time: '17:00:00', grace_minutes: 15, work_days: [0, 1, 2, 3, 4, 6] };
const E4 = { id: 'e', start_time: '16:00:00', end_time: '23:59:00', grace_minutes: 15, work_days: [0, 1, 2, 3, 4, 6], past_midnight: true };
const N8 = { id: 'n', start_time: '20:00:00', end_time: '04:00:00', grace_minutes: 15, work_days: [0, 1, 2, 3, 4, 6] };
const E = { id: 'q', base_salary: 6000, annual_leave_days: 21 };
const ST = { payroll_start_day: 28, daily_divisor: 30, rules: {} };
const run = (o, from = '2026-12-01', to = '2026-12-10') => computeDays({ emp: E, shift: S9, shifts: [S9, E4, N8], settings: ST, from, to, today: '2026-12-20', nowMin: 600, requests: [], exceptions: [], holidays: [], firstPunch: '2026-12-01', punches: [], ...o });
const on = (ds, d) => ds.find((x) => x.date === d);
const pp = (...l) => l.map((x) => ({ punched_at: `${x}:00` }));

test('a punch after midnight up to the limit closes the day before; after the limit it is a new day', () => {
  const ok = run({ shift: E4, punches: pp('2026-12-01T16:00', '2026-12-02T01:30', '2026-12-02T16:05', '2026-12-03T02:00') });
  assert.equal(on(ok, '2026-12-01').out, 1440 + 90);
  assert.equal(on(ok, '2026-12-02').in, 16 * 60 + 5);
  assert.equal(on(ok, '2026-12-02').out, 1440 + 120);
  const late = run({ shift: E4, punches: pp('2026-12-01T16:00', '2026-12-02T02:20') });
  assert.equal(on(late, '2026-12-01').out, null);
  assert.ok(on(late, '2026-12-01').flags.includes('بصمة ناقصة'));
  assert.equal(on(late, '2026-12-02').in, 140);
  const plain = run({ shift: S9, punches: pp('2026-12-01T09:00', '2026-12-02T01:30') });   // مش متعلّم عليه
  assert.equal(on(plain, '2026-12-01').out, null);
});
test('a shift that ends the next day', () => {
  const d = on(run({ shift: N8, punches: pp('2026-12-01T20:05', '2026-12-02T04:10') }), '2026-12-01');
  assert.deepEqual([d.in, d.out, d.schedMin, d.earlyMin, d.deductDays], [1205, 1690, 480, 0, 0]);
  assert.equal(on(run({ shift: N8, punches: pp('2026-12-01T20:05', '2026-12-02T01:00') }), '2026-12-01').earlyMin, 180);
});
test('a dated shift leaves the other days alone, and rotation works', () => {
  const assignments = [{ from_date: '2026-12-01', to_date: '2026-12-03', shift_id: 'e', created_at: '1' }];
  const ds = run({ assignments, punches: pp('2026-12-02T16:00', '2026-12-02T23:59', '2026-12-05T09:00', '2026-12-05T17:00') });
  assert.equal(on(ds, '2026-12-02').lateMin, 0);
  assert.equal(on(ds, '2026-12-05').lateMin, 0);
});
test('Ramadan hours: per shift, and one row for everyone else', () => {
  const seasons = [{ name: 'رمضان', from_date: '2026-12-02', to_date: '2026-12-05', hours: [{ shift_id: 'm', start: '10:00', end: '15:00' }, { shift_id: null, start: '11:00', end: '16:00' }] }];
  assert.equal(scheduleOn({ emp: E, shift: S9, shifts: [S9], seasons, settings: ST }, '2026-12-02').start, 600);
  assert.equal(scheduleOn({ emp: { ...E, custom_start: '08:00' }, shift: S9, shifts: [S9], seasons, settings: ST }, '2026-12-02').start, 660);
  assert.equal(scheduleOn({ emp: E, shift: S9, shifts: [S9], seasons, settings: ST }, '2026-12-06').start, 540);
  assert.equal(on(run({ seasons, punches: pp('2026-12-02T10:05', '2026-12-02T15:00') }), '2026-12-02').deductDays, 0);
});
test('holiday taken on another day, for the company and for one employee', () => {
  const holidays = [{ day: '2026-12-05', official_day: '2026-12-02', name: 'عيد' }];
  const ds = run({ holidays });
  assert.equal(on(ds, '2026-12-05').status, 'holiday'); assert.equal(on(ds, '2026-12-02').status, 'absent');
  const sw = run({ holidays: [{ day: '2026-12-02', name: 'عيد' }], swaps: [{ holiday_day: '2026-12-02', taken_on: '2026-12-06' }], punches: pp('2026-12-02T09:00', '2026-12-02T17:00') });
  assert.equal(on(sw, '2026-12-02').status, 'present'); assert.equal(on(sw, '2026-12-06').status, 'holiday');
});
test('half day: half a day off the pay, nothing from the permissions; leaving at midday without asking is half a day at most', () => {
  const requests = [{ type: 'half', half: 'second', status: 'approved', start_date: '2026-12-02', end_date: '2026-12-02' }, { type: 'half', half: 'first', status: 'approved', start_date: '2026-12-03', end_date: '2026-12-03' }];
  const ds = run({ requests, punches: pp('2026-12-02T09:00', '2026-12-02T13:00', '2026-12-03T13:00', '2026-12-03T17:00', '2026-12-05T09:00', '2026-12-05T13:10', '2026-12-06T09:00', '2026-12-06T11:00') });
  assert.deepEqual(['2026-12-02', '2026-12-03', '2026-12-05', '2026-12-06'].map((d) => on(ds, d).deductDays), [0.5, 0.5, 0.5, 1]);
  assert.equal(on(ds, '2026-12-02').permissionDays, 0);
});
test('last year\'s balance: carried into the new year, or cash at 14 days = a month', () => {
  const base = { emp: { ...E, opening_leave_used: 5, opening_leave_year: 2026 }, shift: S9, settings: ST, from: '2027-01-01', to: '2027-01-10', today: '2027-01-10', nowMin: 600, firstPunch: null, punches: [] };
  assert.deepEqual([ab(base).entitlement, ab(base).remaining], [21, 21]);          // اللي اتاخد في 2026 مايتخصمش من 2027
  const c = ab({ ...base, leaveYears: [{ year: 2026, status: 'approved', carry_days: 6 }] });
  assert.deepEqual([c.entitlement, c.carried, c.remaining], [27, 6, 27]);
  assert.equal(ab({ ...base, leaveYears: [{ year: 2026, status: 'chosen', carry_days: 6 }] }).remaining, 21);
  assert.equal(ab({ ...base, from: '2025-12-28', to: '2026-12-27' }).remaining, 16);   // the 2026 leave year
  assert.equal(leaveCash(E, ST, 14), 6000); assert.equal(leaveCash(E, ST, 7), 1400);
  assert.equal(leaveCash(E, ST, 13), 2600); assert.equal(leaveCash(E, ST, 21), 7400); assert.equal(leaveCash(E, ST, 0), 0);
});

// ---------- الأذونات: 4 ساعات في الشهر، بالساعة الكاملة ----------
import { permissionUse, permHours } from '../src/hr/lib/engine.js';
test('permissions are whole hours: 5 minutes = 1, an hour and 5 minutes = 2', () => {
  assert.deepEqual([0, 5, 60, 65, 120, 121].map(permHours), [0, 1, 1, 2, 2, 3]);
  const q = (type, d, minutes, x = {}) => ({ id: d + type, type, status: 'approved', start_date: d, end_date: d, minutes, ...x });
  const requests = [q('late', '2026-12-02', 60), q('early', '2026-12-03', 60), q('late', '2026-12-05', 60), q('early', '2026-12-06', 120)];
  const ds = run({ requests, punches: pp('2026-12-02T09:05', '2026-12-02T17:00', '2026-12-03T09:00', '2026-12-03T15:55', '2026-12-05T09:00', '2026-12-05T17:00', '2026-12-06T09:00', '2026-12-06T14:50') });
  const h = (d) => [on(ds, d).permHours, on(ds, d).permissionDays, on(ds, d).deductDays];
  assert.deepEqual(h('2026-12-02'), [1, 0, 0]);
  assert.deepEqual(h('2026-12-03'), [2, 0, 0]);
  assert.deepEqual(h('2026-12-05'), [0, 0, 0]);            // جه في ميعاده: مااستخدمش الإذن
  assert.deepEqual(h('2026-12-06'), [1, 0, 0.5]);          // فاضل ساعة من الـ 4: الـ 70 دقيقة الباقية انصراف بدري عادي
});
test('hours left: used, approved ahead, and pending', () => {
  const requests = [{ id: 1, type: 'late', status: 'approved', start_date: '2026-12-02', end_date: '2026-12-02', minutes: 60 },
    { id: 2, type: 'early', status: 'approved', start_date: '2026-12-22', end_date: '2026-12-22', minutes: 60 },
    { id: 3, type: 'early', status: 'pending', start_date: '2026-12-23', end_date: '2026-12-23', minutes: 60 },
    { id: 4, type: 'early', status: 'approved', start_date: '2026-12-28', end_date: '2026-12-28', minutes: 60 }];
  const input = { emp: E, shift: S9, shifts: [S9], settings: ST, today: '2026-12-20', nowMin: 600, requests, exceptions: [], holidays: [], firstPunch: '2026-12-01', punches: pp('2026-12-02T09:30', '2026-12-02T17:00') };
  assert.deepEqual([permissionUse(input, '2026-12-21').left, permissionUse(input, '2026-12-21', null, true).left, permissionUse(input, '2026-12-28').left, permissionUse(input, '2026-12-21', 2).left], [2, 1, 3, 3]);
});

// ---------- الانصراف من وقت الحضور، والأذونات الفاضلة آخر الشهر ----------
const T10 = { id: 't', start_time: '10:00:00', end_time: '19:00:00', grace_minutes: 15, work_days: [0, 1, 2, 3, 4, 6] };
const r10 = (o) => run({ shift: T10, shifts: [T10], settle: false, ...o });
const D = (d, a, b) => pp(`2026-12-${d}T${a}`, `2026-12-${d}T${b}`);
test('nine hours from the arrival: early in, early out; lateness still by the shift', () => {
  const ds = r10({ punches: [...D('01', '09:00', '18:00'), ...D('02', '09:00', '17:55'), ...D('03', '09:00', '17:30'), ...D('05', '10:10', '19:00'), ...D('06', '11:00', '19:00'), ...D('07', '11:00', '20:00')] });
  const g = (d) => { const x = on(ds, `2026-12-${d}`); return [x.lateMin, x.earlyMin, x.deductDays]; };
  assert.deepEqual(g('01'), [0, 0, 0]);
  assert.deepEqual(g('02'), [0, 0, 0]);          // 5 دقايق: سماح
  assert.deepEqual(g('03'), [0, 30, 0.25]);
  assert.deepEqual(g('05'), [10, 0, 0]);
  assert.deepEqual(g('06'), [60, 0, 0.25]);      // اتأخر ساعة ومشي في ميعاد الوردية: تأخير بس
  const s5 = r10({ shift: { ...T10, grace_minutes: 5 }, shifts: [{ ...T10, grace_minutes: 5 }], punches: [...D('01', '10:20', '18:55'), ...D('02', '10:05', '18:55'), ...D('03', '10:20', '18:54')] });
  assert.deepEqual(['01', '02', '03'].map((d) => on(s5, `2026-12-${d}`).deductDays), [0.25, 0, 0.5]);   // سماح الانصراف 5 دقايق حتى للي اتأخر
  assert.deepEqual(g('07'), [60, 0, 0.25]);
  const off = r10({ settings: { ...ST, rules: { flex: { enabled: false } } }, punches: D('01', '09:00', '18:00') });
  assert.equal(on(off, '2026-12-01').earlyMin, 60);
});
test('a late permission is not worked back; a half day follows the arrival too', () => {
  const requests = [{ type: 'late', status: 'approved', start_date: '2026-12-01', end_date: '2026-12-01', minutes: 60 }, { type: 'half', half: 'second', status: 'approved', start_date: '2026-12-02', end_date: '2026-12-02' }];
  const ds = r10({ requests, punches: [...D('01', '11:00', '19:00'), ...D('02', '09:00', '13:30')] });
  assert.deepEqual([on(ds, '2026-12-01').deductDays, on(ds, '2026-12-01').earlyMin, on(ds, '2026-12-01').permHours], [0, 0, 1]);
  assert.deepEqual([on(ds, '2026-12-02').deductDays, on(ds, '2026-12-02').earlyMin], [0.5, 0]);
});
const hourIsDay = { late: { tiers: [{ up_to: 30, days: 0.25 }, { up_to: 100000, days: 1 }] } };
test('month end: hours left remove the biggest deduction they can cover', () => {
  const punches = [...D('01', '10:20', '19:20'), ...D('02', '11:00', '20:00'), ...D('03', '10:20', '19:20')];
  const requests = [{ type: 'early', status: 'approved', start_date: '2026-12-05', end_date: '2026-12-05', minutes: 120 }, { type: 'early', status: 'approved', start_date: '2026-12-06', end_date: '2026-12-06', minutes: 60 }];
  const o = { punches: [...punches, ...D('05', '10:00', '17:00'), ...D('06', '10:00', '18:00')], requests, settings: { ...ST, rules: hourIsDay } };
  const ded = (x) => ['01', '02', '03'].map((d) => on(x, `2026-12-${d}`).deductDays);
  assert.deepEqual(ded(r10(o)), [0.25, 1, 0.25]);
  assert.deepEqual(ded(r10({ ...o, settle: undefined })), [0.25, 1, 0.25]);      // لسه في نص الشهر
  const end = r10({ ...o, settle: true });
  assert.deepEqual(ded(end), [0.25, 0, 0.25]);                                   // ساعة واحدة فاضلة: راحت لليوم الكامل
  assert.ok(on(end, '2026-12-02').flags.some((f) => f.startsWith('اتشال خصم 1 يوم')));
  assert.deepEqual(ded(r10({ ...o, settle: undefined, today: '2026-12-27' })), [0.25, 0, 0.25]);   // آخر يوم في الشهر
  assert.deepEqual(ded(r10({ ...o, requests: [], punches, settle: true })), [0, 0, 0]);            // 4 ساعات فاضلة: التلاتة
});
test('month end: more than two hours is not coverable, future permissions keep their hours, waived days cost none', () => {
  const big = r10({ settle: true, punches: D('01', '12:30', '21:30') });
  assert.deepEqual([on(big, '2026-12-01').deductDays, on(big, '2026-12-01').permHours], [1, 0]);
  const requests = [1, 2, 3, 5].map((n) => ({ type: 'early', status: 'approved', start_date: `2026-12-2${n}`, end_date: `2026-12-2${n}`, minutes: 60 }));
  assert.equal(on(r10({ settle: true, requests, punches: D('01', '10:30', '19:30') }), '2026-12-01').deductDays, 0.25);
  const ex = r10({ settle: true, exceptions: [{ day: '2026-12-01', waive_deduction: true, reason: 'x' }], punches: D('01', '10:30', '19:30') });
  assert.equal(on(ex, '2026-12-01').permHours, 0);
  // اتأخر ساعة ومشي في ميعاد الوردية: إذن ساعة بيشيله
  const both = on(r10({ settle: true, punches: D('01', '11:00', '19:00') }), '2026-12-01');
  assert.deepEqual([both.deductDays, both.permHours], [0, 1]);
});
test('overtime: anything over the shift hours from the arrival, when the rule is on', () => {
  const m = (a, b) => on(r10({ punches: D('01', a, b) }), '2026-12-01').otMin || 0;
  assert.deepEqual([m('10:00', '20:00'), m('10:30', '20:00'), m('09:00', '18:00'), m('09:00', '19:00'), m('09:00', '19:10'), m('10:30', '19:00')], [60, 60, 0, 60, 70, 0]);
  const pay = (enabled) => { const settings = { ...ST, rules: { overtime: { enabled, after_min: 0, round_to: 1, multiplier: 1 } } }; return summarize(r10({ settings, punches: D('01', '10:00', '20:00') }), E, settings).totals.otMin; };
  assert.deepEqual([pay(true), pay(false)], [60, 0]);
});
