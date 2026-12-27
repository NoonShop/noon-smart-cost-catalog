import React, { useEffect, useMemo, useState } from 'react';
import { supabase } from '../lib/supabase.js';
import { employeePeriod, findEmployee, scheduleOf, teamName } from '../lib/data.js';
import { openYears } from './LeaveYear.jsx';
import { periodFor, periodByKey, shiftPeriodKey, addDays, daysBetween, STATUS_LABELS } from '../lib/engine.js';
import { dayLabel, timeLabel, ago, money, periodLabel } from '../lib/format.js';
import { reqTitle, reqWhen } from '../components/ui.jsx';
import RequestCard from '../components/Decide.jsx';
import AppSetup from '../components/AppSetup.jsx';
import { AppealCard } from '../components/DayActions.jsx';
import { ServiceCard, serviceText } from '../components/ServiceBits.jsx';
import { reviewItems } from '../components/PayrollReview.jsx';
import { probationDue } from '../lib/onboarding.js';
import { endingContracts, inDays, missingOf, upcoming } from '../lib/info.js';
import { expiringDocs, DOC_KINDS } from '../components/PayExtras.jsx';

const GREEN = '#1E8E5A', AMBER = '#C98500', RED = '#B3261E', BLUE = '#4A78C2';
// حالة الموظف النهارده في كلمة واحدة
const bucket = (d) => {
  const s = d?.status;
  if (s === 'present' || s === 'mission') return d.lateMin && !d.flags.includes('في السماح') ? 'late' : 'ontime';
  if (s === 'absent') return 'absent';
  if (['leave', 'sick', 'unpaid'].includes(s)) return 'leave';
  return s === 'today' ? 'notYet' : s === 'no_punch' ? 'noPunch' : 'off';
};
const ORDER = { absent: 0, late: 1, notYet: 2, leave: 3, ontime: 4, off: 5, noPunch: 6 };

const dur = (m) => { const h = Math.floor(m / 60); const x = Math.round(m % 60); return [h && `${h} س`, (x || !h) && `${x} د`].filter(Boolean).join(' '); };
const durShort = (m) => (m >= 600 ? `${Math.round(m / 60)} س` : dur(m));
const hourLabel = (m) => { const h = Math.floor(m / 60) % 24; return `${h % 12 || 12} ${h >= 12 ? 'م' : 'ص'}`; };
const cairoNow = () => { const [h, m] = new Date().toLocaleTimeString('en-GB', { timeZone: 'Africa/Cairo', hour: '2-digit', minute: '2-digit' }).split(':').map(Number); return h * 60 + m; };
const NO_TEAM = 'من غير فريق';

// ساعة الحضور: كل موظف سطر على محور اليوم. الشريط الباهت ورديته، والملوّن وقت وجوده، والمخطط تأخيره
function DayBoard({ ctx, rows, counts, teams, online, punches }) {
  const [now, setNow] = useState(cairoNow); const [show, setShow] = useState(''); const [team, setTeam] = useState(''); const [all, setAll] = useState(false);
  useEffect(() => { const t = setInterval(() => setNow(cairoNow()), 60000); return () => clearInterval(t); }, []);
  const here = counts.ontime + counts.late; const onDay = rows.filter((r) => !['off', 'noPunch'].includes(r.b) || r.today?.in != null);
  const expected = onDay.filter((r) => r.b !== 'off').length;
  const F = [['here', 'حاضر', here], ['late', 'متأخر', counts.late], ['absent', 'غايب', counts.absent], ['notYet', 'لسه ماحضرش', counts.notYet], ['leave', 'إجازة', counts.leave]];
  const inTeam = (r) => !team || (teamName(ctx, r.e.team_id) || NO_TEAM) === team;
  const list = onDay.filter((r) => inTeam(r) && (!show || (show === 'here' ? ['ontime', 'late'].includes(r.b) : r.b === show)));
  const shown = all ? list : list.slice(0, 12);
  const span = onDay.map((r) => ({ r, s: scheduleOf(ctx, r.e, ctx.today) }));
  const base = Math.max(0, Math.floor((Math.min(...(span.length ? span.flatMap(({ r, s }) => [s.start, r.today?.in ?? s.start]) : [540])) - 20) / 60) * 60);
  const hi = Math.ceil((Math.max(...(span.length ? span.flatMap(({ r, s }) => [s.end, r.today?.out ?? s.end]) : [1020])) + 20) / 60) * 60;
  const pos = (m) => ((Math.max(base, Math.min(hi, m)) - base) / (hi - base)) * 100;
  const box = (x, y) => ({ insetInlineStart: `${pos(x)}%`, width: `${Math.max(0, pos(y) - pos(x))}%` });
  const hours = []; const step = hi - base > 960 ? 180 : 120; for (let h = Math.ceil(base / step) * step; h < hi; h += step) hours.push(h);
  const rest = rows.filter((r) => r.b === 'off' && r.today?.in == null && inTeam(r)); const non = rows.filter((r) => r.b === 'noPunch' && inTeam(r));
  const nowIn = now >= base && now <= hi;
  return (
    <section className="db-board" aria-label="الحضور النهارده">
      <header>
        <div>
          <h1>{dayLabel(ctx.today)}</h1>
          <p>{expected ? <>{here} من {expected} وصلوا</> : 'النهارده راحة'}</p>
        </div>
        <div className="db-device"><i className={online ? 'ok' : 'bad'} />{online ? 'جهاز البصمة متوصل' : `جهاز البصمة مقطوع، آخر بصمات ${ago(ctx.settings.device_last_seen)}`}<span>{punches} بصمة النهارده</span></div>
      </header>
      <div className="db-filters">
        {F.map(([k, l, v]) => <button key={k} data-k={k} className={v ? '' : 'zero'} aria-pressed={show === k} disabled={!v && show !== k} onClick={() => setShow(show === k ? '' : k)}><i className={k} /><b>{v}</b> {l}</button>)}
        {teams.length > 1 && <select aria-label="الفريق" value={team} onChange={(e) => setTeam(e.target.value)}><option value="">كل الفرق</option>{teams.map(([n, t]) => <option key={n} value={n}>{n} ({t.here} من {t.n})</option>)}</select>}
      </div>
      {onDay.length > 0 && <div className="db-day">
        <div className="db-axis" aria-hidden="true"><span /><div>{hours.filter((h) => !nowIn || Math.abs(h - now) > (hi - base) / 11).map((h) => <span key={h} style={{ insetInlineStart: `${pos(h)}%` }}>{hourLabel(h)}</span>)}</div><span /></div>
        <div className="db-lines">
          <div className="db-grid" aria-hidden="true"><div>{hours.map((h) => <i key={h} style={{ insetInlineStart: `${pos(h)}%` }} />)}{nowIn && <em style={{ insetInlineStart: `${pos(now)}%` }}><span>{timeLabel(now)}</span></em>}</div></div>
          {shown.map((r) => {
            const s = scheduleOf(ctx, r.e, ctx.today); const d = r.today || {}; const off = r.b === 'off';
            const end = d.out ?? (now > s.end ? Math.max(s.end, d.in ?? 0) : Math.max(now, d.in ?? 0)); const waited = r.b === 'notYet' ? now - s.start : 0;
            const label = d.in != null ? `${timeLabel(d.in)}${d.out != null ? ` – ${timeLabel(d.out)}` : ''}` : r.b === 'absent' ? 'غايب' : r.b === 'leave' ? (STATUS_LABELS[d.status] || 'إجازة') : d.status === 'mission' ? 'مأمورية' : waited > 0 ? `متأخر ${dur(waited)}` : 'لسه';
            return (
              <a key={r.e.id} className={`db-line ${r.b}`} href={`#/hr/employee/${r.e.id}`} title={`${r.e.full_name}: ${label}`}>
                <span className="who">{r.e.full_name}</span>
                <span className="track">
                  {!off && <i className="shift" style={box(s.start, s.end)} />}
                  {r.b === 'late' && <i className="gap" style={box(s.start, d.in)} />}
                  {waited > 0 && <i className="gap" style={box(s.start, now)} />}
                  {d.in != null && <i className={`in ${d.out == null ? 'open' : ''}`} style={box(d.in, end)} />}
                </span>
                <span className="at">{label}{r.b === 'late' && <small>متأخر {dur(d.lateMin)}</small>}</span>
              </a>);
          })}
          {!list.length && <div className="db-none">محدش</div>}
        </div>
      </div>}
      {(shown.length < list.length || rest.length > 0 || non.length > 0 || onDay.length > 0) && <footer>
        {shown.length < list.length && <button onClick={() => setAll(true)}>اعرض كلهم ({list.length})</button>}
        {rest.length > 0 && <span>راحة النهارده: {rest.length > 6 ? `${rest.length} موظف` : rest.map((r) => r.e.full_name).join('، ')}</span>}
        {non.length > 0 && <span data-k="noPunch">مش على البصمة: {non.length > 6 ? `${non.length} موظف` : non.map((r) => r.e.full_name).join('، ')}</span>}
        <a href="#/hr/attendance">صفحة الحضور</a>
      </footer>}
    </section>
  );
}

// آخر أيام الشغل: حضر في ميعاده / متأخر / إجازة / غايب
function DaysChart({ days }) {
  const [on, setOn] = useState(null); const max = Math.max(1, ...days.map((d) => d.n)); const cur = days.find((d) => d.date === on) || days[days.length - 1];
  const S = [['ontime', 'في ميعاده', GREEN], ['late', 'متأخر', AMBER], ['leave', 'إجازة', BLUE], ['absent', 'غايب', RED]];
  if (!days.length) return <div className="muted">الرسم بيظهر بعد أول يوم شغل فيه بصمات.</div>;
  return (
    <div className="stack">
      <div className="between"><b>{dayLabel(cur.date)}</b><div className="dash-legend">{S.map(([k, l, c]) => <span key={k}><i style={{ background: c }} />{l} <b>{cur[k]}</b></span>)}</div></div>
      <div className="dash-chart" onMouseLeave={() => setOn(null)}>
        {days.map((d) => (
          <a key={d.date} href={`#/hr/attendance?d=${d.date}`} className={cur.date === d.date ? 'on' : ''} onMouseEnter={() => setOn(d.date)} onFocus={() => setOn(d.date)}
            aria-label={`${dayLabel(d.date)}: ${S.map(([k, l]) => `${l} ${d[k]}`).join('، ')}`}>
            <span className="col">{[...S].reverse().map(([k, , c]) => d[k] > 0 && <i key={k} style={{ height: `${(d[k] / max) * 100}%`, background: c }} />)}</span>
            <span className="x">{+d.date.slice(8)}</span></a>
        ))}
      </div>
    </div>
  );
}

// الشهر ده مقابل نفس عدد الأيام من اللي فات
function MonthCompare({ m }) {
  if (!m.cur) return <div className="muted">شهر المرتب لسه بادئ، المقارنة بتظهر من بكرة.</div>;
  const rate = (x) => (x.due ? Math.round((x.ontime / x.due) * 100) : null);
  const R = [['حضور في الميعاد', rate(m.cur), m.prev && rate(m.prev), (v) => (v == null ? '—' : `${v}%`), 1], ['وقت التأخير', m.cur.late, m.prev?.late, durShort, -1], ['أيام الغياب', m.cur.absent, m.prev?.absent, String, -1], ['بصمة ناقصة', m.cur.missing, m.prev?.missing, String, -1]];
  return (
    <table className="db-cmp"><thead><tr><th scope="col"><span className="sr">البند</span></th><th scope="col">الشهر ده</th>{m.prev && <th scope="col">اللي فات</th>}{m.prev && <th scope="col">الفرق</th>}</tr></thead>
      <tbody>{R.map(([l, a, b, f, good]) => { const diff = a != null && b != null ? a - b : null; const ok = diff * good > 0; return <tr key={l}><th scope="row">{l}</th><td><b>{f(a)}</b></td>{m.prev && <td className="muted">{f(b)}</td>}{m.prev && <td className={diff ? (ok ? 'green' : 'red') : 'muted'}>{diff ? `${ok ? 'أحسن' : 'أسوأ'} ${f(Math.abs(diff))}` : 'زي ما هو'}</td>}</tr>; })}</tbody></table>
  );
}

// كل قرار سطر، وبيتفتح في مكانه
function Decisions({ items, today }) {
  const [open, setOpen] = useState(null); const [all, setAll] = useState(false);
  return (
    <section className="card db-panel">
      <div className="between"><h2>مستني قرارك</h2>{items.length > 0 && <b className="db-n">{items.length}</b>}</div>
      {!items.length && <div className="db-empty">مفيش طلبات مستنية. أي طلب جديد هيظهر هنا.</div>}
      {items.length > 0 && <div className="db-dec">{(all ? items : items.slice(0, 6)).map((t) => {
        const age = daysBetween(new Date(t.at).toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' }), today);
        return <div key={t.k} className={open === t.k ? 'open' : ''}>
          <button aria-expanded={open === t.k} onClick={() => setOpen(open === t.k ? null : t.k)}><span className="w"><b>{t.who}</b><span>{t.what}</span>{t.why && <small>{t.why}</small>}</span><span className={`age ${age >= 2 ? 'old' : ''}`}>{age <= 0 ? 'النهارده' : age === 1 ? 'امبارح' : `من ${age} يوم`}</span><span className="btn sm">{open === t.k ? 'اقفل' : 'راجع'}</span></button>
          {open === t.k && <div className="body">{t.el}</div>}
        </div>; })}</div>}
      {items.length > 6 && <button className="btn sm" style={{ alignSelf: 'flex-start' }} onClick={() => setAll(!all)}>{all ? 'أقل' : `اعرض كلهم (${items.length})`}</button>}
    </section>
  );
}

function PayCard({ ctx, rows, period }) {
  const prev = shiftPeriodKey(period.key, -1); const [last, setLast] = useState(null);
  useEffect(() => {
    let live = true;
    Promise.all([supabase.from('hr_payroll_runs').select('data').eq('period_key', prev).maybeSingle(), supabase.from('hr_salary_payments').select('employee_id').eq('period_key', prev)])
      .then(([r, p]) => { if (live) setLast({ lines: r.data?.data?.lines || null, paid: (p.data || []).length }); }, () => {});
    return () => { live = false; };
  }, [prev]);
  const pay = useMemo(() => rows.map(({ e, p }) => ({ e, p })), [rows]);
  const net = pay.reduce((s, r) => s + r.p.money.net, 0); const ded = pay.reduce((s, r) => s + r.p.money.absence + r.p.money.late + r.p.money.penalties, 0);
  const review = useMemo(() => reviewItems(ctx, pay, period).filter((i) => i.level === 'bad').reduce((s, i) => s + i.list.length, 0), [ctx, pay, period]);
  const left = daysBetween(ctx.today, period.to); const len = daysBetween(period.from, period.to) + 1;
  const due = last?.lines ? last.lines.filter((l) => l.net > 0).length : 0;
  const tooOld = periodByKey(prev, ctx.settings.payroll_start_day).from < ctx.since;
  return (
    <section className="card db-panel">
      <div className="between"><h2>مرتبات {periodLabel(period.key)}</h2><a className="small" href="#/hr/payroll">افتح المرتبات</a></div>
      <div className="db-pay"><div><b>{money(net)}</b><span>ج.م، الصافي المتوقع</span></div><div className="ded"><b>{money(ded)}</b><span>خصومات</span></div></div>
      <div className="stack" style={{ gap: 6 }}><div className="bar"><div style={{ width: `${Math.min(100, ((len - left) / len) * 100)}%` }} /></div>
        <div className="muted">{left > 0 ? `الشهر بيقفل ${inDays(ctx.today, period.to)}، ${dayLabel(period.to)}` : 'النهارده آخر يوم في شهر المرتب'}</div></div>
      {review > 0 && <a className="alert" href="#/hr/payroll"><span className="dot" style={{ background: RED }} /><span>{review} حاجة محتاجة حل قبل الاعتماد</span></a>}
      {last && !last.lines && !tooOld && <a className="alert" href="#/hr/payroll"><span className="dot" style={{ background: AMBER }} /><span>{periodLabel(prev)} لسه مااتعتمدش</span></a>}
      {last?.lines && last.paid < due && <a className="alert" href="#/hr/payroll"><span className="dot" style={{ background: AMBER }} /><span>{periodLabel(prev)}: اتصرف {last.paid} من {due} مرتب</span></a>}
    </section>
  );
}

export default function HrDashboard({ me, ctx, reload }) {
  const canPay = !!ctx.access.payroll;
  const [allAl, setAllAl] = useState(false);
  const period = useMemo(() => periodFor(ctx.today, ctx.settings.payroll_start_day), [ctx]);
  const view = useMemo(() => {
    const yesterday = addDays(ctx.today, -1); const active = ctx.employees.filter((e) => e.active);
    const prevP = periodByKey(shiftPeriodKey(period.key, -1), ctx.settings.payroll_start_day); const from = addDays(ctx.today, -20);
    const hist = {}; const n = daysBetween(period.from, ctx.today); const hasPrev = prevP.from >= ctx.since; const prevTo = addDays(prevP.from, n - 1);
    const tot = () => ({ ontime: 0, due: 0, late: 0, absent: 0, missing: 0 }); const month = { cur: n > 0 ? tot() : null, prev: n > 0 && hasPrev ? tot() : null }; const lateBy = [];
    const sum = (t, d) => { const b = bucket(d); if (['ontime', 'late', 'absent'].includes(b)) t.due++; if (b === 'ontime') t.ontime++; if (b === 'late') t.late += d.lateMin; if (b === 'absent') t.absent++; if (d.flags.includes('بصمة ناقصة')) t.missing++; };
    const rows = active.map((e) => {
      const p = employeePeriod(ctx, e, period); const today = p.days.find((d) => d.date === ctx.today);
      const old = hasPrev ? employeePeriod(ctx, e, prevP).days : [];
      if (month.cur) { let mins = 0; let times = 0; for (const d of p.days) if (d.date < ctx.today) { sum(month.cur, d); if (bucket(d) === 'late') { mins += d.lateMin; times++; } } if (mins) lateBy.push({ e, mins, times }); }
      if (month.prev) for (const d of old) if (d.date <= prevTo) sum(month.prev, d);
      for (const d of [...old, ...p.days]) if (d.date >= from && d.date < ctx.today) { const b = bucket(d); if (b in { ontime: 1, late: 1, leave: 1, absent: 1 }) { const h = (hist[d.date] ||= { date: d.date, ontime: 0, late: 0, leave: 0, absent: 0, n: 0 }); h[b]++; h.n++; } }
      return { e, p, today, b: bucket(today), yday: p.days.find((d) => d.date === yesterday) || old.find((d) => d.date === yesterday) };
    }).sort((a, b) => ORDER[a.b] - ORDER[b.b] || (a.today?.in ?? 0) - (b.today?.in ?? 0) || a.e.full_name.localeCompare(b.e.full_name, 'ar'));
    const c = { ontime: 0, late: 0, absent: 0, leave: 0, notYet: 0, noPunch: 0, off: 0 }; for (const r of rows) c[r.b]++;
    const days = Object.values(hist).filter((d) => d.ontime + d.late > 0).sort((a, b) => (a.date < b.date ? -1 : 1)).slice(-14);

    const alerts = []; const add = (color, t, href) => alerts.push({ c: color, t, href });
    for (const r of rows) {
      const beyond = r.p.days.filter((d) => d.penaltyDays > 0 && !d.exception);
      if (beyond.length) add(RED, `${r.e.full_name}: ${beyond.length} يوم غياب فوق المسموح الشهر ده`, `#/hr/employee/${r.e.id}`);
    }
    const warn = rows.filter((r) => r.p.days.some((d) => d.flags.some((f) => f.includes('إنذار')))).sort((a, b) => b.p.totals.late - a.p.totals.late);
    if (warn.length === 1) add(AMBER, `${warn[0].e.full_name}: اتأخر ${warn[0].p.totals.late} مرة ووصل للإنذار`, `#/hr/employee/${warn[0].e.id}`);
    else if (warn.length) add(AMBER, `${warn.length} وصلوا لإنذار التأخير: ${warn.slice(0, 4).map((r) => `${r.e.full_name} (${r.p.totals.late})`).join('، ')}${warn.length > 4 ? ` و${warn.length - 4} كمان` : ''}`, '#/hr/reports');
    const miss = rows.filter((r) => r.yday?.flags.includes('بصمة ناقصة') && !r.yday.exception);
    if (miss.length) add(BLUE, `بصمة ناقصة امبارح: ${miss.map((r) => r.e.full_name).join('، ')}`, `#/hr/attendance?d=${yesterday}`);
    for (const d of expiringDocs(ctx)) add(d.expires_on < ctx.today ? RED : AMBER, `${d.emp.full_name}: ${DOC_KINDS[d.kind]} ${d.expires_on < ctx.today ? 'خلص' : 'بيخلص'} ${dayLabel(d.expires_on, false)}`, `#/hr/employee/${d.employee_id}`);
    for (const i of endingContracts(ctx)) add(i.contract_end < ctx.today ? RED : AMBER, `عقد ${i.emp.full_name} ${i.contract_end < ctx.today ? 'خلص' : 'بيخلص'} ${dayLabel(i.contract_end, false)}`, `#/hr/employee/${i.employee_id}?t=info`);
    for (const e of probationDue(ctx)) add(AMBER, `${e.full_name}: فترة الاختبار ${e.probation_end < ctx.today ? 'خلصت' : 'بتخلص'} ${dayLabel(e.probation_end, false)}`, '#/hr/onboarding');
    for (const s of ctx.services || []) { const e = s.kind === 'resignation' && s.status === 'approved' && s.on_date < ctx.today && active.find((x) => x.id === s.employee_id); if (e) add(RED, `${e.full_name}: آخر يوم عدّى، اعمل تسوية نهاية الخدمة`, `#/hr/employee/${e.id}`); }
    const oldYear = +ctx.today.slice(0, 4) - 1;
    if (ctx.today.slice(5, 7) <= '03' && ctx.since <= `${oldYear}-01-01`) { const n = openYears(ctx, oldYear).length; if (n) add(GREEN, `${n} موظف رصيد إجازات ${oldYear} بتاعهم لسه ماتقفلش`, '#/hr/leave-year'); }
    const seen = new Set(); for (const p of ctx.punches) if (!findEmployee(ctx, p.device_sn, p.device_user_id)) seen.add(`${p.device_sn}|${p.device_user_id}`);
    if (seen.size) add(BLUE, `${seen.size} رقم بصمة مش متربط بموظف`, '#/hr/devices');
    const fresh = active.filter((e) => e.needs_review).length; if (fresh) add(BLUE, `${fresh} حساب جديد محتاج تكمّل بياناته`, '#/hr/employees');
    const inc = active.filter((e) => missingOf(ctx, e).missing.length).length; if (inc) add(BLUE, `${inc} موظف ملفهم ناقص بيانات`, '#/hr/employees?f=missing');
    const comp = (ctx.complaints || []).filter((x) => x.status === 'open').length; if (comp) add(AMBER, `${comp} شكوى أو اقتراح لسه مفتوحين`, '#/hr/complaints');
    alerts.sort((a, b) => (b.c === RED) - (a.c === RED) || (b.c === AMBER) - (a.c === AMBER));
    const teams = {}; for (const r of rows) { const t = (teams[teamName(ctx, r.e.team_id) || NO_TEAM] ||= { n: 0, here: 0, late: 0, absent: 0 }); if (['off', 'noPunch'].includes(r.b)) continue; t.n++; if (['ontime', 'late'].includes(r.b)) t.here++; if (r.b === 'late') t.late++; if (r.b === 'absent') t.absent++; }
    return { rows, c, days, alerts, month, lateBy: lateBy.sort((a, b) => b.mins - a.mins).slice(0, 5), teams: Object.entries(teams).filter(([, t]) => t.n) };
  }, [ctx, period]);

  const [cands, setCands] = useState([]);
  useEffect(() => { let live = true; supabase.from('hr_candidates').select('id,full_name,job,interview_at').eq('stage', 'interview').gte('interview_at', `${ctx.today}T00:00:00`).lte('interview_at', `${addDays(ctx.today, 14)}T23:59:59`).then(({ data }) => { if (live) setCands(data || []); }, () => {}); return () => { live = false; }; }, [ctx]);
  const leaves = ctx.requests.filter((r) => r.status === 'approved' && ['annual', 'casual', 'sick', 'unpaid', 'mission'].includes(r.type) && r.start_date > ctx.today && r.start_date <= addDays(ctx.today, 14))
    .map((r) => ({ d: r.start_date, icon: '🌴', t: `${ctx.employees.find((e) => e.id === r.employee_id)?.full_name || ''} إجازة${r.end_date > r.start_date ? ` لحد ${dayLabel(r.end_date, false)}` : ''}`, href: '#/hr/calendar' }));
  const events = [...upcoming(ctx), ...leaves, ...cands.map((c) => ({ d: c.interview_at.slice(0, 10), icon: '💼', t: `مقابلة ${c.full_name}${c.job ? ` (${c.job})` : ''} ${timeLabel(+c.interview_at.slice(11, 13) * 60 + +c.interview_at.slice(14, 16))}`, href: '#/hr/recruitment' }))].sort((a, b) => (a.d < b.d ? -1 : a.d > b.d ? 1 : 0));

  const nm = (id) => ctx.employees.find((e) => e.id === id)?.full_name || '';
  const dayOf = (a) => view.rows.find((r) => r.e.id === a.employee_id)?.p.days.find((d) => d.date === a.day);
  const todo = [
    ...(ctx.appeals || []).filter((a) => a.status === 'pending').map((a) => ({ at: a.created_at, k: a.id, who: nm(a.employee_id), what: `اعتراض على ${dayLabel(a.day)}`, why: a.reason, el: <AppealCard a={a} ctx={ctx} day={dayOf(a)} reload={reload} /> })),
    ...ctx.requests.filter((r) => r.status === 'pending').map((r) => ({ at: r.created_at, k: r.id, who: nm(r.employee_id), what: `${reqTitle(r)}، ${reqWhen(r)}`, why: r.reason, el: <RequestCard r={r} ctx={ctx} me={me} reload={reload} /> })),
    ...(ctx.services || []).filter((s) => s.status === 'pending').map((s) => ({ at: s.created_at, k: s.id, who: nm(s.employee_id), what: serviceText(s), why: s.kind === 'other' ? '' : s.details, el: <ServiceCard s={s} ctx={ctx} reload={reload} /> })),
  ].filter((t) => t.who).sort((a, b) => (a.at < b.at ? -1 : 1));
  const online = !!ctx.settings.device_last_seen && Date.now() - new Date(ctx.settings.device_last_seen) < 30 * 60000;
  const top = view.lateBy[0]?.mins || 1;
  return (
    <div className="page db">
      <div className="db-quick"><a className="btn sm" href="#/hr/employees">الموظفين</a><a className="btn sm" href="#/hr/services">سلفة أو مصروف</a><a className="btn sm" href="#/hr/announcements">إعلان جديد</a><a className="btn sm" href="#/hr/forms">اطبع خطاب</a><button className="btn sm" onClick={reload}>حدّث الأرقام</button></div>
      <DayBoard ctx={ctx} rows={view.rows} counts={view.c} teams={view.teams} online={online} punches={ctx.punches.filter((p) => p.punched_at.startsWith(ctx.today)).length} />
      <AppSetup compact />
      <div className="dash-cols">
        <div className="stack" style={{ gap: 16 }}>
          <Decisions items={todo} today={ctx.today} />
          <section className="card db-panel">
            <h2>الالتزام بالمواعيد</h2>
            <DaysChart days={view.days} />
            <div className="db-two">
              <div className="stack"><h3>الشهر ده مقابل اللي فات</h3><MonthCompare m={view.month} />{view.month.prev && <div className="muted small">نفس عدد الأيام من أول شهر المرتب.</div>}</div>
              <div className="stack"><h3>أكتر تأخير الشهر ده</h3>
                {!view.lateBy.length && <div className="muted">محدش اتأخر.</div>}
                {view.lateBy.map((x) => <a key={x.e.id} className="db-late" href={`#/hr/employee/${x.e.id}`}><span>{x.e.full_name}</span><span>{dur(x.mins)} <small>في {x.times} {x.times > 2 && x.times < 11 ? 'مرات' : 'مرة'}</small></span><i style={{ width: `${(x.mins / top) * 100}%` }} /></a>)}</div>
            </div>
          </section>
        </div>
        <div className="stack" style={{ gap: 16 }}>
          {canPay && <PayCard ctx={ctx} rows={view.rows} period={period} />}
          <section className="card db-panel">
            <div className="between"><h2>محتاج انتباهك</h2>{view.alerts.length > 0 && <span className="muted">{view.alerts.filter((a) => a.c === RED).length ? `${view.alerts.filter((a) => a.c === RED).length} عاجل` : `${view.alerts.length}`}</span>}</div>
            {!view.alerts.length && <div className="db-empty">كله تمام. العقود والملفات والبصمات الناقصة بتظهر هنا.</div>}
            <div className="db-list">{(allAl ? view.alerts : view.alerts.slice(0, 6)).map((a) => <a key={a.t} href={a.href}><i style={{ background: a.c }} /><span>{a.t}</span></a>)}</div>
            {view.alerts.length > 6 && <button className="btn sm" style={{ alignSelf: 'flex-start' }} onClick={() => setAllAl(!allAl)}>{allAl ? 'أقل' : `اعرض كلهم (${view.alerts.length})`}</button>}
          </section>
          <section className="card db-panel"><h2>جاي خلال أسبوعين</h2>
            {!events.length && <div className="db-empty">مفيش إجازات ولا مناسبات قريبة.</div>}
            <div className="db-next">{events.slice(0, 8).map((x, i) => <a key={i} href={x.href}><time dateTime={x.d}><b>{+x.d.slice(8)}</b>{dayLabel(x.d, false).split(' ')[1]}</time><span>{x.t}<small>{inDays(ctx.today, x.d)}</small></span></a>)}</div>
          </section>
        </div>
      </div>
    </div>
  );
}
