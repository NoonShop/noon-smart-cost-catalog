import React, { useEffect, useMemo, useState } from 'react';
import { supabase } from '../lib/supabase.js';
import { employeePeriod, findEmployee, teamName } from '../lib/data.js';
import { openYears } from './LeaveYear.jsx';
import { periodFor, periodByKey, shiftPeriodKey, addDays, daysBetween } from '../lib/engine.js';
import { dayLabel, timeLabel, ago, money, periodLabel } from '../lib/format.js';
import { DayStatus } from '../components/ui.jsx';
import RequestCard from '../components/Decide.jsx';
import AppSetup from '../components/AppSetup.jsx';
import { AppealCard } from '../components/DayActions.jsx';
import { ServiceCard } from '../components/ServiceBits.jsx';
import { reviewItems } from '../components/PayrollReview.jsx';
import { probationDue } from '../lib/onboarding.js';
import { endingContracts, inDays, missingOf, upcoming } from '../lib/info.js';
import { expiringDocs, DOC_KINDS } from '../components/PayExtras.jsx';

const GREEN = '#1E8E5A', AMBER = '#C98500', RED = '#B3261E', BLUE = '#4A78C2', GRAY = '#C9D0CA';
// حالة الموظف النهارده في كلمة واحدة
const bucket = (d) => {
  const s = d?.status;
  if (s === 'present' || s === 'mission') return d.lateMin && !d.flags.includes('في السماح') ? 'late' : 'ontime';
  if (s === 'absent') return 'absent';
  if (['leave', 'sick', 'unpaid'].includes(s)) return 'leave';
  return s === 'today' ? 'notYet' : s === 'no_punch' ? 'noPunch' : 'off';
};
const ORDER = { absent: 0, late: 1, notYet: 2, leave: 3, ontime: 4, off: 5, noPunch: 6 };

// آخر أيام الشغل: حضر في ميعاده / متأخر / إجازة / غايب
function DaysChart({ days }) {
  const [on, setOn] = useState(null); const max = Math.max(1, ...days.map((d) => d.n)); const cur = days.find((d) => d.date === on) || days[days.length - 1];
  const S = [['ontime', 'في ميعاده', GREEN], ['late', 'متأخر', AMBER], ['leave', 'إجازة', BLUE], ['absent', 'غايب', RED]];
  if (!days.length) return <div className="muted">لسه مفيش بصمات كفاية للرسم.</div>;
  return (
    <div className="stack">
      <div className="dash-legend">{S.map(([k, l, c]) => <span key={k}><i style={{ background: c }} />{l}: <b>{cur[k]}</b></span>)}</div>
      <div className="dash-chart" onMouseLeave={() => setOn(null)}>
        {days.map((d) => (
          <a key={d.date} href={`#/hr/attendance?d=${d.date}`} className={cur.date === d.date ? 'on' : ''} onMouseEnter={() => setOn(d.date)} onFocus={() => setOn(d.date)}
            aria-label={`${dayLabel(d.date)}: ${S.map(([k, l]) => `${l} ${d[k]}`).join('، ')}`}>
            <span className="col">{[...S].reverse().map(([k, , c]) => d[k] > 0 && <i key={k} style={{ height: `${(d[k] / max) * 100}%`, background: c }} />)}</span>
            <span className="x">{+d.date.slice(8)}</span></a>
        ))}
      </div>
      <div className="muted small">{dayLabel(cur.date)}. دوس على أي يوم تفتح حضوره.</div>
    </div>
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
    <div className="card">
      <div className="between"><h2>مرتبات {periodLabel(period.key)}</h2><a className="small" href="#/hr/payroll">افتحها</a></div>
      <div className="dash-big">{money(net)} <small>ج.م صافي متوقع</small></div>
      <div className="bar"><div style={{ width: `${Math.min(100, ((len - left) / len) * 100)}%` }} /></div>
      <div className="between small"><span className="muted">{left > 0 ? `بيقفل ${inDays(ctx.today, period.to)}` : 'بيقفل النهارده'} ({dayLabel(period.to, false)})</span><span className="red">خصومات {money(ded)}</span></div>
      {review > 0 && <a className="alert" href="#/hr/payroll"><span className="dot" style={{ background: RED }} /><span>{review} حاجة محتاجة حل قبل الاعتماد</span></a>}
      {last && !last.lines && !tooOld && <a className="alert" href="#/hr/payroll"><span className="dot" style={{ background: AMBER }} /><span>{periodLabel(prev)} لسه مااتعتمدش</span></a>}
      {last?.lines && last.paid < due && <a className="alert" href="#/hr/payroll"><span className="dot" style={{ background: AMBER }} /><span>{periodLabel(prev)}: اتصرف {last.paid} من {due} مرتب</span></a>}
    </div>
  );
}

export default function HrDashboard({ me, ctx, reload }) {
  const canPay = !!ctx.access.payroll;
  const [show, setShow] = useState(null); const [team, setTeam] = useState(''); const [all, setAll] = useState(false); const [allDo, setAllDo] = useState(false); const [allAl, setAllAl] = useState(false);
  const period = useMemo(() => periodFor(ctx.today, ctx.settings.payroll_start_day), [ctx]);
  const view = useMemo(() => {
    const yesterday = addDays(ctx.today, -1); const active = ctx.employees.filter((e) => e.active);
    const prevP = periodByKey(shiftPeriodKey(period.key, -1), ctx.settings.payroll_start_day); const from = addDays(ctx.today, -20);
    const hist = {};
    const rows = active.map((e) => {
      const p = employeePeriod(ctx, e, period); const today = p.days.find((d) => d.date === ctx.today);
      const old = period.from > from && prevP.from >= ctx.since ? employeePeriod(ctx, e, prevP).days : [];
      for (const d of [...old, ...p.days]) if (d.date >= from && d.date < ctx.today) { const b = bucket(d); if (b in { ontime: 1, late: 1, leave: 1, absent: 1 }) { const h = (hist[d.date] ||= { date: d.date, ontime: 0, late: 0, leave: 0, absent: 0, n: 0 }); h[b]++; h.n++; } }
      return { e, p, today, b: bucket(today), yday: p.days.find((d) => d.date === yesterday) || old.find((d) => d.date === yesterday) };
    }).sort((a, b) => ORDER[a.b] - ORDER[b.b] || a.e.full_name.localeCompare(b.e.full_name, 'ar'));
    const c = { ontime: 0, late: 0, absent: 0, leave: 0, notYet: 0, noPunch: 0, off: 0 }; for (const r of rows) c[r.b]++;
    const days = Object.values(hist).filter((d) => d.ontime + d.late > 0).sort((a, b) => (a.date < b.date ? -1 : 1)).slice(-14);

    const alerts = []; const add = (color, t, href) => alerts.push({ c: color, t, href });
    for (const r of rows) {
      const beyond = r.p.days.filter((d) => d.penaltyDays > 0 && !d.exception);
      if (beyond.length) add(RED, `${r.e.full_name}: ${beyond.length} يوم غياب فوق المسموح الشهر ده`, `#/hr/employee/${r.e.id}`);
      if (r.p.days.some((d) => d.flags.some((f) => f.includes('إنذار')))) add(AMBER, `${r.e.full_name}: اتأخر ${r.p.totals.late} مرة ووصل للإنذار`, `#/hr/employee/${r.e.id}`);
    }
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
    const teams = {}; for (const r of rows) { const t = (teams[teamName(ctx, r.e.team_id) || 'من غير فريق'] ||= { n: 0, here: 0, late: 0, absent: 0 }); if (['off', 'noPunch'].includes(r.b)) continue; t.n++; if (['ontime', 'late'].includes(r.b)) t.here++; if (r.b === 'late') t.late++; if (r.b === 'absent') t.absent++; }
    return { rows, c, days, alerts, total: active.length, teams: Object.entries(teams).filter(([, t]) => t.n) };
  }, [ctx, period]);

  const [cands, setCands] = useState([]);
  useEffect(() => { let live = true; supabase.from('hr_candidates').select('id,full_name,job,interview_at').eq('stage', 'interview').gte('interview_at', `${ctx.today}T00:00:00`).lte('interview_at', `${addDays(ctx.today, 14)}T23:59:59`).then(({ data }) => { if (live) setCands(data || []); }, () => {}); return () => { live = false; }; }, [ctx]);
  const leaves = ctx.requests.filter((r) => r.status === 'approved' && ['annual', 'casual', 'sick', 'unpaid', 'mission'].includes(r.type) && r.start_date > ctx.today && r.start_date <= addDays(ctx.today, 14))
    .map((r) => ({ d: r.start_date, icon: '🌴', t: `${ctx.employees.find((e) => e.id === r.employee_id)?.full_name || ''} إجازة${r.end_date > r.start_date ? ` لحد ${dayLabel(r.end_date, false)}` : ''}`, href: '#/hr/calendar' }));
  const events = [...upcoming(ctx), ...leaves, ...cands.map((c) => ({ d: c.interview_at.slice(0, 10), icon: '💼', t: `مقابلة ${c.full_name}${c.job ? ` (${c.job})` : ''} ${timeLabel(+c.interview_at.slice(11, 13) * 60 + +c.interview_at.slice(14, 16))}`, href: '#/hr/recruitment' }))].sort((a, b) => (a.d < b.d ? -1 : a.d > b.d ? 1 : 0));

  const dayOf = (a) => view.rows.find((r) => r.e.id === a.employee_id)?.p.days.find((d) => d.date === a.day);
  const todo = [
    ...(ctx.appeals || []).filter((a) => a.status === 'pending').map((a) => ({ at: a.created_at, k: a.id, el: <AppealCard a={a} ctx={ctx} day={dayOf(a)} reload={reload} /> })),
    ...ctx.requests.filter((r) => r.status === 'pending').map((r) => ({ at: r.created_at, k: r.id, el: <RequestCard r={r} ctx={ctx} me={me} reload={reload} /> })),
    ...(ctx.services || []).filter((s) => s.status === 'pending').map((s) => ({ at: s.created_at, k: s.id, el: <ServiceCard s={s} ctx={ctx} reload={reload} /> })),
  ].sort((a, b) => (a.at < b.at ? -1 : 1));
  const { c } = view; const here = c.ontime + c.late; const expected = view.total - c.off - c.noPunch;
  const TILES = [['here', 'حاضر', here, GREEN, `من ${expected}`], ['late', 'متأخر', c.late, AMBER], ['absent', 'غايب', c.absent, RED], ['notYet', 'لسه ماحضرش', c.notYet, '#5E6B65'], ['leave', 'إجازة', c.leave, BLUE], ...(c.off ? [['off', 'راحة', c.off, '#5E6B65']] : []), ...(c.noPunch ? [['noPunch', 'مش على البصمة', c.noPunch, '#5E6B65']] : [])];
  const match = (r) => (!show || (show === 'here' ? ['ontime', 'late'].includes(r.b) : r.b === show)) && (!team || (teamName(ctx, r.e.team_id) || 'من غير فريق') === team);
  const list = view.rows.filter(match); const shown = all || show || team ? list : list.slice(0, 10);
  const online = ctx.settings.device_last_seen && Date.now() - new Date(ctx.settings.device_last_seen) < 30 * 60000;
  const todayPunches = ctx.punches.filter((p) => p.punched_at.startsWith(ctx.today)).length;
  const segs = [['ontime', GREEN], ['late', AMBER], ['leave', BLUE], ['absent', RED], ['notYet', GRAY]].filter(([k]) => c[k]);
  return (
    <div className="page">
      <div className="between">
        <div className="stack" style={{ gap: 2 }}><h1>{dayLabel(ctx.today)}</h1>
          <span className="small muted"><span className="dot" style={{ background: online ? GREEN : RED, display: 'inline-block', marginInlineEnd: 6 }} />{online ? 'جهاز البصمة متوصل' : `جهاز البصمة مقطوع، آخر بصمات ${ago(ctx.settings.device_last_seen)}`} · {todayPunches} بصمة النهارده</span></div>
        <div className="dash-quick"><a className="btn sm" href="#/hr/employees">+ موظف</a><a className="btn sm" href="#/hr/services">+ سلفة أو مصروف</a><a className="btn sm" href="#/hr/announcements">إعلان</a><a className="btn sm" href="#/hr/forms">خطاب</a><button className="btn sm" onClick={reload}>تحديث</button></div>
      </div>
      <AppSetup compact />

      <div className="card dash-today">
        <div className="between"><h2>الحضور النهارده</h2>{expected > 0 ? <span className="bold" style={{ color: GREEN }}>{Math.round((here / expected) * 100)}% موجودين</span> : <span className="muted">يوم راحة</span>}</div>
        <div className="dash-strip" role="img" aria-label={TILES.map(([, l, v]) => `${l} ${v}`).join('، ')}>{segs.map(([k, col]) => <i key={k} style={{ flex: c[k], background: col }} />)}</div>
        <div className="stats dash-tiles">{TILES.map(([k, l, v, col, sub]) => (
          <button key={k} className={`stat ${show === k ? 'on' : ''}`} aria-pressed={show === k} onClick={() => setShow(show === k ? null : k)}><div className="muted">{l}</div><div className="v" style={{ color: v ? col : undefined }}>{v}{sub ? <small> {sub}</small> : null}</div></button>))}</div>
        {view.teams.length > 1 && <div className="dash-teams">{view.teams.map(([n, t]) => <button key={n} className={team === n ? 'on' : ''} aria-pressed={team === n} onClick={() => setTeam(team === n ? '' : n)}><span className="between"><b>{n}</b><span>{t.here} من {t.n}</span></span><span className="bar"><div style={{ width: `${(t.here / t.n) * 100}%` }} /></span><span className="muted small">{[t.late && `${t.late} متأخر`, t.absent && `${t.absent} غايب`].filter(Boolean).join(' · ') || 'تمام'}</span></button>)}</div>}
      </div>

      <div className="dash-cols">
        <div className="stack" style={{ gap: 16 }}>
          <div className="card">
            <div className="between"><h2>مستني قرارك</h2>{todo.length > 0 && <span className="chip c-red">{todo.length}</span>}</div>
            {!todo.length && <div className="empty">✓ مفيش حاجة مستنياك</div>}
            {(allDo ? todo : todo.slice(0, 4)).map((t) => <React.Fragment key={t.k}>{t.el}</React.Fragment>)}
            {todo.length > 4 && <button className="btn sm" onClick={() => setAllDo(!allDo)}>{allDo ? 'أقل' : `كلهم (${todo.length})`}</button>}
          </div>
          <div className="card">
            <div className="between"><h2>{show ? TILES.find((t) => t[0] === show)?.[1] : 'مين فين دلوقتي'}{team ? ` · ${team}` : ''} ({list.length})</h2>{show || team ? <button className="btn sm" onClick={() => { setShow(null); setTeam(''); }}>اعرض الكل</button> : <a href="#/hr/attendance" className="small">صفحة الحضور</a>}</div>
            <div className="scroll"><table className="t">
              <thead><tr><th scope="col">الموظف</th><th scope="col">حضور</th><th scope="col">انصراف</th><th scope="col">الحالة</th></tr></thead>
              <tbody>{shown.map((r) => <tr key={r.e.id} className="click" onClick={() => { window.location.hash = `/hr/employee/${r.e.id}`; }}><th scope="row" style={{ fontWeight: 600 }}>{r.e.full_name}</th><td>{timeLabel(r.today?.in)}</td><td>{timeLabel(r.today?.out)}</td><td>{r.today && <DayStatus d={r.today} />}</td></tr>)}</tbody>
            </table>{!list.length && <div className="empty">محدش</div>}</div>
            {shown.length < list.length && <button className="btn sm" onClick={() => setAll(true)}>كلهم ({list.length})</button>}
          </div>
        </div>
        <div className="stack" style={{ gap: 16 }}>
          <div className="card">
            <h2>محتاج انتباهك</h2>
            {!view.alerts.length && <div className="muted">✓ كله تمام</div>}
            {(allAl ? view.alerts : view.alerts.slice(0, 6)).map((a) => <a key={a.t} className="alert" href={a.href}><span className="dot" style={{ background: a.c }} /><span>{a.t}</span></a>)}
            {view.alerts.length > 6 && <button className="btn sm" onClick={() => setAllAl(!allAl)}>{allAl ? 'أقل' : `كلهم (${view.alerts.length})`}</button>}
          </div>
          {canPay && <PayCard ctx={ctx} rows={view.rows} period={period} />}
          <div className="card"><h2>الحضور آخر {view.days.length || 14} يوم شغل</h2><DaysChart days={view.days} /></div>
          <div className="card"><h2>جاي خلال أسبوعين</h2>
            {!events.length && <div className="muted">مفيش حاجة قريبة.</div>}
            {events.slice(0, 8).map((x, i) => <a key={i} className="alert" href={x.href}><span aria-hidden="true">{x.icon}</span><span>{x.t} <span className="muted small">{inDays(ctx.today, x.d)}</span></span></a>)}
          </div>
        </div>
      </div>
    </div>
  );
}
