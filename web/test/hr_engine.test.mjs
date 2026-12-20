import test from 'node:test';
import assert from 'node:assert/strict';
import { computeDays, summarize, periodFor, periodByKey, requestImpact, annualBalance } from '../src/hr/lib/engine.js';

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
  const days = computeDays({ ...base, punches: ps });
  const d1 = days.find((d) => d.date === '2026-12-01'); const d2 = days.find((d) => d.date === '2026-12-02');
  assert.equal(d1.deductDays, 0);
  assert.equal(d2.deductDays, 0.25);
});

test('approved late permission excuses; 3rd permission costs quarter day', () => {
  const dates = ['2026-12-01', '2026-12-02', '2026-12-05'];
  const ps = full('2026-01-01', per.to, dates);
  const reqs = [];
  for (const d of dates) { ps.push(P(d, '10:30'), P(d, '17:00')); reqs.push({ type: 'late', status: 'approved', start_date: d, end_date: d, minutes: 120 }); }
  const days = computeDays({ ...base, punches: ps, requests: reqs });
  const s = summarize(days, emp, settings);
  assert.equal(s.totals.permissions, 3);
  assert.equal(s.money.late, 50);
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
  const punches = full('2026-01-01', '2026-12-19', ['2026-03-03', '2026-06-06']);
  const b = annualBalance({ ...base, today: '2026-12-19', to: '2026-12-19', punches, requests: [] });
  assert.equal(b.remaining, 19);
});

test('adjustments add up', () => {
  const days = computeDays({ ...base, punches: full('2026-01-01', per.to) });
  const s = summarize(days, emp, settings, [{ kind: 'overtime', amount: 300 }, { kind: 'commission', amount: 450 }, { kind: 'penalty', days: 0.5 }]);
  assert.equal(s.money.net, 6650);
});
