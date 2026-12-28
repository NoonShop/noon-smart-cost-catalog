import React, { useEffect, useMemo, useState } from 'react';
import { supabase } from '../lib/supabase.js';
import { employeePeriod, findEmployee, teamName, leaveYearNow, leaveYearSpan, leaveYearMonth } from '../lib/data.js';
import { openYears } from './LeaveYear.jsx';
import { periodFor, periodByKey, shiftPeriodKey, addDays, daysBetween } from '../lib/engine.js';
import { dayLabel, timeLabel, ago, money, periodLabel } from '../lib/format.js';
import { reqTitle, reqWhen } from '../components/ui.jsx';
import RequestCard from '../components/Decide.jsx';
import AppSetup from '../components/AppSetup.jsx';
import { AppealCard } from '../components/DayActions.jsx';
import { ServiceCard, serviceText } from '../components/ServiceBits.jsx';
import { reviewItems } from '../components/PayrollReview.jsx';
import { probationDue } from '../lib/onboarding.js';
import { bucket, endingContracts, inDays, missingOf, nDays, upcoming } from '../lib/info.js';
import { expiringDocs, DOC_KINDS } from '../components/PayExtras.jsx';

const GREEN = '#0B8F8A', AMBER = '#F08A24', RED = '#C2314B', BLUE = '#1F4FD8';
const ORDER = { absent: 0, late: 1, notYet: 2, leave: 3, ontime: 4, off: 5, noPunch: 6 };

const dur = (m) => { const h = Math.floor(m / 60); const x = Math.round(m % 60); return [h && `${h} س`, (x || !h) && `${x} د`].filter(Boolean).join(' '); };
const durShort = (m) => (m >= 600 ? `${Math.round(m / 60)} س` : dur(m));
const NO_TEAM = 'من غير فريق';

const PALETTE = [BLUE, '#0A716D', '#A9550A', '#A3223A', '#5B3FA6'];
const initial = (n) => (n || '?').trim()[0];

// رسم صغير في كارت الرقم: الأقدم على اليمين
function Spark({ v }) {
  if (v.length < 3) return null;
  const lo = Math.min(...v); const span = Math.max(...v) - lo || 1;
  return <svg width="92" height="36" viewBox="0 0 92 36" aria-hidden="true"><polyline points={v.map((x, i) => `${88 - (i / (v.length - 1)) * 84},${31 - ((x - lo) / span) * 26}`).join(' ')} fill="none" stroke="currentColor" strokeWidth="2.5" strokeLinecap="round" strokeLinejoin="round" /></svg>;
}

// نسبة الحضور في الميعاد من أول الشهر لحد كل يوم: الشهر ده فوق نفس اليوم من الشهر اللي فات
function RateChart({ cur, prev, len, from }) {
  const [on, setOn] = useState(null);
  const X = (i) => 700 - (i / Math.max(1, len - 1)) * 664; const Y = (r) => 255 - r * 235;
  const line = (l) => l.map((d) => `${X(d.i)},${Y(d.rate)}`).join(' ');
  if (!cur.length && !prev.length) return <div className="db-empty">الرسم بيظهر بعد أول يوم شغل فيه بصمات.</div>;
  const main = cur.length ? cur : prev; const pick = main.find((d) => d.i === on) || main[main.length - 1]; const other = cur.length && prev.find((d) => d.i === pick.i);
  const move = (e) => { const b = e.currentTarget.getBoundingClientRect(); const x = ((e.clientX - b.left) / b.width) * 740; setOn(main.reduce((m, d) => (Math.abs(X(d.i) - x) < Math.abs(X(m.i) - x) ? d : m)).i); };
  const pct = (d) => `${Math.round(d.rate * 100)}%`;
  return (
    <div className="stack">
      <div className="db-read"><b>{pct(pick)} لحد {dayLabel(pick.date)}</b><span className="muted">{other ? `الشهر اللي فات كانت ${pct(other)}، ` : ''}واليوم نفسه {pick.ontime} من {pick.due} في ميعادهم</span></div>
      <svg className="db-rate" viewBox="0 0 740 290" role="img" aria-label={`نسبة الحضور في الميعاد: ${main.map((d) => `${dayLabel(d.date, false)} ${pct(d)}`).join('، ')}`} onPointerMove={move} onPointerDown={move} onPointerLeave={() => setOn(null)}>
        <path d="M0 20H700M0 137H700M0 255H700" stroke="#E4EAF6" />
        {main.length > 1 && <path d={`M${line(main).replace(/ /g, 'L')}L${X(main[main.length - 1].i)},255L${X(main[0].i)},255Z`} fill={cur.length ? BLUE : AMBER} fillOpacity=".1" />}
        {prev.length > 1 && <polyline points={line(prev)} fill="none" stroke={AMBER} strokeWidth="2.5" strokeLinejoin="round" />}
        {cur.length > 1 && <polyline points={line(cur)} fill="none" stroke={BLUE} strokeWidth="3" strokeLinejoin="round" />}
        <line x1={X(pick.i)} x2={X(pick.i)} y1="20" y2="255" stroke="#9AA8C7" strokeDasharray="3 4" />
        {other && <circle cx={X(other.i)} cy={Y(other.rate)} r="5" fill={AMBER} stroke="#fff" strokeWidth="2" />}
        <circle cx={X(pick.i)} cy={Y(pick.rate)} r="6" fill={cur.length ? BLUE : AMBER} stroke="#fff" strokeWidth="2" />
        <g fontSize="13" fill="#55617E"><text x="738" y="24" direction="rtl">100%</text><text x="738" y="142" direction="rtl">50%</text>{[0, 0.5, 1].map((t) => <text key={t} x={t === 1 ? 36 : 700 - t * 664} y="282" textAnchor="middle">{dayLabel(addDays(from, Math.round(t * (len - 1))), false)}</text>)}</g>
      </svg>
    </div>
  );
}

// دايرة النهارده، وتحتها أسماء الحالة اللي مختارها
function Today({ rows, counts, expected }) {
  const S = [['ontime', 'في ميعاده', BLUE], ['late', 'متأخر', AMBER], ['leave', 'إجازة', GREEN], ['absent', 'غايب', RED], ['notYet', 'لسه ماحضرش', '#B4C0DA']];
  const [pick, setPick] = useState(null); const k = pick || ['absent', 'late', 'notYet', 'ontime'].find((x) => counts[x]) || null;
  const list = rows.filter((r) => r.b === k); const here = counts.ontime + counts.late; const C = 2 * Math.PI * 70; let at = 0;
  const extra = rows.filter((r) => r.b === 'off' && r.today?.in != null); const non = rows.filter((r) => r.b === 'noPunch');
  const segs = S.filter(([x]) => counts[x]).map(([x, , c]) => { const l = (counts[x] / expected) * C; const g = { x, c, l: Math.max(1, l - (counts[x] === expected ? 0 : 3)), o: -at }; at += l; return g; });
  return (
    <section className="card db-panel db-now">
      <div className="between"><h2>النهارده</h2><a className="small" href="#/hr/attendance">صفحة الحضور</a></div>
      <div className="db-donut">
        <div className="ring"><svg viewBox="0 0 168 168" aria-hidden="true"><g fill="none" strokeWidth="22" transform="rotate(-90 84 84)"><circle cx="84" cy="84" r="70" stroke="#E9EEF9" />{segs.map((g) => <circle key={g.x} cx="84" cy="84" r="70" stroke={g.c} strokeDasharray={`${g.l} ${C}`} strokeDashoffset={g.o} />)}</g></svg>
          <div>{expected ? <><b>{here}</b><span>من {expected}</span></> : <span>يوم راحة</span>}</div></div>
        <div className="keys">{S.map(([x, l, c]) => <button key={x} data-k={x} aria-pressed={k === x && counts[x] > 0} disabled={!counts[x]} onClick={() => setPick(x)}><i style={{ background: c }} /><span>{l}</span><b>{counts[x]}</b></button>)}</div>
      </div>
      {k && <div className="db-people">{list.slice(0, 8).map((r) => <a key={r.e.id} className="db-person" href={`#/hr/employee/${r.e.id}`}><span>{r.e.full_name}</span><span className="muted">{r.today?.in != null ? timeLabel(r.today.in) : ''}{r.b === 'late' ? <b> متأخر {dur(r.today.lateMin)}</b> : null}</span></a>)}{list.length > 8 && <a className="small" href={`#/hr/attendance?s=${k}`}>و{list.length - 8} كمان</a>}</div>}
      {extra.length > 0 && <div className="muted">جم في يوم راحتهم: {extra.map((r) => r.e.full_name).join('، ')}</div>}
      {non.length > 0 && <div className="muted" data-k="noPunch">مش على البصمة: {non.length > 5 ? `${non.length} موظف` : non.map((r) => r.e.full_name).join('، ')}</div>}
    </section>
  );
}

// كل قرار سطر، وبيتفتح في مكانه
function Decisions({ items, today }) {
  const [open, setOpen] = useState(null); const [all, setAll] = useState(false);
  return (
    <section className="card db-panel" id="db-ask">
      <div className="between"><h2>طلبات مستنية ردك</h2>{items.length > 0 && <b className="db-n">{items.length}</b>}</div>
      {!items.length && <div className="db-empty">مفيش طلبات مستنية. أي طلب جديد هيظهر هنا.</div>}
      {items.length > 0 && <div className="db-dec">{(all ? items : items.slice(0, 6)).map((t) => {
        const age = daysBetween(new Date(t.at).toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' }), today);
        return <div key={t.k} className={open === t.k ? 'open' : ''}>
          <button aria-expanded={open === t.k} onClick={() => setOpen(open === t.k ? null : t.k)}><i className="av" style={{ background: PALETTE[[...t.who].reduce((x, ch) => x + ch.charCodeAt(0), 0) % PALETTE.length] }}>{initial(t.who)}</i><span className="w"><b>{t.who} <small className={`age ${age >= 2 ? 'old' : ''}`}>{age <= 0 ? 'النهارده' : age === 1 ? 'امبارح' : `من ${nDays(age)}`}</small></b><span>{t.what}</span>{t.why && <small>{t.why}</small>}</span><span className="btn sm">{open === t.k ? 'اقفل' : 'راجع'}</span></button>
          {open === t.k && <div className="body">{t.el}</div>}
        </div>; })}</div>}
      {items.length > 6 && <button className="btn sm" style={{ alignSelf: 'flex-start' }} onClick={() => setAll(!all)}>{all ? 'أقل' : `اعرض كلهم (${items.length})`}</button>}
    </section>
  );
}

function Upcoming({ events, today }) {
  return (
    <section className="card db-panel"><h2>جاي خلال أسبوعين</h2>
      {!events.length && <div className="db-empty">مفيش إجازات ولا مناسبات قريبة.</div>}
      <div className="db-next">{events.slice(0, 6).map((x, i) => <a key={i} href={x.href}><time dateTime={x.d}><b>{+x.d.slice(8)}</b>{dayLabel(x.d, false).split(' ')[1]}</time><span>{x.t}<small>{inDays(today, x.d)}</small></span></a>)}</div>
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
  const net = pay.reduce((s, r) => s + r.p.money.net, 0); const byTeam = Object.entries(pay.reduce((o, r) => { const t = teamName(ctx, r.e.team_id) || NO_TEAM; o[t] = (o[t] || 0) + r.p.money.net; return o; }, {})).filter(([, v]) => v > 0).sort((a, b) => b[1] - a[1]);
  const review = useMemo(() => reviewItems(ctx, pay, period).filter((i) => i.level === 'bad').reduce((s, i) => s + i.list.length, 0), [ctx, pay, period]);
  const left = daysBetween(ctx.today, period.to);
  const due = last?.lines ? last.lines.filter((l) => l.net > 0).length : 0;
  const tooOld = periodByKey(prev, ctx.settings.payroll_start_day).from < ctx.since;
  return (
    <section className="card db-panel">
      <div className="between"><h2>مرتبات {periodLabel(period.key)}</h2><a className="small" href="#/hr/payroll">افتح المرتبات</a></div>
      <div className="db-sum">{money(net)} <small>ج.م صافي متوقع</small></div>
      {byTeam.length > 1 && byTeam.slice(0, 6).map(([t, v]) => <div key={t} className="db-team"><div className="between"><span>{t}</span><b>{money(v)}</b></div><div className="bar"><div style={{ width: `${(v / (byTeam[0][1] || 1)) * 100}%` }} /></div></div>)}
      <div className="muted">{left > 0 ? `الشهر بيقفل ${inDays(ctx.today, period.to)}، ${dayLabel(period.to)}` : 'النهارده آخر يوم في شهر المرتب'}</div>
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
    const prevP = periodByKey(shiftPeriodKey(period.key, -1), ctx.settings.payroll_start_day); 
    const hist = {}; const hasPrev = prevP.from >= ctx.since; const lateBy = [];
    const rows = active.map((e) => {
      const p = employeePeriod(ctx, e, period); const today = p.days.find((d) => d.date === ctx.today);
      const old = hasPrev ? employeePeriod(ctx, e, prevP).days : [];
      let mins = 0; let times = 0; for (const d of p.days) if (bucket(d) === 'late') { mins += d.lateMin; times++; } if (mins) lateBy.push({ e, mins, times });
      for (const d of [...old, ...p.days]) if (d.date < ctx.today) { const b = bucket(d); if (['ontime', 'late', 'absent'].includes(b)) { const h = (hist[d.date] ||= { date: d.date, ontime: 0, late: 0, absent: 0, due: 0 }); h[b]++; h.due++; } }
      return { e, p, today, b: bucket(today), yday: p.days.find((d) => d.date === yesterday) || old.find((d) => d.date === yesterday) };
    }).sort((a, b) => ORDER[a.b] - ORDER[b.b] || (a.today?.in ?? 0) - (b.today?.in ?? 0) || a.e.full_name.localeCompare(b.e.full_name, 'ar'));
    const c = { ontime: 0, late: 0, absent: 0, leave: 0, notYet: 0, noPunch: 0, off: 0 }; for (const r of rows) c[r.b]++;
const days = Object.values(hist).filter((d) => d.ontime + d.late > 0).sort((a, b) => (a.date < b.date ? -1 : 1));
    const run = (l, start) => { let ok = 0; let due = 0; return l.map((d) => { ok += d.ontime; due += d.due; return { ...d, i: daysBetween(start, d.date), rate: ok / due }; }); };
    const cur = run(days.filter((d) => d.date >= period.from), period.from); const prev = run(days.filter((d) => d.date < period.from), prevP.from);

    const over = []; const alerts = []; const add = (color, t, href) => alerts.push({ c: color, t, href });
    for (const r of rows) {
      const beyond = r.p.days.filter((d) => d.penaltyDays > 0 && !d.exception);
      if (beyond.length) over.push({ r, n: beyond.length });
    }
    if (over.length > 2) add(RED, `${over.length} غابوا فوق المسموح الشهر ده: ${over.slice(0, 4).map((x) => `${x.r.e.full_name} (${x.n})`).join('، ')}${over.length > 4 ? ` و${over.length - 4} كمان` : ''}`, '#/hr/reports');
    else for (const x of over) add(RED, `${x.r.e.full_name}: ${x.n} يوم غياب فوق المسموح الشهر ده`, `#/hr/employee/${x.r.e.id}`);
    const warn = rows.filter((r) => r.p.days.some((d) => d.flags.some((f) => f.includes('إنذار')))).sort((a, b) => b.p.totals.late - a.p.totals.late);
    if (warn.length === 1) add(AMBER, `${warn[0].e.full_name}: اتأخر ${warn[0].p.totals.late} مرة ووصل للإنذار`, `#/hr/employee/${warn[0].e.id}`);
    else if (warn.length) add(AMBER, `${warn.length} وصلوا لإنذار التأخير: ${warn.slice(0, 4).map((r) => `${r.e.full_name} (${r.p.totals.late})`).join('، ')}${warn.length > 4 ? ` و${warn.length - 4} كمان` : ''}`, '#/hr/reports');
    const miss = rows.filter((r) => r.yday?.flags.includes('بصمة ناقصة') && !r.yday.exception);
    if (miss.length) add(BLUE, `بصمة ناقصة امبارح: ${miss.map((r) => r.e.full_name).join('، ')}`, `#/hr/attendance?d=${yesterday}`);
    for (const d of expiringDocs(ctx)) add(d.expires_on < ctx.today ? RED : AMBER, `${d.emp.full_name}: ${DOC_KINDS[d.kind]} ${d.expires_on < ctx.today ? 'خلص' : 'بيخلص'} ${dayLabel(d.expires_on, false)}`, `#/hr/employee/${d.employee_id}`);
    for (const i of endingContracts(ctx)) add(i.contract_end < ctx.today ? RED : AMBER, `عقد ${i.emp.full_name} ${i.contract_end < ctx.today ? 'خلص' : 'بيخلص'} ${dayLabel(i.contract_end, false)}`, `#/hr/employee/${i.employee_id}?t=info`);
    for (const e of probationDue(ctx)) add(AMBER, `${e.full_name}: فترة الاختبار ${e.probation_end < ctx.today ? 'خلصت' : 'بتخلص'} ${dayLabel(e.probation_end, false)}`, '#/hr/onboarding');
    for (const s of ctx.services || []) { const e = s.kind === 'resignation' && s.status === 'approved' && s.on_date < ctx.today && active.find((x) => x.id === s.employee_id); if (e) add(RED, `${e.full_name}: آخر يوم عدّى، اعمل تسوية نهاية الخدمة`, `#/hr/employee/${e.id}`); }
    const oldYear = leaveYearNow(ctx) - 1;
    if (leaveYearMonth(ctx) <= '03' && ctx.since <= leaveYearSpan(ctx, oldYear).from) { const n = openYears(ctx, oldYear).length; if (n) add(GREEN, `${n} موظف رصيد إجازات ${oldYear} بتاعهم لسه ماتقفلش`, '#/hr/leave-year'); }
    const seen = new Set(); for (const p of ctx.punches) if (!findEmployee(ctx, p.device_sn, p.device_user_id)) seen.add(`${p.device_sn}|${p.device_user_id}`);
    if (seen.size) add(BLUE, `${seen.size} رقم بصمة مش متربط بموظف`, '#/hr/devices');
    const fresh = active.filter((e) => e.needs_review).length; if (fresh) add(BLUE, `${fresh} حساب جديد محتاج تكمّل بياناته`, '#/hr/employees');
    const inc = active.filter((e) => missingOf(ctx, e).missing.length).length; if (inc) add(BLUE, `${inc} موظف ملفهم ناقص بيانات`, '#/hr/employees?f=missing');
    const comp = (ctx.complaints || []).filter((x) => x.status === 'open').length; if (comp) add(AMBER, `${comp} شكوى أو اقتراح لسه مفتوحين`, '#/hr/complaints');
    alerts.sort((a, b) => (b.c === RED) - (a.c === RED) || (b.c === AMBER) - (a.c === AMBER));
    return { rows, c, days, cur, prev, alerts, lateBy: lateBy.sort((a, b) => b.mins - a.mins).slice(0, 5), };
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
  const { c, days } = view; const here = c.ontime + c.late; const expected = here + c.absent + c.leave + c.notYet; const last = days[days.length - 1]; const tail = days.slice(-12);
  const top = view.lateBy[0]?.mins || 1; const oldest = todo.length ? daysBetween(new Date(todo[0].at).toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' }), ctx.today) : 0;
  const ded = view.rows.map((r) => r.p.money.absence + r.p.money.late + r.p.money.penalties); const abs = view.rows.reduce((s, r) => s + r.p.totals.absent, 0);
  const cmp = last && expected ? (c.late === last.late ? 'زي آخر يوم شغل' : `${c.late < last.late ? 'أقل' : 'أكتر'} من آخر يوم شغل بـ ${Math.abs(c.late - last.late)}`) : 'النهارده راحة';
  const KPI = [
    ['here', 'موجودين دلوقتي', here, expected ? `من ${expected} موظف` : 'النهارده راحة', '#/hr/attendance?s=here', tail.map((d) => d.ontime + d.late)],
    ['late', 'متأخرين النهارده', c.late, cmp, '#/hr/attendance?s=late', tail.map((d) => d.late)],
    ['ask', 'طلبات مستنية', todo.length, !todo.length ? 'مفيش حاجة مستنياك' : oldest > 0 ? `أقدمها من ${oldest === 1 ? 'امبارح' : nDays(oldest)}` : 'كلها النهارده', null, []],
    canPay ? ['ded', 'خصومات الشهر', money(ded.reduce((a, b) => a + b, 0)), `ج.م على ${ded.filter((x) => x > 0).length} موظف`, '#/hr/payroll?f=ded', []] : ['ded', 'أيام غياب الشهر', abs, `على ${view.rows.filter((r) => r.p.totals.absent).length} موظف`, '#/hr/reports', tail.map((d) => d.absent)],
  ];
  return (
    <div className="page db">
      <div className="between">
        <div><h1>أهلاً يا {(me.full_name || '').split(' ')[0]}</h1><div className="db-sub">{dayLabel(ctx.today)}، {online ? 'جهاز البصمة متوصل' : <span className="red">جهاز البصمة مقطوع، آخر بصمات {ago(ctx.settings.device_last_seen)}</span>}. الأرقام اتحدثت {new Date(ctx.loadedAt).toLocaleTimeString('ar-EG-u-nu-latn', { timeZone: 'Africa/Cairo', hour: 'numeric', minute: '2-digit' })}</div></div>
        <div className="db-quick"><a className="btn primary" href="#/hr/employees">الموظفين</a><a className="btn" href="#/hr/announcements">إعلان للفريق</a><a className="btn" href="#/hr/services">سلفة أو مصروف</a><button className="btn" onClick={reload}>حدّث الأرقام</button></div>
      </div>
      <AppSetup compact />
      <div className="db-kpis">{KPI.map(([k, l, v, n, h, sp]) => { const inside = <><span>{l}</span><span className="row2"><b>{v}</b><Spark v={sp} /></span><span className="n">{n}</span></>; return h ? <a key={k} data-k={k} className={k} href={h}>{inside}</a> : <button key={k} data-k={k} className={k} onClick={() => document.getElementById('db-ask')?.scrollIntoView({ behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth', block: 'start' })}>{inside}</button>; })}</div>
      <div className="db-main">
        <section className="card db-panel">
          <div className="between"><h2>نسبة الحضور في الميعاد</h2>{view.prev.length > 0 && <div className="dash-legend">{view.cur.length > 0 && <span><i style={{ background: BLUE }} />الشهر ده</span>}<span><i style={{ background: AMBER }} />اللي فات</span></div>}</div>
          <RateChart cur={view.cur} prev={view.prev} len={daysBetween(period.from, period.to) + 1} from={period.from} />
        </section>
        <Today rows={view.rows} counts={c} expected={expected} />
        <Decisions items={todo} today={ctx.today} />
        {canPay ? <PayCard ctx={ctx} rows={view.rows} period={period} /> : <Upcoming events={events} today={ctx.today} />}
      </div>
      <div className="db-three">
        <section className="card db-panel">
          <h2>محتاج انتباهك</h2>
          {!view.alerts.length && <div className="db-empty">كله تمام. العقود والملفات والبصمات الناقصة بتظهر هنا.</div>}
          <div className="db-list">{(allAl ? view.alerts : view.alerts.slice(0, 6)).map((a) => <a key={a.t} href={a.href}><span className="dot" style={{ background: a.c }} /><span>{a.t}</span></a>)}</div>
          {view.alerts.length > 6 && <button className="btn sm" style={{ alignSelf: 'flex-start' }} onClick={() => setAllAl(!allAl)}>{allAl ? 'أقل' : `اعرض كلهم (${view.alerts.length})`}</button>}
        </section>
        {canPay && <Upcoming events={events} today={ctx.today} />}
        <section className="card db-panel"><h2>أكتر تأخير الشهر ده</h2>
          {!view.lateBy.length && <div className="db-empty">محدش اتأخر.</div>}
          {view.lateBy.map((x) => <a key={x.e.id} className="db-late" href={`#/hr/employee/${x.e.id}`}><span>{x.e.full_name}</span><span>{dur(x.mins)} <small>في {x.times} {x.times > 2 && x.times < 11 ? 'مرات' : 'مرة'}</small></span><i style={{ width: `${(x.mins / top) * 100}%` }} /></a>)}
        </section>
      </div>
    </div>
  );
}
