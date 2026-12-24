// «متابعة الأجهزة» — the «رقيب» dashboard (database 0075 / 0076, Edge Function monitor-shot).
// Who sees what is decided by the database; the tabs here only hide what would be refused anyway.
import { Fragment, lazy, Suspense, useEffect, useMemo, useState } from 'react'
import { monitor } from '@api'
import { useLoad, Loading, ErrorBox, Empty, Notice, Stat, go, can } from '../ui.jsx'
import {
  cairoToday, addDays, weekStart, dayLabel, dayShortLabel, clock, dur, pct, since, STATE, StateBadge, eventLabel, eventTone, ShotGrid,
} from './monitor/shared.jsx'
import { ExportButtons, useExport } from './toolkit.jsx'
import { n as xn, t as xt } from '../lib/exporter.js'
import './Monitor.css'
import { dateTime } from '../lib/format.js'
import { useKept } from '../lib/kept.js'

const Admin = lazy(() => import('./monitor/MonitorAdmin.jsx'))
const Alerts = lazy(() => import('./monitor/MonitorAlerts.jsx'))
const Reports = lazy(() => import('./monitor/MonitorReports.jsx'))
const AlertCard = lazy(() => import('./monitor/MonitorAlerts.jsx').then((m) => ({ default: m.AlertCard })))

const TABS = [
  ['live', 'الآن', 'view'],
  ['alerts', 'التنبيهات', 'alerts'],
  ['shots', 'لقطات الشاشة', 'shots'],
  ['attendance', 'الحضور', 'view'],
  ['apps', 'البرامج والمواقع', 'view'],
  ['reports', 'التقارير', 'view'],
  ['devices', 'الأجهزة', 'view'],
  ['people', 'الموظفين والأقسام', 'manage'],
  ['policies', 'الإعدادات', 'manage'],
  ['releases', 'التحديثات', 'manage'],
  ['audit', 'سجل التدقيق', 'manage'],
]

export function monitorAccess(profile) {
  const manage = can(profile, 'monitor_manage')
  return {
    view: manage || can(profile, 'monitor_view_all') || can(profile, 'monitor_view_group'),
    shots: can(profile, 'monitor_screenshots'),
    alerts: can(profile, 'monitor_alerts'),
    manage,
  }
}

/** param: "live" | "day/<employee id>" | "shots" | … ; query: "d=YYYY-MM-DD" */
export default function Monitor({ param, query, profile }) {
  const access = monitorAccess(profile)
  const [tab, id] = (param || '').split('/')
  const q = new URLSearchParams(query)
  const tabs = TABS.filter(([, , need]) => access[need])
  if (!access.view) {
    return <><header className="page-head"><h1>متابعة الأجهزة</h1></header><Empty>الصفحة دي محتاجة صلاحية متابعة من المدير.</Empty></>
  }
  const active = tab === 'day' ? 'day' : tabs.some(([k]) => k === tab) ? tab : 'live'
  return (
    <>
      <header className="page-head">
        <h1>متابعة الأجهزة</h1>
        <span className="muted">وقت الشغل الحقيقي من أجهزة الموظفين — اليوم بتوقيت القاهرة</span>
      </header>
      <div className="chips page-tabs" role="tablist">
        {tabs.map(([k, label]) => (
          <button key={k} role="tab" aria-selected={active === k} className={active === k ? 'chip active' : 'chip'} onClick={() => go(`monitor/${k}`)}>{label}</button>
        ))}
      </div>
      {active === 'live' && <Live access={access} />}
      {active === 'alerts' && <Suspense fallback={<Loading />}><Alerts access={access} sub={id} /></Suspense>}
      {active === 'day' && <Day key={`${id}-${q.get('d')}`} employeeId={Number(id)} day={q.get('d') || cairoToday()} access={access} />}
      {active === 'shots' && <Shots employeeId={q.get('e') ? Number(q.get('e')) : null} day={q.get('d') || cairoToday()} />}
      {active === 'attendance' && <Attendance from={q.get('from')} to={q.get('to')} />}
      {active === 'apps' && <Apps from={q.get('from')} to={q.get('to')} employeeId={q.get('e') ? Number(q.get('e')) : null} access={access} />}
      {active === 'reports' && <Suspense fallback={<Loading />}><Reports key={id || 'team'} employeeId={id ? Number(id) : null} query={query} /></Suspense>}
      {['devices', 'people', 'policies', 'releases', 'audit'].includes(active) && (
        <Suspense fallback={<Loading />}><Admin tab={active} id={id} access={access} /></Suspense>
      )}
    </>
  )
}

// ================================================================ الآن
const groupRows = (rows) => {
  const m = new Map()
  for (const x of rows) m.set(x.group || '', [...(m.get(x.group || '') || []), x])
  return [...m.entries()].sort((a, b) => (!a[0]) - (!b[0]) || a[0].localeCompare(b[0], 'ar'))
}

function Live({ access }) {
  const [tick, setTick] = useState(0)
  const { data, error, loading, reload } = useLoad(() => monitor.live(), [tick])
  const alerts = useLoad(() => (access.alerts ? monitor.alerts('open') : Promise.resolve([])), [tick])
  // what counts as work (0101): the current window's kind, and today's productive share (every ~2 minutes)
  const cats = useLoad(() => monitor.appCategories(), [])
  const prod = useLoad(() => monitor.productivity(cairoToday(), cairoToday()), [Math.floor(tick / 4)])
  const kindOf = useMemo(() => kindClassifier(cats.data), [cats.data])
  // HR's leaves and holidays today (0114), every ~10 minutes
  const offToday = useLoad(() => monitor.daysOff(cairoToday(), cairoToday()), [Math.floor(tick / 20)])
  const leaveBy = useMemo(() => Object.fromEntries((offToday.data?.leaves || []).filter((l) => l.status === 'approved').map((l) => [l.employee_id, l])), [offToday.data])
  const holidayToday = (offToday.data?.holidays || []).find((h) => h.day === cairoToday())
  const prodBy = useMemo(() => Object.fromEntries((prod.data || []).map((r) => [r.employee_id, r.pct])), [prod.data])
  const openBy = useMemo(() => {
    const m = {}
    for (const a of alerts.data || []) if (a.employee_id) m[a.employee_id] = [...(m[a.employee_id] || []), a]
    return m
  }, [alerts.data])
  useEffect(() => {
    const t = setInterval(() => { if (!document.hidden) setTick((x) => x + 1) }, 30000)
    return () => clearInterval(t)
  }, [])
  const [f, setF] = useState('all')
  const [byGroup, setByGroup] = useState(() => localStorage.getItem('mon.liveGroups') === '1')
  if (error) return <ErrorBox error={error} onRetry={reload} />
  if (!data) return <Loading />
  const onLeave = (x) => !!leaveBy[x.id] && !x.online
  const n = (s) => data.filter((x) => x.state === s && !onLeave(x)).length
  const nLeave = data.filter(onLeave).length
  const online = data.filter((x) => x.online).length
  const kindNow = (x) => (x.state === 'active' && x.app && !x.on_break ? kindOf(x.app, x.title) : null)
  const unproductive = data.filter((x) => kindNow(x) === 'unproductive').length
  const rows = data.filter((x) => f === 'all' || (f === 'leave' ? onLeave(x) : (x.state === f && !onLeave(x)) || (f === 'online' && x.online) || (f === 'unproductive' && kindNow(x) === 'unproductive')))
  const card = (x) => (
            <button key={x.id} type="button" className={`mon-card mon-card-${onLeave(x) ? 'leave' : x.state}`} onClick={() => go(`monitor/day/${x.id}`)}>
              <span className="mon-card-head">
                <b>{x.name}</b>
                {onLeave(x) ? <span className="badge badge-muted">في إجازة</span> : <StateBadge state={x.state} />}
              </span>
              <span className="muted small">{x.group || 'من غير قسم'}{x.device ? ` · ${x.device}` : ''}</span>
              <span className="mon-card-app" title={x.title || ''}>
                {onLeave(x) ? <span className="mon-card-break-note">{leaveBy[x.id].label}{leaveBy[x.id].to > cairoToday() ? ` لحد ${shortDate(leaveBy[x.id].to)}` : ' النهارده'}</span>
                  : x.on_break ? <span className="mon-card-break-note">{x.on_break.label} من {clock(x.on_break.since)} ({dur(Math.round((Date.now() - new Date(x.on_break.since)) / 60000))})</span>
                  : x.app ? <>{kindNow(x) && kindNow(x) !== 'neutral' && <span className={`mon-kind-tag k-${kindNow(x)}`}>{kindNow(x) === 'productive' ? 'منتج' : 'غير منتج'}</span>}<b>{x.app}</b> {x.title ? `— ${x.title}` : ''}</> : <span className="muted">{x.state === 'offline' ? `آخر اتصال ${since(x.last_seen)}` : '—'}</span>}
              </span>
              <span className="mon-card-foot">
                <span>النهارده <b>{dur(x.today?.work)}</b></span>
                <span>النشاط <b>{pct(x.today?.activity)}</b></span>
                {prodBy[x.id] != null && <span title="من وقت الشغل النهارده، على برامج ومواقع منتجة">منتج <b>{pct(prodBy[x.id])}</b></span>}
                <span>من <b>{clock(x.today?.first)}</b></span>
                {x.today?.suspicious > 0 && <span className="badge badge-bad">مشبوه {dur(x.today.suspicious)}</span>}
                {openBy[x.id] && <span className="badge badge-bad" title={openBy[x.id].map((a) => a.label).join('\n')}>⚠ {openBy[x.id].length} تنبيه</span>}
              </span>
            </button>
)
  return (
    <>
      <div className="stats">
        <Stat label="متصلين دلوقتي" value={`${online} / ${data.length}`} onClick={() => setF('online')} />
        <Stat label="شغّالين" value={n('active')} tone="ok" onClick={() => setF('active')} />
        <Stat label="خاملين" value={n('idle')} tone="warn" onClick={() => setF('idle')} />
        {unproductive > 0 && <Stat label="على حاجة غير منتجة" value={unproductive} tone="warn" onClick={() => setF('unproductive')} />}
        {n('break') > 0 && <Stat label="في استراحة" value={n('break')} onClick={() => setF('break')} />}
        <Stat label="حركة مشبوهة" value={n('suspicious')} tone={n('suspicious') ? 'bad' : undefined} onClick={() => setF('suspicious')} />
        <Stat label="مش متصلين" value={n('offline') + n('no_device')} onClick={() => setF('offline')} />
        {nLeave > 0 && <Stat label="في إجازة" value={nLeave} onClick={() => setF('leave')} />}
      </div>
      {holidayToday && <Notice>النهارده إجازة رسمية: <b>{holidayToday.name}</b> (من «شؤون الموظفين») — مفيش غياب ولا تأخير بيتحسب.</Notice>}
      <div className="toolbar mon-live-bar">
        {f !== 'all' && <button className="btn btn-sm" onClick={() => setF('all')}>عرض الكل ✕</button>}
        <span className="muted small">{loading ? 'بيتحدث…' : 'بيتحدث تلقائيًا كل 30 ثانية'}</span>
        <button className={byGroup ? 'chip active' : 'chip'} aria-pressed={byGroup}
          onClick={() => { localStorage.setItem('mon.liveGroups', byGroup ? '0' : '1'); setByGroup(!byGroup) }}>حسب القسم</button>
      </div>
      {!rows.length ? <Empty>{data.length ? 'مفيش حد في الفلتر ده.' : 'لسه مفيش موظفين — ضيفهم من «الموظفين والأقسام» وبعدين سطّب البرنامج على أجهزتهم.'}</Empty> : (
        <div className="mon-live">
          {(byGroup ? groupRows(rows) : [[null, rows]]).map(([g, rs]) => (
            <Fragment key={g ?? 'all'}>
              {byGroup && <h3 className="mon-live-group">{g || 'من غير قسم'} <span className="muted small">{rs.filter((x) => x.online).length} متصل من {rs.length}</span></h3>}
              {rs.map((x) => card(x))}
            </Fragment>          ))}
        </div>
      )}
    </>
  )
}

/** what the manager wrote about this day (0116) */
function DayNotes({ employeeId, day }) {
  const { data, error, reload } = useLoad(() => monitor.dayNotes(employeeId, day, day), [employeeId, day])
  const [body, setBody] = useState('')
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState(null)
  async function run(fn) {
    setBusy(true); setErr(null)
    try { await fn(); reload() } catch (e) { setErr(e) } finally { setBusy(false) }
  }
  return (
    <div className="card mon-notes">
      <h2>ملاحظات على اليوم</h2>
      {error ? <ErrorBox error={error} /> : (data || []).map((n) => (
        <div key={n.id} className="mon-note">
          <div>{n.body}</div>
          <div className="muted small">{n.by || '—'} · {dateTime(n.at)}
            {n.can_delete && <button className="btn btn-link btn-sm" disabled={busy} onClick={() => run(() => monitor.deleteDayNote(n.id))}>امسح</button>}
          </div>
        </div>
      ))}
      <form className="row-gap mon-note-form" onSubmit={(e) => { e.preventDefault(); if (body.trim()) run(async () => { await monitor.addDayNote(employeeId, day, body.trim()); setBody('') }) }}>
        <input className="input" value={body} onChange={(e) => setBody(e.target.value)} maxLength={1000} placeholder="اكتب اللي حصل في اليوم ده (مثلاً: اتكلمت معاه عن التأخير)" aria-label="ملاحظة جديدة" />
        <button className="btn btn-sm btn-primary" disabled={busy || !body.trim()}>ضيف</button>
      </form>
      {err && <ErrorBox error={err} />}
    </div>
  )
}

// ================================================================ يوم موظف
function Day({ employeeId, day, access }) {
  const { data, error, reload } = useLoad(() => monitor.day(employeeId, day), [employeeId, day])
  const alerts = useLoad(() => (access.alerts ? monitor.alerts('all', employeeId, day, day) : Promise.resolve([])), [employeeId, day])
  const kinds = useLoad(() => monitor.apps(day, day, employeeId), [employeeId, day])
  const cats = useLoad(() => monitor.appCategories(), [])
  const ot = useLoad(() => monitor.overtime(day, day), [day])
  const otDay = (ot.data || []).find((o) => o.employee_id === employeeId)
  const [byKind, setByKind] = useState(() => localStorage.getItem('mon.tlKind') === '1')
  const kindOf = useMemo(() => (byKind && cats.data ? kindClassifier(cats.data) : null), [byKind, cats.data])
  const toggleKind = () => { localStorage.setItem('mon.tlKind', byKind ? '0' : '1'); setByKind(!byKind) }
  const today = cairoToday()
  const emps = useLoad(() => monitor.employees(), [])
  const nav = (d, e = employeeId) => go(`monitor/day/${e}?d=${d}`)
  if (error) return <ErrorBox error={error} onRetry={reload} />
  if (!data) return <Loading />
  const s = data.summary || {}
  const kTotal = (kinds.data || []).reduce((a, r) => a + r.minutes, 0)
  const prod = kTotal ? Math.round((100 * kinds.data.reduce((a, r) => a + r.productive, 0)) / kTotal) : null
  return (
    <>
      <div className="mon-day-head">
        <div>
          <h2 className="mon-day-name">{data.employee?.name}</h2>
          <span className="muted">{data.employee?.group || 'من غير قسم'}{data.employee?.code ? ` · ${data.employee.code}` : ''}</span>
        </div>
        <div className="row-gap">
          <select className="input" value={employeeId} onChange={(e) => nav(day, e.target.value)} aria-label="موظف تاني">
            {(emps.data || []).filter((e) => e.active || e.id === employeeId).map((e) => <option key={e.id} value={e.id}>{e.full_name}</option>)}
          </select>
          <button className="btn btn-sm btn-ghost" onClick={() => go(`monitor/reports/${employeeId}?from=${day.slice(0, 8)}01&to=${day}`)}>تقرير الشهر</button>
          <button className="btn btn-sm" onClick={() => nav(addDays(day, -1))}>→ اليوم السابق</button>
          <input type="date" className="input" value={day} max={today} onChange={(e) => e.target.value && nav(e.target.value)} aria-label="اليوم" />
          <button className="btn btn-sm" disabled={day >= today} onClick={() => nav(addDays(day, 1))}>اليوم التالي ←</button>
        </div>
      </div>
      <p className="muted small">
        {dayLabel(day)} · المواعيد {data.shift?.start}–{data.shift?.end}{data.shift?.hr ? ' (من شؤون الموظفين)' : ''}{data.shift?.work_day ? '' : ` · ${data.shift?.off || 'يوم إجازة'}`}
        {data.shift?.punch && <> · البصمة <span dir="ltr">{data.shift.punch.in}{data.shift.punch.out ? ` – ${data.shift.punch.out}` : ''}</span></>}
      </p>
      {alerts.data?.length > 0 && (
        <Suspense fallback={null}>
          <div className="mon-alerts mon-day-alerts">{alerts.data.map((a) => <AlertCard key={a.id} a={a} compact onChanged={alerts.reload} />)}</div>
        </Suspense>
      )}
      <div className="stats">
        <Stat label="وقت الشغل" value={dur(s.work)} tone="ok" />
        <Stat label="نسبة النشاط" value={pct(s.activity)} />
        {prod !== null && <Stat label="وقت منتج" value={pct(prod)} tone="ok" />}
        <Stat label="أول / آخر نشاط" value={<span dir="ltr">{clock(s.first)} – {clock(s.last)}</span>} />
        <Stat label="خامل" value={dur(s.idle)} tone={s.idle ? 'warn' : undefined} />
        <Stat label="حركة مشبوهة" value={dur(s.suspicious)} tone={s.suspicious ? 'bad' : undefined} />
        <Stat label="مقفول" value={dur(s.locked)} />
        {(s.break > 0 || data.periods?.length > 0) && <Stat label="استراحة" value={dur(s.break)} />}
        {s.away > 0 && <Stat label="شغل بعيد عن الجهاز" value={dur(s.away)} />}
        {otDay && <Stat label={otDay.off_day ? 'شغل في يوم إجازة' : `إضافي (قبل ${dur(otDay.before)} · بعد ${dur(otDay.after)})`} value={dur(otDay.before + otDay.after + otDay.off_day)} />}
      </div>
      <div className="card">
        <div className="mon-card-head">
          <h2>اليوم دقيقة بدقيقة</h2>
          <button className={byKind ? 'chip active' : 'chip'} aria-pressed={byKind} onClick={toggleKind}>لوّن حسب التصنيف</button>
        </div>
        <Timeline minutes={data.minutes} shift={data.shift} kindOf={kindOf} />
      </div>
      {data.periods?.length > 0 && <Periods rows={data.periods} onChanged={reload} />}
      <DayNotes employeeId={employeeId} day={day || data.day} />
      <div className="grid-2">
        <div className="card">
          <h2>أكتر البرامج (وقت شغل)</h2>
          <AppBars rows={kinds.data?.length ? kinds.data.slice(0, 15) : data.apps} />
        </div>
        <div className="card">
          <h2>أحداث الجهاز</h2>
          {!data.events.length ? <Empty>مفيش أحداث في اليوم ده.</Empty> : (
            <ul className="mon-events">
              {data.events.map((e, i) => (
                <li key={i}><span className="mono">{clock(e.at)}</span><span className={`badge badge-${eventTone(e.kind)}`}>{eventLabel(e.kind)}</span></li>
              ))}
            </ul>
          )}
        </div>
      </div>
      {access.shots && (
        <div className="card">
          <h2>لقطات الشاشة ({data.screenshots?.length || 0})</h2>
          {data.screenshots?.length ? <ShotGrid shots={data.screenshots.map((x) => ({ ...x, employee: data.employee?.name }))} /> : <Empty>مفيش لقطات في اليوم ده.</Empty>}
        </div>
      )}
    </>
  )
}

/** breaks (the tray button) and answers to «كنت فين؟»; whoever follows the employee can refuse one */
function Periods({ rows, onChanged }) {
  const [busy, setBusy] = useState(null)
  const [err, setErr] = useState(null)
  const review = async (p, rejected) => {
    setBusy(p.id); setErr(null)
    try { await monitor.reviewPeriod(p.id, rejected); onChanged() } catch (e) { setErr(e) } finally { setBusy(null) }
  }
  return (
    <div className="card">
      <h2>الاستراحات و«كنت فين؟»</h2>
      <p className="muted small">
        الاستراحة بيبدأها الموظف من أيقونة البرنامج. «كنت فين؟» بيتسأل لما يرجع بعد غياب في مواعيد الشغل.
        لو مش مقتنع بفترة دوس «مش مقبول»، ودقايقها هترجع «خامل».
      </p>
      {err && <ErrorBox error={err} />}
      <ul className="mon-periods">
        {rows.map((p) => (
          <li key={p.id} className={p.rejected ? 'rejected' : ''}>
            <span className="mono" dir="ltr">{clock(p.from)} – {p.to ? clock(p.to) : '…'}</span>
            <span className="mon-period-what">
              <b>{p.label}</b> · {dur(p.minutes)}
              <span className="muted small"> · {p.source === 'button' ? 'استراحة من الأيقونة' : 'رد على «كنت فين؟»'}
                {p.auto_ended ? ' · خلصت لوحدها (عدّت الحد)' : ''}{!p.to ? ' · لسه مستمرة' : ''}</span>
            </span>
            {p.rejected && <span className="badge badge-bad">مش مقبول{p.reviewed_by ? ` · ${p.reviewed_by}` : ''}</span>}
            <button className="btn btn-sm" disabled={busy === p.id} onClick={() => review(p, !p.rejected)}>
              {p.rejected ? 'مقبول' : 'مش مقبول'}
            </button>
          </li>
        ))}
      </ul>
    </div>
  )
}

const hhmm = (t) => { const [h, m] = String(t || '0:0').split(':').map(Number); return h * 60 + (m || 0) }
const cairoMinute = (v) => { const [h, m] = clock(v).split(':').map(Number); return h * 60 + m }

/** one strip per day: every minute that came in, coloured by its state; the shift is marked */
/** the same rule as app_private.monitor_app_kind (0101): the longest title word, then the program, else neutral */
export function kindClassifier(cats) {
  const words = (cats || []).filter((c) => c.match === 'title').sort((a, b) => b.pattern.length - a.pattern.length || a.id - b.id)
  const apps = new Map((cats || []).filter((c) => c.match === 'app').map((c) => [c.pattern, c.kind]))
  return (app, title) => {
    const t = (title || '').toLowerCase()
    const w = t && words.find((c) => t.includes(c.pattern))
    return w ? w.kind : apps.get((app || '').toLowerCase()) || 'neutral'
  }
}

/** kindOf (optional): color the active minutes by work / not work / neutral instead of one green */
export function Timeline({ minutes, shift, kindOf }) {
  const pts = useMemo(() => minutes.map(([t, st, app, title]) => ({ m: cairoMinute(t), st, app, title, t })), [minutes])
  const [hover, setHover] = useState(null)
  const byMinute = useMemo(() => new Map(pts.map((p) => [p.m, p])), [pts])
  const s0 = hhmm(shift?.start); const s1 = hhmm(shift?.end)
  const lo = Math.max(0, Math.floor((Math.min(s0, ...pts.map((p) => p.m)) - 30) / 60) * 60)
  const hi = Math.min(1440, Math.ceil((Math.max(s1, ...pts.map((p) => p.m + 1)) + 30) / 60) * 60)
  const span = hi - lo
  const x = (m) => `${((m - lo) / span) * 100}%`
  const hours = []
  for (let h = lo; h <= hi; h += 60) hours.push(h)
  const kinds = kindOf ? Object.fromEntries(['productive', 'unproductive', 'neutral'].map((k) => [k, pts.filter((p) => p.st === 'active' && kindOf(p.app, p.title) === k).length])) : null
  const counts = Object.fromEntries(['active', 'idle', 'suspicious', 'locked', 'break', 'away'].map((k) => [k, pts.filter((p) => p.st === k).length]).filter(([k, n]) => n || !['break', 'away'].includes(k)))
  return (
    <div className="tl-wrap">
      <div className="mon-tl" onMouseLeave={() => setHover(null)} onMouseMove={(e) => {
        const r = e.currentTarget.getBoundingClientRect()
        setHover(byMinute.get(Math.floor(lo + ((e.clientX - r.left) / r.width) * span)) || null)
      }}>
        <div className="mon-tl-shift" style={{ insetInlineStart: x(s0), width: `${((s1 - s0) / span) * 100}%` }} title="مواعيد الشغل" />
        {pts.map((p) => (
          <span key={p.t} className={`mon-tl-m mon-${p.st} ${kindOf && p.st === 'active' ? `mon-tl-kind k-${kindOf(p.app, p.title)}` : ''} ${hover === p ? 'on' : ''}`} style={{ insetInlineStart: x(p.m), width: `calc(${100 / span}% + .3px)` }} />
        ))}
      </div>
      <div className="mon-tl-axis">
        {hours.map((h) => <span key={h} style={{ insetInlineStart: x(h) }}>{String(h / 60).padStart(2, '0')}</span>)}
      </div>
      <div className="mon-tl-foot">
        <span className="mon-legend">
          {kinds && Object.entries(kinds).map(([k, n]) => (
            <span key={k}><i className={`mon-dot mon-tl-kind k-${k}`} />شغل {k === 'productive' ? 'منتج' : k === 'unproductive' ? 'غير منتج' : 'محايد'} {dur(n)}</span>
          ))}
          {Object.entries(counts).filter(([k]) => !kinds || k !== 'active').map(([k, n]) => (
            <span key={k}><i className={`mon-dot mon-${k}`} />{STATE[k].label} {dur(n)}</span>
          ))}
          <span><i className="mon-dot mon-none" />مفيش بيانات (مقفول أو أوفلاين)</span>
        </span>
        <span className="mon-tl-hover" aria-live="polite">
          {hover ? <><b className="mono">{clock(hover.t)}</b> {STATE[hover.st]?.label}{kindOf && hover.st === 'active' ? ` (${kindOf(hover.app, hover.title) === 'productive' ? 'منتج' : kindOf(hover.app, hover.title) === 'unproductive' ? 'غير منتج' : 'محايد'})` : ''} {hover.app ? `· ${hover.app}` : ''} {hover.title ? `— ${hover.title}` : ''}</>
            : <span className="muted">مرّر على الشريط علشان تشوف كل دقيقة</span>}
        </span>
      </div>
    </div>
  )
}

function AppBars({ rows }) {
  if (!rows?.length) return <Empty>مفيش وقت شغل.</Empty>
  const max = Math.max(...rows.map((r) => r.minutes))
  return (
    <table className="table table-compact mon-apps">
      <tbody>
        {rows.map((r) => (
          <tr key={r.app}>
            <td className="mono">{r.app}</td>
            <td className="mon-bar-cell">{r.productive !== undefined ? <KindBar r={r} max={max} /> : <span className="mon-bar" style={{ width: `${(r.minutes / max) * 100}%` }} />}</td>
            <td className="num">{dur(r.minutes)}</td>
          </tr>
        ))}
      </tbody>
    </table>
  )
}

// ================================================================ لقطات الشاشة
function Shots({ employeeId, day }) {
  const emps = useLoad(() => monitor.employees(), [])
  const { data, error, loading, reload } = useLoad(() => monitor.screenshots(employeeId, day, 300), [employeeId, day])
  const [f, setF] = useState('all')
  const cats = useLoad(() => monitor.appCategories(), [])
  const kindOf = useMemo(() => kindClassifier(cats.data), [cats.data])
  const nav = (e, d) => go(`monitor/shots?d=${d}${e ? `&e=${e}` : ''}`)
  const unprod = (s) => !!s.app && kindOf(s.app, s.title) === 'unproductive'
  const rows = (data || []).filter((s) => f === 'all' || (f === 'flag' && (s.same_as_before || s.black || s.state === 'suspicious')) || (f === 'unproductive' && unprod(s)))
  const nUnprod = (data || []).filter(unprod).length
  return (
    <>
      <div className="toolbar">
        <select className="input" value={employeeId || ''} onChange={(e) => nav(e.target.value, day)} aria-label="الموظف">
          <option value="">كل الموظفين</option>
          {(emps.data || []).filter((e) => e.active).map((e) => <option key={e.id} value={e.id}>{e.full_name}</option>)}
        </select>
        <input type="date" className="input" value={day} max={cairoToday()} onChange={(e) => e.target.value && nav(employeeId, e.target.value)} aria-label="اليوم" />
        <span className="chips">
          <button className={f === 'all' ? 'chip active' : 'chip'} onClick={() => setF('all')}>الكل</button>
          <button className={f === 'flag' ? 'chip active' : 'chip'} onClick={() => setF('flag')}>اللي فيها حاجة غريبة</button>
          <button className={f === 'unproductive' ? 'chip active' : 'chip'} onClick={() => setF('unproductive')}>على حاجة غير منتجة ({nUnprod})</button>
        </span>
      </div>
      <p className="muted small">الصور الصغيرة مش بتتسجل؛ فتح أي لقطة بالحجم الكامل بيتسجل في سجل التدقيق باسمك.</p>
      {error ? <ErrorBox error={error} onRetry={reload} /> : loading && !data ? <Loading /> : !rows.length ? <Empty>مفيش لقطات.</Empty> : <ShotGrid key={`${employeeId}-${day}-${f}`} shots={rows} />}
    </>
  )
}

// ================================================================ الحضور

function RangePicker({ from, to, onChange, extra }) {
  const today = cairoToday()
  const presets = [
    ['النهارده', today, today],
    ['امبارح', addDays(today, -1), addDays(today, -1)],
    ['الأسبوع ده', weekStart(today), today],
    ['آخر 30 يوم', addDays(today, -29), today],
  ]
  return (
    <div className="toolbar">
      <span className="chips">
        {presets.map(([l, a, b]) => <button key={l} className={from === a && to === b ? 'chip active' : 'chip'} onClick={() => onChange(a, b)}>{l}</button>)}
      </span>
      <input type="date" className="input" value={from} max={to} onChange={(e) => e.target.value && onChange(e.target.value, to)} aria-label="من" />
      <input type="date" className="input" value={to} min={from} max={today} onChange={(e) => e.target.value && onChange(from, e.target.value)} aria-label="إلى" />
      {extra}
    </div>
  )
}

// the fingerprint and the PC disagree: punched in but no PC activity that day, or the PC started an hour after the punch
function punchGap(r) {
  if (!r.work_day) return null
  if (r.punch && !r.first) return 'بصم بس مفيش أي نشاط على الجهاز اليوم ده'
  if (r.punch && r.first && cairoMinute(r.first) - hhmm(r.punch.in) >= 60) return 'أول نشاط على الجهاز بعد البصمة بأكتر من ساعة'
  return null
}

function OvertimeCell({ o }) {
  if (o.off_day) return <span className="badge badge-muted" title="شغل في يوم إجازة">إجازة {dur(o.off_day)}</span>
  return <span className="nowrap" title={`قبل المواعيد ${dur(o.before)} · بعدها ${dur(o.after)}`}>{dur(o.before + o.after)}</span>
}

/** one cell per employee per day: present / late / absent / day off, the day's work on hover, a click opens the day */
const GRID_STATES = [['ok', 'حاضر'], ['late', 'متأخر'], ['bad', 'غياب'], ['off', 'إجازة'], ['none', 'مفيش نشاط'], ['before', 'قبل المراقبة']]
const shortDate = (d) => `${Number(d.slice(8))}/${Number(d.slice(5, 7))}`
function gridState(r) {
  if (!r) return null
  if (r.absent) return 'bad'
  if (r.off === 'قبل المراقبة' && !r.first) return 'before'
  if (!r.work_day) return r.first ? 'ok' : 'off'
  if (!r.first) return 'none'
  return r.late > 15 ? 'late' : 'ok'
}
function AttendanceGrid({ rows, people, from, to }) {
  const by = new Map(rows.map((r) => [`${r.employee_id}-${r.day}`, r]))
  const days = []
  for (let d = from; d <= to && d <= cairoToday(); d = addDays(d, 1)) days.push(d)
  const wd = (d) => new Date(`${d}T12:00:00Z`).getUTCDay()
  const tip = (p, r) => {
    const st = { ok: 'حاضر', late: `متأخر ${r.late} دقيقة`, bad: 'غياب', off: r.off || 'إجازة', none: 'مفيش نشاط', before: 'قبل المراقبة' }[gridState(r)]
    return `${p.name} · ${dayShortLabel(r.day)}: ${st}${r.first ? ` · ${clock(r.first)} – ${clock(r.last)} · شغل ${dur(r.work)}` : ''}`
  }
  return (
    <div className="card">
      <div className="mon-grid-wrap">
        <table className="mon-grid">
          <thead>
            <tr>
              <th className="mon-grid-name">الموظف</th>
              {days.map((d) => <th key={d} className={wd(d) === 5 ? 'mon-grid-fri' : ''} title={dayShortLabel(d)}>{Number(d.slice(8))}</th>)}
              <th title="حضر / أيام الشغل">حضر</th><th>غاب</th><th>اتأخر</th>
            </tr>
          </thead>
          <tbody>
            {people.map((p) => (
              <tr key={p.id}>
                <td className="mon-grid-name strong">{p.name}</td>
                {days.map((d) => {
                  const r = by.get(`${p.id}-${d}`); const st = gridState(r)
                  return (
                    <td key={d} className={st ? `mon-grid-cell g-${st}` : 'mon-grid-cell'} title={r ? tip(p, r) : ''}
                      onClick={r ? () => go(`monitor/day/${p.id}?d=${d}`) : undefined}>
                      {st === 'late' ? r.late : st === 'bad' ? '×' : ''}
                    </td>
                  )
                })}
                <td>{p.present}/{p.days}</td><td>{p.absent || '—'}</td><td>{p.lateDays || '—'}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      <div className="mon-legend">
        {GRID_STATES.map(([k, l]) => <span key={k}><i className={`mon-dot mon-grid-cell g-${k}`} />{l}</span>)}
        <span className="muted">الرقم في الخانة الصفرا = دقايق التأخير · وقّف على أي خانة تشوف تفاصيلها، ودوس عليها تفتح اليوم</span>
      </div>
    </div>
  )
}

/** HR's leaves and official holidays in the range, and the holidays coming (0114) — read from «شؤون الموظفين», nothing entered here */
function DaysOff({ from, to, group }) {
  const { data } = useLoad(() => monitor.daysOff(from, to, group ? Number(group) : null), [from, to, group])
  if (!data) return null
  const today = cairoToday()
  const span = (a, b) => (a === b ? shortDate(a) : `${shortDate(a)} – ${shortDate(b)}`)
  const inRange = data.holidays.filter((h) => h.day <= to)
  const coming = data.holidays.filter((h) => h.day > to && h.day > today).slice(0, 3)
  if (!data.leaves.length && !inRange.length && !coming.length) return null
  return (
    <div className="card mon-daysoff">
      <h2>الإجازات <span className="muted small">(من «شؤون الموظفين»)</span></h2>
      <div className="mon-daysoff-list">
        {inRange.map((h) => <span key={h.day} className="mon-daysoff-item mon-daysoff-holiday"><b>إجازة رسمية</b> {h.name} · {shortDate(h.day)}</span>)}
        {data.leaves.map((l, i) => (
          <span key={i} className={`mon-daysoff-item ${l.status === 'pending' ? 'mon-daysoff-pending' : ''}`} title={l.status === 'pending' ? 'لسه مستني موافقة في شؤون الموظفين' : ''}>
            <b>{l.name}</b> {l.label} · {span(l.from, l.to)}{l.days === 2 ? ' (يومين)' : l.days > 2 ? ` (${l.days} ${l.days > 10 ? 'يوم' : 'أيام'})` : ''}{l.status === 'pending' && <span className="badge badge-warn">مستني موافقة</span>}
          </span>
        ))}
        {coming.map((h) => <span key={h.day} className="mon-daysoff-item mon-daysoff-holiday muted">جاية: {h.name} · {shortDate(h.day)}</span>)}
      </div>
    </div>
  )
}

function Attendance({ from: f0, to: t0 }) {
  const today = cairoToday()
  const from = f0 || weekStart(today); const to = t0 || today
  const groups = useLoad(() => monitor.groups(), [])
  const [group, setGroup] = useKept('Attendance.group', '')
  const [view, setView] = useKept('Attendance.view', 'people')
  const { data, error, loading, reload } = useLoad(() => monitor.attendance(from, to, group ? Number(group) : null), [from, to, group])
  const ot = useLoad(() => monitor.overtime(from, to, group ? Number(group) : null), [from, to, group])
  const otBy = useMemo(() => new Map((ot.data || []).map((o) => [`${o.employee_id}-${o.day}`, o])), [ot.data])
  const otOf = (r) => otBy.get(`${r.employee_id}-${r.day}`)
  const otSum = (o) => (o ? o.before + o.after + o.off_day : 0)
  const nav = (a, b) => go(`monitor/attendance?from=${a}&to=${b}`)
  const ex = useExport()
  const hrs = (m) => (m === null || m === undefined ? null : Math.round((m / 60) * 100) / 100)
  const status = (r) => (r.absent ? 'غياب' : !r.work_day ? r.off || 'إجازة' : !r.first ? '—' : r.late > 15 ? `متأخر ${r.late} دقيقة` : 'حاضر')
  const groupName = group && groups.data ? groups.data.find((g) => String(g.id) === group)?.name : null
  function exportAs(format) {
    const filters = [['من', from], ['إلى', to], ...(groupName ? [['القسم', groupName]] : [])]
    if (view === 'people') {
      ex.run(format, {
        fileName: `monitor-attendance-${from}-${to}`, title: 'الحضور — ملخص لكل موظف', rows: people, filters,
        columns: [['الموظف', (p) => xt(p.name)], ['القسم', (p) => xt(p.group)], ['أيام الشغل', (p) => xn(p.days)], ['حضر', (p) => xn(p.present)],
          ['غاب', (p) => xn(p.absent)], ['إجازة', (p) => xn(p.off)], ['أيام تأخير', (p) => xn(p.lateDays)], ['دقايق التأخير', (p) => xn(p.late)],
          ['ساعات الشغل', (p) => xn(hrs(p.work))], ['متوسط اليوم (ساعة)', (p) => xn(hrs(p.present ? p.work / p.present : 0))],
          ['النشاط %', (p) => xn(p.act.length ? Math.round(p.act.reduce((a, b) => a + b, 0) / p.act.length) : null)],
          ['خامل (ساعة)', (p) => xn(hrs(p.idle))], ['مشبوه (دقيقة)', (p) => xn(p.suspicious)],
          ['إضافي في أيام الشغل (ساعة)', (p) => xn(hrs(p.ot))], ['شغل في أيام الإجازة (ساعة)', (p) => xn(hrs(p.otOff))]],
      })
    } else {
      ex.run(format, {
        fileName: `monitor-attendance-days-${from}-${to}`, title: 'الحضور — يوم بيوم', rows: data, filters,
        columns: [['اليوم', (r) => xt(r.day)], ['الموظف', (r) => xt(r.name)], ['القسم', (r) => xt(r.group)], ['الحالة', (r) => xt(status(r))],
          ['بصمة الدخول', (r) => xt(r.punch?.in)], ['بصمة الخروج', (r) => xt(r.punch?.out)],
          ['أول نشاط', (r) => xt(r.first ? clock(r.first) : null)], ['آخر نشاط', (r) => xt(r.last ? clock(r.last) : null)],
          ['دقايق الشغل', (r) => xn(r.first ? r.work : null)], ['النشاط %', (r) => xn(r.activity)], ['خامل (دقيقة)', (r) => xn(r.first ? r.idle : null)],
          ['مشبوه (دقيقة)', (r) => xn(r.suspicious)], ['تأخير (دقيقة)', (r) => xn(r.late > 15 ? r.late : null)],
          ['إضافي قبل المواعيد (دقيقة)', (r) => xn(otOf(r)?.before || null)], ['إضافي بعد المواعيد (دقيقة)', (r) => xn(otOf(r)?.after || null)],
          ['شغل في يوم إجازة (دقيقة)', (r) => xn(otOf(r)?.off_day || null)], ['ملاحظة البصمة', (r) => xt(punchGap(r) || null)]],
      })
    }
  }
  const people = useMemo(() => {
    const m = new Map()
    for (const r of data || []) {
      const p = m.get(r.employee_id) || { id: r.employee_id, name: r.name, group: r.group, days: 0, present: 0, absent: 0, off: 0, late: 0, lateDays: 0, work: 0, idle: 0, suspicious: 0, act: [], ot: 0, otOff: 0 }
      const o = otBy.get(`${r.employee_id}-${r.day}`)
      if (o) { p.ot += o.before + o.after; p.otOff += o.off_day }
      if (r.work_day) p.days++
      if (r.first) p.present++
      if (r.absent) p.absent++
      if (r.off && r.off !== 'قبل المراقبة') p.off++   // قبل أول نشاط (0113) مش إجازة
      if (r.late > 15) { p.lateDays++; p.late += r.late }
      p.work += r.work || 0; p.idle += r.idle || 0; p.suspicious += r.suspicious || 0
      if (r.activity !== null && r.activity !== undefined) p.act.push(r.activity)
      m.set(r.employee_id, p)
    }
    return [...m.values()].sort((a, b) => a.name.localeCompare(b.name, 'ar'))
  }, [data, otBy])
  const extra = (
    <>
      <select className="input" value={group} onChange={(e) => setGroup(e.target.value)} aria-label="القسم">
        <option value="">كل الأقسام</option>
        {(groups.data || []).map((g) => <option key={g.id} value={g.id}>{g.name}</option>)}
      </select>
      <span className="chips">
        <button className={view === 'people' ? 'chip active' : 'chip'} onClick={() => setView('people')}>ملخص لكل موظف</button>
        <button className={view === 'days' ? 'chip active' : 'chip'} onClick={() => setView('days')}>يوم بيوم</button>
        <button className={view === 'grid' ? 'chip active' : 'chip'} onClick={() => setView('grid')}>جدول بالألوان</button>
      </span>
      <ExportButtons onExport={exportAs} busy={ex.busy} disabled={!data?.length} />
    </>
  )
  return (
    <>
      <RangePicker from={from} to={to} onChange={nav} extra={extra} />
      {ex.error && <ErrorBox error={ex.error} />}
      <p className="muted small">التأخير = أول نشاط بعد بداية المواعيد (أكتر من 15 دقيقة بيتحسب يوم تأخير). الغياب = يوم شغل مفيش فيه أي نشاط. الإجازات الرسمية والإجازات المتوافق عليها في «شؤون الموظفين» مش بتتحسب غياب. الإضافي = شغل فعلي على الجهاز قبل أو بعد المواعيد، أو في يوم إجازة.</p>
      <DaysOff from={from} to={to} group={group} />
      {error ? <ErrorBox error={error} onRetry={reload} /> : loading && !data ? <Loading /> : !data.length ? <Empty>مفيش بيانات.</Empty> : view === 'people' ? (
        <div className="table-wrap">
          <table className="table">
            <thead><tr><th>الموظف</th><th>القسم</th><th>حضر</th><th>غاب</th><th>إجازة</th><th>اتأخر</th><th>وقت الشغل</th><th>متوسط اليوم</th><th>النشاط</th><th>خامل</th><th>مشبوه</th><th title="شغل فعلي على الجهاز قبل أو بعد المواعيد، وفي أيام الإجازة">إضافي</th></tr></thead>
            <tbody>
              {people.map((p) => (
                <tr key={p.id} className="row-link" onClick={() => go(`monitor/day/${p.id}?d=${to}`)}>
                  <td className="strong">{p.name}</td>
                  <td className="muted">{p.group || '—'}</td>
                  <td>{p.present} / {p.days}</td>
                  <td>{p.absent ? <span className="badge badge-bad">{p.absent}</span> : 0}</td>
                  <td>{p.off ? <span className="badge badge-muted">{p.off}</span> : 0}</td>
                  <td>{p.lateDays ? <span className="badge badge-warn">{p.lateDays} يوم · {dur(p.late)}</span> : 0}</td>
                  <td className="strong">{dur(p.work)}</td>
                  <td>{dur(p.present ? p.work / p.present : 0)}</td>
                  <td>{p.act.length ? pct(Math.round(p.act.reduce((a, b) => a + b, 0) / p.act.length)) : '—'}</td>
                  <td>{dur(p.idle)}</td>
                  <td>{p.suspicious ? <span className="badge badge-bad">{dur(p.suspicious)}</span> : '—'}</td>
                  <td className="mon-ot">{p.ot + p.otOff ? <>{dur(p.ot)}{p.otOff ? <div className="muted small">إجازة {dur(p.otOff)}</div> : null}</> : '—'}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      ) : view === 'grid' ? <AttendanceGrid rows={data} people={people} from={from} to={to} /> : (
        <div className="table-wrap">
          <table className="table table-compact">
            <thead><tr><th>اليوم</th><th>الموظف</th><th>الحالة</th><th title="أول وآخر بصمة على جهاز البصمة (شؤون الموظفين)">البصمة</th><th>أول نشاط</th><th>آخر نشاط</th><th>وقت الشغل</th><th>النشاط</th><th>خامل</th><th>مشبوه</th><th title="قبل المواعيد · بعدها · في يوم إجازة">إضافي</th></tr></thead>
            <tbody>
              {data.map((r) => (
                <tr key={`${r.employee_id}-${r.day}`} className="row-link" onClick={() => go(`monitor/day/${r.employee_id}?d=${r.day}`)}>
                  <td>{dayShortLabel(r.day)}</td>
                  <td className="strong">{r.name}</td>
                  <td>{r.absent ? <span className="badge badge-bad">غياب</span> : !r.work_day ? <span className="badge badge-muted">{r.off || 'إجازة'}</span>
                    : !r.first ? '—' : r.late > 15 ? <span className="badge badge-warn">متأخر {dur(r.late)}</span> : <span className="badge badge-ok">حاضر</span>}</td>
                  <td className="mono" dir="ltr">{r.punch ? `${r.punch.in}${r.punch.out ? ` – ${r.punch.out}` : ''}` : '—'}{punchGap(r) && <span className="badge badge-warn" title={punchGap(r)}>!</span>}</td>
                  <td className="mono">{clock(r.first)}</td>
                  <td className="mono">{clock(r.last)}</td>
                  <td className="strong">{r.first ? dur(r.work) : '—'}</td>
                  <td>{pct(r.activity)}</td>
                  <td>{r.first ? dur(r.idle) : '—'}</td>
                  <td>{r.suspicious ? <span className="badge badge-bad">{dur(r.suspicious)}</span> : '—'}</td>
                  <td className="mon-ot">{otSum(otOf(r)) ? <OvertimeCell o={otOf(r)} /> : '—'}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </>
  )
}

// ================================================================ البرامج والمواقع
const KINDS = [['productive', 'منتج'], ['unproductive', 'غير منتج'], ['neutral', 'محايد']]
const kindLabel = (k) => (KINDS.find(([v]) => v === k) || KINDS[2])[1]

/** one bar split into work / not work / neutral minutes */
function KindBar({ r, max }) {
  const w = (n) => `${(100 * n) / max}%`
  return (
    <span className="mon-kind-bar" title={`منتج ${dur(r.productive)} · غير منتج ${dur(r.unproductive)} · محايد ${dur(r.neutral)}`}>
      <span className="k-productive" style={{ width: w(r.productive) }} />
      <span className="k-unproductive" style={{ width: w(r.unproductive) }} />
      <span className="k-neutral" style={{ width: w(r.neutral) }} />
    </span>
  )
}

function Apps({ from: f0, to: t0, employeeId, access }) {
  const today = cairoToday()
  const from = f0 || weekStart(today); const to = t0 || today
  const emps = useLoad(() => monitor.employees(), [])
  const { data, error, loading, reload } = useLoad(() => monitor.apps(from, to, employeeId), [from, to, employeeId])
  const prod = useLoad(() => monitor.productivity(from, to, employeeId), [from, to, employeeId])
  const cats = useLoad(() => monitor.appCategories(), [])
  const [err, setErr] = useState(null)
  const nav = (a, b, e = employeeId) => go(`monitor/apps?from=${a}&to=${b}${e ? `&e=${e}` : ''}`)
  const total = (data || []).reduce((a, r) => a + r.minutes, 0)
  const max = Math.max(1, ...(data || []).map((r) => r.minutes))
  const setKind = async (match, pattern, kind) => {
    setErr(null)
    try {
      await monitor.setAppCategory(match, pattern, kind)
      cats.reload(); reload(); prod.reload()
    } catch (e) { setErr(e) }
  }
  const extra = (
    <select className="input" value={employeeId || ''} onChange={(e) => nav(from, to, e.target.value)} aria-label="الموظف">
      <option value="">كل الموظفين</option>
      {(emps.data || []).filter((e) => e.active).map((e) => <option key={e.id} value={e.id}>{e.full_name}</option>)}
    </select>
  )
  const sum = (k) => (prod.data || []).reduce((a, r) => a + r[k], 0)
  const allActive = sum('active')
  return (
    <>
      <RangePicker from={from} to={to} onChange={(a, b) => nav(a, b)} extra={extra} />
      <p className="muted small">بيتحسب وقت الشغل الفعلي بس (مش الخامل ولا المشبوه). أسماء النوافذ بتوضح الموقع أو الملف.</p>
      {err && <ErrorBox error={err} />}

      <section className="card mon-productivity">
        <h3>الوقت المنتج</h3>
        {prod.error ? <ErrorBox error={prod.error} onRetry={prod.reload} /> : prod.loading && !prod.data ? <Loading /> : !prod.data.length ? <Empty>مفيش بيانات.</Empty> : (
          <>
            <div className="stats">
              <Stat label={`منتج · ${dur(sum('productive'))}`} value={pct(Math.round((100 * sum('productive')) / Math.max(1, allActive)))} tone="ok" />
              <Stat label={`غير منتج · ${dur(sum('unproductive'))}`} value={pct(Math.round((100 * sum('unproductive')) / Math.max(1, allActive)))} tone="bad" />
              <Stat label={`محايد · ${dur(sum('neutral'))}`} value={pct(Math.round((100 * sum('neutral')) / Math.max(1, allActive)))} />
            </div>
            <div className="table-wrap">
              <table className="table table-compact">
                <thead><tr><th>الموظف</th><th>وقت الشغل</th><th className="mon-bar-cell" aria-label="التقسيم" /><th>منتج</th><th>غير منتج</th></tr></thead>
                <tbody>
                  {prod.data.map((r) => (
                    <tr key={r.employee_id}>
                      <td><a href={`#/monitor/apps?from=${from}&to=${to}&e=${r.employee_id}`}>{r.full_name}</a></td>
                      <td>{dur(r.active)}</td>
                      <td className="mon-bar-cell"><KindBar r={r} max={r.active || 1} /></td>
                      <td className="strong">{r.pct == null ? '—' : pct(r.pct)}</td>
                      <td>{dur(r.unproductive)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          </>
        )}
      </section>

      {error ? <ErrorBox error={error} onRetry={reload} /> : loading && !data ? <Loading /> : !data.length ? <Empty>مفيش بيانات.</Empty> : (
        <div className="table-wrap">
          <table className="table mon-apps">
            <thead><tr><th>البرنامج</th><th>الوقت</th><th className="mon-bar-cell" aria-label="نسبة" /><th>من الإجمالي</th><th>التصنيف</th><th>موظفين</th><th>أمثلة للنوافذ</th></tr></thead>
            <tbody>
              {data.map((r) => (
                <tr key={r.app}>
                  <td className="mono strong">{r.app}</td>
                  <td className="strong">{dur(r.minutes)}</td>
                  <td className="mon-bar-cell"><KindBar r={r} max={max} /></td>
                  <td>{pct(Math.round((100 * r.minutes) / total))}</td>
                  <td>
                    {access?.manage && r.app !== '—' ? (
                      <select className="input" aria-label={`تصنيف ${r.app}`} value={r.app_kind || 'neutral'}
                        onChange={(e) => setKind('app', r.app, e.target.value === 'neutral' ? null : e.target.value)}>
                        {KINDS.map(([v, l]) => <option key={v} value={v}>{l}</option>)}
                      </select>
                    ) : <span className={`mon-kind k-${r.app_kind || 'neutral'}`}>{kindLabel(r.app_kind)}</span>}
                  </td>
                  <td>{r.employees}</td>
                  <td className="small muted mon-titles">{(r.titles || []).join(' · ')}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}

      <TitleWords cats={cats} manage={access?.manage} onSet={setKind} />
    </>
  )
}

/** words in the window title (youtube, noon seller): they win over the program */
function TitleWords({ cats, manage, onSet }) {
  const [word, setWord] = useState('')
  const [kind, setKind] = useKept('TitleWords.kind', 'unproductive')
  const rows = (cats.data || []).filter((c) => c.match === 'title')
  const add = async (e) => {
    e.preventDefault()
    if (word.trim().length < 2) return
    await onSet('title', word.trim(), kind)
    setWord('')
  }
  return (
    <section className="card mon-title-words">
      <h3>كلمات في عنوان النافذة</h3>
      <p className="muted small">لو عنوان النافذة فيه الكلمة دي، الدقيقة بتتحسب بالتصنيف ده مهما كان البرنامج (مثلاً «youtube» في كروم = غير منتج، «noon seller» = منتج).</p>
      {cats.error ? <ErrorBox error={cats.error} onRetry={cats.reload} /> : !rows.length ? <Empty>مفيش كلمات.</Empty> : (
        <ul className="mon-word-list">
          {rows.map((c) => (
            <li key={c.id} className={`mon-kind k-${c.kind}`}>
              <span className="mono">{c.pattern}</span> · {kindLabel(c.kind)}
              {manage && <button className="btn btn-ghost btn-sm" aria-label={`شيل ${c.pattern}`} onClick={() => onSet('title', c.pattern, null)}>×</button>}
            </li>
          ))}
        </ul>
      )}
      {manage && (
        <form className="row mon-word-form" onSubmit={add}>
          <input className="input" value={word} onChange={(e) => setWord(e.target.value)} placeholder="كلمة، مثلاً youtube" aria-label="الكلمة" maxLength={80} />
          <select className="input" value={kind} onChange={(e) => setKind(e.target.value)} aria-label="التصنيف">
            {KINDS.map(([v, l]) => <option key={v} value={v}>{l}</option>)}
          </select>
          <button className="btn" type="submit" disabled={word.trim().length < 2}>أضف</button>
        </form>
      )}
    </section>
  )
}
