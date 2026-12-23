import React, { useMemo } from 'react';
import { employeePeriod, findEmployee } from '../lib/data.js';
import { openYears } from './LeaveYear.jsx';
import { periodFor, addDays } from '../lib/engine.js';
import { dayLabel, timeLabel, ago } from '../lib/format.js';
import { DayStatus } from '../components/ui.jsx';
import RequestCard from '../components/Decide.jsx';
import AppSetup from '../components/AppSetup.jsx';
import { AppealCard } from '../components/DayActions.jsx';
import { probationDue } from '../lib/onboarding.js';
import { expiringDocs, DOC_KINDS } from '../components/PayExtras.jsx';

export default function HrDashboard({ me, ctx, reload }) {
  const view = useMemo(() => {
    const period = periodFor(ctx.today, ctx.settings.payroll_start_day);
    const yesterday = addDays(ctx.today, -1);
    const active = ctx.employees.filter((e) => e.active);
    const rows = active.map((e) => {
      const p = employeePeriod(ctx, e, period);
      return { e, p, today: p.days.find((d) => d.date === ctx.today), yday: p.days.find((d) => d.date === yesterday) };
    });
    const c = { present: 0, late: 0, absent: 0, leave: 0, notYet: 0, noPunch: 0, off: 0 };
    for (const r of rows) {
      const s = r.today?.status;
      if (s === 'present' || s === 'mission') { c.present++; if (r.today.lateMin && !r.today.flags.includes('في السماح')) c.late++; }
      else if (s === 'absent') c.absent++;
      else if (['leave', 'sick', 'unpaid'].includes(s)) c.leave++;
      else if (s === 'today') c.notYet++;
      else if (s === 'no_punch') c.noPunch++;
      else c.off++;
    }
    const alerts = [];
    for (const r of rows) {
      const beyond = r.p.days.filter((d) => d.penaltyDays > 0 && !d.exception);
      if (beyond.length) alerts.push({ c: '#B3261E', t: `${r.e.full_name}: ${beyond.length} يوم غياب فوق المسموح في الفترة دي (خصم + جزاء).`, href: `#/hr/employee/${r.e.id}` });
      const warn = r.p.days.filter((d) => d.flags.some((f) => f.includes('إنذار')));
      if (warn.length) alerts.push({ c: '#9A5B00', t: `${r.e.full_name}: اتأخر ${r.p.totals.late} مرة في الفترة دي ووصل للإنذار.`, href: `#/hr/employee/${r.e.id}` });
      if (r.yday?.flags.includes('بصمة ناقصة')) alerts.push({ c: '#4B3F72', t: `${r.e.full_name}: بصمة ناقصة امبارح.`, href: `#/hr/attendance?d=${yesterday}` });
    }
    const oldYear = +ctx.today.slice(0, 4) - 1;
    if (ctx.today.slice(5, 7) <= '03' && ctx.since <= `${oldYear}-01-01`) {
      const n = openYears(ctx, oldYear).length;
      if (n) alerts.push({ c: '#0E3B30', t: `${n} موظف ليهم رصيد إجازات من ${oldYear} لسه ماتقفلش (ترحيل أو فلوس).`, href: '#/hr/leave-year' });
    }
    for (const e of probationDue(ctx)) alerts.push({ c: '#9A5B00', t: `${e.full_name}: فترة الاختبار ${e.probation_end < ctx.today ? 'خلصت' : 'بتخلص'} ${dayLabel(e.probation_end)}.`, href: '#/hr/onboarding' });
    const seen = new Map();
    for (const p of ctx.punches) { const k = `${p.device_sn}|${p.device_user_id}`; if (!seen.has(k) && !findEmployee(ctx, p.device_sn, p.device_user_id)) seen.set(k, p); }
    if (seen.size) alerts.push({ c: '#1F4E8C', t: `فيه ${seen.size} رقم بصمة مش متربط بموظف. اربطهم من «أجهزة البصمة».`, href: '#/hr/devices' });
    const nextHoliday = ctx.holidays.find((h) => h.day >= ctx.today);
    return { rows, c, alerts, nextHoliday, total: active.length };
  }, [ctx]);

  const pending = ctx.requests.filter((r) => r.status === 'pending');
  const appeals = (ctx.appeals || []).filter((a) => a.status === 'pending');
  const dayOf = (a) => view.rows.find((r) => r.e.id === a.employee_id)?.p.days.find((d) => d.date === a.day);
  const todayPunches = ctx.punches.filter((p) => p.punched_at.startsWith(ctx.today)).length;
  return (
    <div className="page">
      <div className="between">
        <h1>النهارده · {dayLabel(ctx.today)}</h1>
        <div className="card" style={{ flexDirection: 'row', alignItems: 'center', padding: '10px 14px', flexWrap: 'wrap' }}>
          <span className="dot" style={{ background: ctx.settings.device_last_seen && Date.now() - new Date(ctx.settings.device_last_seen) < 30 * 60000 ? '#1E8E5A' : '#B3261E' }} />
          <span className="small">جهاز البصمة · آخر بصمات وصلت {ago(ctx.settings.device_last_seen)} · {todayPunches} بصمة النهارده</span>
          <button className="btn sm" onClick={reload}>تحديث</button>
          <a className="btn primary sm" href="#/hr/attendance">ارفع شيت البصمة</a>
        </div>
      </div>

      <AppSetup compact />
      {expiringDocs(ctx).length > 0 && (
        <div className="card" style={{ borderInlineStart: '4px solid #E8B931' }}>
          <h3>ملفات خلصت أو هتخلص خلال شهر</h3>
          {expiringDocs(ctx).map((d) => (
            <div key={d.id} className="between"><span><a href={`#/hr/employee/${d.employee_id}`} className="bold">{d.emp.full_name}</a> · {DOC_KINDS[d.kind]} · {d.name}</span>
              <span className={`chip ${d.expires_on < ctx.today ? 'c-red' : 'c-amber'}`}>{d.expires_on < ctx.today ? 'خلص' : 'بيخلص'} {dayLabel(d.expires_on, false)}</span></div>
          ))}
        </div>
      )}
      <div className="stats">
        <div className="stat"><div className="muted">حاضر</div><div className="v green">{view.c.present} <small>من {view.total}</small></div></div>
        <div className="stat"><div className="muted">متأخر</div><div className="v amber">{view.c.late}</div></div>
        <div className="stat"><div className="muted">غايب</div><div className="v red">{view.c.absent}</div></div>
        <div className="stat"><div className="muted">لسه ماحضرش</div><div className="v">{view.c.notYet}</div></div>
        <div className="stat"><div className="muted">إجازة</div><div className="v">{view.c.leave}</div></div>
        {view.c.noPunch > 0 && <div className="stat"><div className="muted">مش على البصمة</div><div className="v">{view.c.noPunch}</div></div>}
        <div className="stat"><div className="muted">طلبات مستنياك</div><div className="v green">{pending.length + appeals.length}</div></div>
      </div>

      <div className="row">
        <div className="card grow">
          <h2>طلبات مستنية قرارك</h2>
          {appeals.map((a) => <AppealCard key={a.id} a={a} ctx={ctx} day={dayOf(a)} reload={reload} />)}
          {pending.length + appeals.length === 0 && <div className="empty">مفيش طلبات مستنية</div>}
          {pending.map((r) => <RequestCard key={r.id} r={r} ctx={ctx} me={me} reload={reload} />)}
        </div>
        <div className="grow2 stack" style={{ gap: 16 }}>
          <div className="card">
            <div className="between"><h2>حضور النهارده</h2><a href="#/hr/attendance" className="small">التفاصيل</a></div>
            <div className="scroll">
              <table className="t">
                <thead><tr><th scope="col">الموظف</th><th scope="col">حضور</th><th scope="col">انصراف</th><th scope="col">الحالة</th></tr></thead>
                <tbody>{view.rows.map((r) => (
                  <tr key={r.e.id} className="click" onClick={() => { window.location.hash = `/hr/employee/${r.e.id}`; }}>
                    <th scope="row" style={{ fontWeight: 600 }}>{r.e.full_name}</th>
                    <td>{timeLabel(r.today?.in)}</td><td>{timeLabel(r.today?.out)}</td>
                    <td>{r.today && <DayStatus d={r.today} />}</td>
                  </tr>
                ))}</tbody>
              </table>
            </div>
          </div>
          <div className="card">
            <h2>محتاج انتباهك</h2>
            {view.alerts.length === 0 && !view.nextHoliday && <div className="muted">كله تمام.</div>}
            {view.alerts.map((a, i) => <div key={i} className="alert"><span className="dot" style={{ background: a.c }} /><a href={a.href} style={{ color: 'inherit' }}>{a.t}</a></div>)}
            {view.nextHoliday && <div className="alert"><span className="dot" style={{ background: '#1F4E8C' }} /><span>الإجازة الرسمية الجاية: {view.nextHoliday.name} · {dayLabel(view.nextHoliday.day)}</span></div>}
          </div>
        </div>
      </div>
    </div>
  );
}
