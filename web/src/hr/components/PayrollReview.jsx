import React, { useMemo, useState } from 'react';
import { findEmployee } from '../lib/data.js';
import { money, dayLabel, num } from '../lib/format.js';
import { dayEffect } from './ui.jsx';
import { ExceptionButton } from './DayActions.jsx';
import { DayModal } from '../pages/EmployeeDetail.jsx';

const BIG = 0.2;   // خصم أكتر من خُمس المرتب
const BAD = 'bad'; const WARN = 'warn';

// كل حاجة محتاجة نظرة قبل اعتماد المرتبات. rows: [{ e, p }] من employeePeriod
export function reviewItems(ctx, rows, period) {
  const out = []; const to = period.to < ctx.today ? period.to : ctx.today;
  const add = (level, title, list) => list.length && out.push({ level, title, list });
  const act = rows.filter((r) => r.e.active);
  const inPeriod = (d) => d >= period.from && d <= period.to;
  const name = (id) => ctx.employees.find((e) => e.id === id);
  add(BAD, 'من غير مرتب متسجل', act.filter((r) => !(r.p.money.base > 0) && !(+r.e.base_salary > 0) && !(+r.e.daily_rate > 0) && !(+r.e.hourly_rate > 0)).map((r) => ({ e: r.e })));
  add(BAD, 'من غير وردية ولا مواعيد خاصة (بيتحسبوا على 9 لـ 5)', act.filter((r) => !r.e.shift_id && !r.e.custom_start && !(ctx.assignments || []).some((a) => a.employee_id === r.e.id && !a.is_history && a.from_date <= period.to && a.to_date >= period.from)).map((r) => ({ e: r.e })));
  add(BAD, 'مالهمش ولا بصمة (غيابهم مش متحسب)', act.filter((r) => r.p.days.some((d) => d.status === 'no_punch') && !r.p.days.some((d) => d.in != null || d.out != null)).map((r) => ({ e: r.e })));
  // أرقام بصمة بتبصم في الفترة ومش مربوطة بحد
  const un = new Map();
  for (const p of ctx.punches) { const d = p.punched_at.slice(0, 10); if (!inPeriod(d)) continue; const k = `${p.device_sn}|${p.device_user_id}`; if (!un.has(k) && !findEmployee(ctx, p.device_sn, p.device_user_id)) un.set(k, p); }
  if (un.size) out.push({ level: BAD, title: 'أرقام بصمة مش مربوطة بموظف', list: [...un.values()].map((p) => ({ text: `رقم ${p.device_user_id}`, href: '#/hr/devices' })) });
  // يوم شغل كامل من غير ولا بصمة: غالباً الجهاز كان واقف أو إجازة ماتسجلتش
  const byDay = {};
  for (const r of act) for (const d of r.p.days) if (d.date < ctx.today && d.date <= to) { const b = (byDay[d.date] ||= { abs: 0, pres: 0 }); if (d.status === 'absent') b.abs++; if (d.in != null || d.out != null) b.pres++; }
  add(BAD, 'أيام الكل غايب فيها (الجهاز كان واقف؟ ولا إجازة ماتسجلتش؟)', Object.entries(byDay).filter(([, b]) => b.abs >= 2 && !b.pres).map(([d, b]) => ({ text: `${dayLabel(d)}: ${b.abs} غياب`, href: `#/hr/attendance?d=${d}` })));
  add(BAD, 'طلبات لسه مااتردش عليها', ctx.requests.filter((r) => r.status === 'pending' && r.start_date <= period.to && r.end_date >= period.from).map((r) => ({ e: name(r.employee_id), href: '#/hr/requests' })).filter((x) => x.e));
  add(BAD, 'اعتراضات لسه مااتردش عليها', (ctx.appeals || []).filter((a) => a.status === 'pending' && inPeriod(a.day)).map((a) => ({ e: name(a.employee_id), text: dayLabel(a.day, false), href: '#/hr/requests?v=appeals' })).filter((x) => x.e));
  const days = (f) => act.flatMap((r) => r.p.days.filter((d) => d.date < ctx.today && !d.exception && f(d)).map((d) => ({ e: r.e, d })));
  add(WARN, 'بصمة ناقصة', days((d) => d.flags.includes('بصمة ناقصة')));
  add(WARN, 'غياب فوق المسموح (خصم وجزاء)', days((d) => d.penaltyDays > 0));
  add(WARN, `خصمهم أكتر من ${BIG * 100}% من المرتب`, act.map((r) => ({ e: r.e, v: (r.p.money.absence || 0) + (r.p.money.late || 0) + (r.p.money.penalties || 0) + (r.p.money.otherDeductions || 0), b: r.p.money.base || 0 }))
    .filter((x) => x.b > 0 && x.v > x.b * BIG).map((x) => ({ e: x.e, text: `${money(x.v)} ج.م (${num(Math.round((x.v / x.b) * 100))}%)` })));
  return out;
}

export default function PayrollReview({ ctx, me, reload, items }) {
  const [open, setOpen] = useState(null); const [all, setAll] = useState({});
  const n = useMemo(() => items.reduce((s, i) => s + i.list.length, 0), [items]);
  if (!items.length) return <div className="card" style={{ borderInlineStart: '4px solid #1E8E5A' }}><h2>المراجعة قبل الاعتماد</h2><div className="green">كله تمام، مفيش حاجة محتاجة مراجعة.</div></div>;
  return (
    <div className="card" style={{ borderInlineStart: `4px solid ${items.some((i) => i.level === BAD) ? '#B3261E' : '#E8B931'}` }}>
      <h2>المراجعة قبل الاعتماد: {n} حاجة محتاجة نظرة</h2>
      <div className="muted small">الأحمر حلّه قبل ما تعتمد. الأصفر بصّ عليه بس، وممكن يكون مظبوط.</div>
      {items.map((it) => {
        const list = all[it.title] ? it.list : it.list.slice(0, 6);
        return (
          <div key={it.title} className="stack" style={{ gap: 6, borderTop: '1px solid #EEF0ED', paddingTop: 10 }}>
            <div className="bold"><span className={`chip ${it.level === BAD ? 'c-red' : 'c-amber'}`}>{it.list.length}</span> {it.title}</div>
            {list.map((x, i) => (
              <div key={i} className="between" style={{ flexWrap: 'wrap', gap: 6 }}>
                <span>{x.e && <a className="bold" href={`#/hr/employee/${x.e.id}`}>{x.e.full_name}</a>}{x.d && <> · {dayLabel(x.d.date)} <span className="red">{dayEffect(x.d)}</span></>}{x.text && <>{x.e ? ' · ' : ''}{x.text}</>}</span>
                <span style={{ display: 'flex', gap: 6 }}>{x.d && <><button className="btn sm" onClick={() => setOpen(x)}>افتح اليوم</button><ExceptionButton d={x.d} emp={x.e} ctx={ctx} me={me} reload={reload} /></>}{x.href && <a className="btn sm" href={x.href}>روح لها</a>}</span>
              </div>
            ))}
            {it.list.length > 6 && <button className="btn sm" style={{ alignSelf: 'flex-start' }} onClick={() => setAll({ ...all, [it.title]: !all[it.title] })}>{all[it.title] ? 'أقل' : `كلهم (${it.list.length})`}</button>}
          </div>
        );
      })}
      {open && <DayModal d={open.d} emp={open.e} ctx={ctx} me={me} reload={reload} onClose={() => setOpen(null)} />}
    </div>
  );
}
