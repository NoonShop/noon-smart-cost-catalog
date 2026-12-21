import { supabase, fetchAll, must } from './supabase.js';
import { periodFor, cairoToday, computeDays, summarize, annualBalance } from './engine.js';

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
  const start = since || `${periodFor(today, settings.payroll_start_day).from.slice(0, 4)}-01-01`;
  const [devices, deviceUsers] = await Promise.all([
    supabase.from('hr_devices').select('*').order('created_at').then((r) => r.data || []),
    supabase.from('hr_device_users').select('*').then((r) => r.data || []),
  ]);
  const [punches, requests, exceptions, adjustments] = await Promise.all([
    fetchAll(() => supabase.from('hr_punches').select('id,device_sn,device_user_id,punched_at,source,note').gte('punched_at', start).order('punched_at')),
    fetchAll(() => supabase.from('hr_requests').select('*').gte('end_date', start).order('created_at', { ascending: false })),
    fetchAll(() => supabase.from('hr_exceptions').select('*').gte('day', start)),
    fetchAll(() => supabase.from('hr_adjustments').select('*').order('created_at')),
  ]);
  return { today, since: start, access, settings, shifts, holidays, employees, teams, punches, requests, exceptions, adjustments, devices, deviceUsers };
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

export function engineInput(ctx, emp, from, to) {
  return {
    emp, settings: ctx.settings, from, to, today: ctx.today,
    shift: ctx.shifts.find((s) => s.id === emp.shift_id),
    punches: ctx.punches.filter((p) => punchBelongs(emp, p)),
    requests: ctx.requests.filter((r) => r.employee_id === emp.id),
    exceptions: ctx.exceptions.filter((x) => x.employee_id === emp.id),
    holidays: ctx.holidays,
  };
}

export function employeePeriod(ctx, emp, period) {
  const input = engineInput(ctx, emp, period.from, period.to);
  const days = computeDays(input);
  const adj = ctx.adjustments.filter((a) => a.employee_id === emp.id && a.period_key === period.key);
  const sum = summarize(days, emp, ctx.settings, adj);
  return { input, days, adj, ...sum };
}

export function employeeBalance(ctx, emp) {
  return annualBalance({ ...engineInput(ctx, emp, `${ctx.today.slice(0, 4)}-01-01`, ctx.today), to: ctx.today });
}
