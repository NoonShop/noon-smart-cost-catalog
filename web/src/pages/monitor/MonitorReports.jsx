// «متابعة الأجهزة ← التقارير» (database 0078): any period up to 93 days — the team, the groups, one employee.
import { useMemo, useState } from 'react'
import { monitor } from '@api'
import { useLoad, Loading, ErrorBox, Empty, Stat, go } from '../../ui.jsx'
import { n, t } from '../../lib/exporter.js'
import { ExportButtons, useExport } from '../toolkit.jsx'
import { cairoToday, addDays, weekStart, monthStart, dayLabel, dayShortLabel, clock, dur, pct } from './shared.jsx'

function presets() {
  const today = cairoToday()
  const ws = weekStart(today); const ms = monthStart(today)
  const lastMonthEnd = addDays(ms, -1)
  return [
    ['الأسبوع ده', ws, today],
    ['الأسبوع اللي فات', addDays(ws, -7), addDays(ws, -1)],
    ['الشهر ده', ms, today],
    ['الشهر اللي فات', monthStart(lastMonthEnd), lastMonthEnd],
    ['آخر 30 يوم', addDays(today, -29), today],
  ]
}
const hours = (m) => (m === null || m === undefined ? null : Math.round((m / 60) * 100) / 100)

/** route: monitor/reports[/<employee>]?from=&to=&g= */
export default function MonitorReports({ employeeId, query }) {
  const q = new URLSearchParams(query)
  const today = cairoToday()
  const from = q.get('from') || weekStart(today)
  const to = q.get('to') || today
  const group = q.get('g') ? Number(q.get('g')) : null
  const nav = (o) => {
    const v = { from, to, g: group, e: employeeId, ...o }
    go(`monitor/reports${v.e ? `/${v.e}` : ''}?from=${v.from}&to=${v.to}${v.g ? `&g=${v.g}` : ''}`)
  }
  const groups = useLoad(() => monitor.groups(), [])
  const { data: raw, error, loading, reload } = useLoad(() => monitor.report(from, to, group, employeeId || null), [from, to, group, employeeId])
  // overtime (0108): work outside the shift and on days off; the function takes up to 62 days
  const otOk = (new Date(to) - new Date(from)) / 86400000 <= 62
  const ot = useLoad(() => (otOk ? monitor.overtime(from, to, group) : Promise.resolve(null)), [from, to, group])
  const data = useMemo(() => withOvertime(raw, ot.data), [raw, ot.data])
  return (
    <div className="mon-report">
      <div className="toolbar mon-report-bar">
        <span className="chips">
          {presets().map(([l, a, b]) => <button key={l} className={from === a && to === b ? 'chip active' : 'chip'} onClick={() => nav({ from: a, to: b })}>{l}</button>)}
        </span>
        <input type="date" value={from} max={to} onChange={(e) => e.target.value && nav({ from: e.target.value })} aria-label="من" />
        <input type="date" value={to} min={from} max={today} onChange={(e) => e.target.value && nav({ to: e.target.value })} aria-label="إلى" />
        {!employeeId && (
          <select value={group || ''} onChange={(e) => nav({ g: e.target.value ? Number(e.target.value) : null })} aria-label="القسم">
            <option value="">كل الأقسام</option>
            {(groups.data || []).map((g) => <option key={g.id} value={g.id}>{g.name}</option>)}
          </select>
        )}
      </div>
      <div className="mon-print-head">
        <h2>{employeeId && data?.employees?.[0] ? `تقرير ${data.employees[0].name}` : 'تقرير متابعة الأجهزة'}</h2>
        <span>من {dayLabel(from)} لـ {dayLabel(to)}{group && groups.data ? ` · ${groups.data.find((g) => g.id === group)?.name || ''}` : ''}</span>
      </div>
      {error ? <ErrorBox error={error} onRetry={reload} /> : loading && !data ? <Loading /> : !data.employees.length ? <Empty>مفيش موظفين في الفترة دي.</Empty>
        : employeeId ? <EmployeeReport r={data} from={from} to={to} onBack={() => nav({ e: null })} />
        : <TeamReport r={data} from={from} to={to} group={group} onEmployee={(id) => nav({ e: id })} />}
    </div>
  )
}

/** adds ot (outside the shift on work days) and ot_off (days off) in minutes; null when not known */
function withOvertime(r, ot) {
  if (!r) return r
  if (!ot) return { ...r, employees: r.employees.map((e) => ({ ...e, ot: null, ot_off: null })) }
  const per = new Map(); const day = new Map()
  for (const o of ot) {
    const p = per.get(o.employee_id) || { ot: 0, ot_off: 0 }
    p.ot += o.before + o.after; p.ot_off += o.off_day
    per.set(o.employee_id, p); day.set(`${o.employee_id}-${o.day}`, o)
  }
  const id = r.employees.length === 1 ? r.employees[0].id : null
  return {
    ...r,
    employees: r.employees.map((e) => ({ ...e, ...(per.get(e.id) || { ot: 0, ot_off: 0 }) })),
    detail: r.detail && r.detail.map((d) => { const o = day.get(`${id}-${d.day}`); return { ...d, ot: o ? o.before + o.after : 0, ot_off: o ? o.off_day : 0 } }),
  }
}
/** a section's productive share and overtime, from its people's rows (the same section text and id) */
function groupExtra(rows, g) {
  const es = rows.filter((e) => (e.group_id ?? null) === (g.group_id ?? null) && (e.group || null) === (g.group || null))
  const k = es.reduce((a, e) => (e.kinds ? { p: a.p + e.kinds.productive, all: a.all + e.kinds.productive + e.kinds.unproductive + e.kinds.neutral } : a), { p: 0, all: 0 })
  const known = es.some((e) => e.ot !== null && e.ot !== undefined)
  return { prod: k.all ? Math.round((100 * k.p) / k.all) : null,
    ot: known ? es.reduce((a, e) => a + (e.ot || 0), 0) : null, ot_off: known ? es.reduce((a, e) => a + (e.ot_off || 0), 0) : null }
}
const otText = (x) => (x.ot === null || x.ot === undefined ? '—' : x.ot + x.ot_off ? `${dur(x.ot)}${x.ot_off ? ` · إجازة ${dur(x.ot_off)}` : ''}` : '—')

function Totals({ rows }) {
  const sum = (k) => rows.reduce((a, r) => a + (r[k] || 0), 0)
  const work = sum('work'); const present = sum('present')
  const act = rows.filter((r) => r.activity !== null && r.activity !== undefined)
  const actAvg = act.length ? Math.round(act.reduce((a, r) => a + r.activity * r.work, 0) / Math.max(1, act.reduce((a, r) => a + r.work, 0))) : null
  const high = rows.reduce((a, r) => a + (r.alerts?.high || 0), 0)
  const hasAlerts = rows.some((r) => r.alerts)
  const prodSum = rows.reduce((a, r) => a + (r.kinds?.productive || 0), 0)
  const prodAll = rows.reduce((a, r) => a + kindSum(r.kinds), 0)
  return (
    <div className="stats">
      <Stat label="وقت الشغل" value={dur(work)} tone="ok" />
      <Stat label="متوسط اليوم" value={dur(present ? work / present : 0)} />
      <Stat label="نسبة النشاط" value={pct(actAvg)} />
      {prodAll > 0 && <Stat label="وقت منتج" value={pct(Math.round((100 * prodSum) / prodAll))} tone="ok" />}
      <Stat label="أيام غياب" value={sum('absent')} tone={sum('absent') ? 'bad' : undefined} />
      <Stat label="أيام تأخير" value={sum('late_days')} tone={sum('late_days') ? 'warn' : undefined} />
      <Stat label="حركة مشبوهة" value={dur(sum('suspicious'))} tone={sum('suspicious') ? 'bad' : undefined} />
      {sum('ot') + sum('ot_off') > 0 && <Stat label="إضافي · أيام إجازة" value={`${dur(sum('ot'))} · ${dur(sum('ot_off'))}`} />}
      {sum('break') + sum('away') > 0 && <Stat label="استراحة · شغل بعيد" value={`${dur(sum('break'))} · ${dur(sum('away'))}`} />}
      {hasAlerts && <Stat label="تنبيهات مهمة" value={high} tone={high ? 'bad' : undefined} onClick={() => go('monitor/alerts')} />}
    </div>
  )
}

/** one bar per day: work / away / break / idle / suspicious stacked, in hours; days off are faded */
function DayChart({ days, perPerson = 1 }) {
  const [hover, setHover] = useState(null)
  const max = Math.max(60, ...days.map((d) => d.work + d.idle + d.suspicious + (d.break || 0) + (d.away || 0)))
  const top = Math.ceil(max / 60)
  const ticks = []
  for (let h = 0; h <= top; h += Math.max(1, Math.ceil(top / 5))) ticks.push(h)
  return (
    <div className="mon-chart">
      <div className="mon-chart-plot">
        <div className="mon-chart-grid">{ticks.map((h) => <span key={h} style={{ bottom: `${(h * 60 / (top * 60)) * 100}%` }}><i>{h}س</i></span>)}</div>
        <div className="mon-chart-bars">
          {days.map((d) => {
            const seg = (v) => `${(v / (top * 60)) * 100}%`
            return (
              <div key={d.day} className={`mon-chart-col ${d.work_day ? '' : 'off'} ${hover === d ? 'on' : ''}`} onMouseEnter={() => setHover(d)} onMouseLeave={() => setHover(null)}>
                <div className="mon-chart-stack">
                  {d.suspicious > 0 && <span className="mon-suspicious" style={{ height: seg(d.suspicious) }} />}
                  {d.idle > 0 && <span className="mon-idle" style={{ height: seg(d.idle) }} />}
                  {d.break > 0 && <span className="mon-break" style={{ height: seg(d.break) }} />}
                  {d.away > 0 && <span className="mon-away" style={{ height: seg(d.away) }} />}
                  {d.work > 0 && <span className="mon-active" style={{ height: seg(d.work) }} />}
                </div>
                <span className="mon-chart-x">{days.length > 10 ? Number(d.day.slice(8)) : dayShortLabel(d.day)}</span>
              </div>
            )
          })}
        </div>
      </div>
      <div className="mon-tl-foot">
        <span className="mon-legend">
          <span><i className="mon-dot mon-active" />شغل</span><span><i className="mon-dot mon-idle" />خامل</span><span><i className="mon-dot mon-suspicious" />مشبوه</span>
          {days.some((d) => d.break || d.away) && <><span><i className="mon-dot mon-break" />استراحة</span><span><i className="mon-dot mon-away" />شغل بعيد عن الجهاز</span></>}
          {perPerson > 1 && <span className="muted">مجموع {perPerson} موظف</span>}
        </span>
        <span className="mon-tl-hover" aria-live="polite">
          {hover ? <><b>{dayLabel(hover.day)}</b> · شغل {dur(hover.work)} · خامل {dur(hover.idle)}{hover.suspicious ? ` · مشبوه ${dur(hover.suspicious)}` : ''}
            {hover.break ? ` · استراحة ${dur(hover.break)}` : ''}{hover.away ? ` · بعيد عن الجهاز ${dur(hover.away)}` : ''}
            {hover.present !== undefined ? ` · حضر ${hover.present}` : ''}{hover.absent ? ` · غاب ${hover.absent}` : ''}{hover.work_day ? '' : ' · إجازة'}</>
            : <span className="muted">مرّر على أي يوم</span>}
        </span>
      </div>
    </div>
  )
}

/** share of active minutes in productive programs / sites (database 0101 / 0102) */
const kindSum = (k) => (k ? k.productive + k.unproductive + k.neutral : 0)
const prodPct = (x) => (kindSum(x.kinds) ? Math.round((100 * x.kinds.productive) / kindSum(x.kinds)) : null)

const SORTS = {
  productive: (a, b) => (prodPct(b) ?? -1) - (prodPct(a) ?? -1),
  name: (a, b) => a.name.localeCompare(b.name, 'ar'),
  work: (a, b) => b.work - a.work,
  activity: (a, b) => (b.activity ?? -1) - (a.activity ?? -1),
  absent: (a, b) => b.absent - a.absent || b.late_days - a.late_days,
  suspicious: (a, b) => b.suspicious - a.suspicious,
  output: (a, b) => (perHour(b) ?? -1) - (perHour(a) ?? -1) || done(b) - done(a),
}

/** what they finished in the team in the same days (database 0083): delivered items + general tasks done */
const done = (x) => (x.output ? (x.output.submitted || 0) + (x.output.tasks_done || 0) : 0)
const perHour = (x) => (x.output && x.work >= 30 ? Math.round((done(x) / (x.work / 60)) * 10) / 10 : null)
function Output({ x }) {
  if (!x.output) return '—'
  const o = x.output
  const tip = `سلّم ${o.submitted} بند · اتأكد ${o.confirmed} · رجعله ${o.returned} · ${o.tasks_done} مهمة خلصت`
  return (
    <span className="nowrap" title={tip}>
      <b>{done(x)}</b>
      {o.returned ? <span className="badge badge-warn" title="بنود رجعتله">↩ {o.returned}</span> : null}
      {perHour(x) !== null && <span className="muted small"> · {perHour(x)}/ساعة</span>}
    </span>
  )
}

function TeamReport({ r, from, to, group, onEmployee }) {
  const [sort, setSort] = useState('work')
  const ex = useExport()
  const rows = useMemo(() => [...r.employees].sort(SORTS[sort]), [r.employees, sort])
  const hasAlerts = rows.some((x) => x.alerts)
  function exportAs(format) {
    ex.run(format, {
      fileName: `monitor-report-${from}-${to}`, title: 'تقرير متابعة الأجهزة', rows, filters: [['من', from], ['إلى', to], ['عدد الموظفين', rows.length]],
      columns: [['الموظف', (x) => t(x.name)], ['القسم', (x) => t(x.group)], ['أيام الشغل', (x) => n(x.work_days)], ['حضر', (x) => n(x.present)],
        ['غاب', (x) => n(x.absent)], ['إجازة', (x) => n(x.off_days || 0)], ['أيام تأخير', (x) => n(x.late_days)], ['دقايق التأخير', (x) => n(x.late_minutes)],
        ['ساعات الشغل', (x) => n(hours(x.work))], ['متوسط اليوم (ساعة)', (x) => n(hours(x.avg_day))], ['متوسط البداية', (x) => t(x.avg_start)],
        ['متوسط النهاية', (x) => t(x.avg_end)], ['النشاط %', (x) => n(x.activity)],
        ['وقت منتج %', (x) => n(prodPct(x))], ['غير منتج (ساعة)', (x) => n(x.kinds ? hours(x.kinds.unproductive) : null)], ['خامل (ساعة)', (x) => n(hours(x.idle))],
        ['مقفول (ساعة)', (x) => n(hours(x.locked))], ['مشبوه (دقيقة)', (x) => n(x.suspicious)],
        ['استراحة (دقيقة)', (x) => n(x.break)], ['شغل بعيد عن الجهاز (دقيقة)', (x) => n(x.away)],
        ['إضافي (ساعة)', (x) => n(x.ot === null ? null : hours(x.ot))], ['شغل في أيام الإجازة (ساعة)', (x) => n(x.ot_off === null ? null : hours(x.ot_off))],
        ['بنود سلّمها', (x) => n(x.output?.submitted)], ['بنود اتأكدت', (x) => n(x.output?.confirmed)], ['بنود رجعتله', (x) => n(x.output?.returned)],
        ['مهام خلصت', (x) => n(x.output?.tasks_done)], ['إنجاز لكل ساعة شغل', (x) => n(perHour(x))],
        ...(hasAlerts ? [['تنبيهات مهمة', (x) => n(x.alerts?.high)], ['تنبيهات متوسطة', (x) => n(x.alerts?.medium)]] : []),
        ['أكتر برنامج', (x) => t(x.apps?.[0]?.app)]],
    })
  }
  return (
    <>
      <Totals rows={rows} />
      <div className="card">
        <h2>كل يوم (الفريق كله)</h2>
        <DayChart days={r.days} perPerson={rows.length} />
      </div>
      <div className="card">
        <h2>آخر 8 أسابيع {group ? '(القسم ده)' : '(الفريق كله)'}</h2>
        <WeekTrend team group={group} />
      </div>
      <div className="card">
        <h2>إمتى الشغل بيحصل</h2>
        <HoursHeat from={from} to={to} group={group} people={rows.length} />
      </div>
      {r.groups.length > 1 && (
        <div className="card">
          <h2>الأقسام</h2>
          <table className="table table-compact">
            <thead><tr><th>القسم</th><th>موظفين</th><th>وقت الشغل</th><th>متوسط الموظف</th><th>النشاط</th><th>منتج</th><th>غياب</th><th>تأخير</th><th>مشبوه</th><th>إضافي</th></tr></thead>
            <tbody>
              {r.groups.map((g) => ({ ...g, ...groupExtra(rows, g) })).map((g) => (
                <tr key={g.group_id || 0}>
                  <td className="strong">{g.group || 'من غير قسم'}</td><td>{g.employees}</td><td>{dur(g.work)}</td>
                  <td>{dur(g.employees ? g.work / g.employees : 0)}</td><td>{pct(g.activity)}</td><td>{pct(g.prod)}</td>
                  <td>{g.absent || 0}</td><td>{g.late_days || 0}</td><td>{g.suspicious ? <span className="badge badge-bad">{dur(g.suspicious)}</span> : '—'}</td>
                  <td className="nowrap mon-ot">{otText(g)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      <div className="toolbar mon-report-bar">
        <span className="chips">
          {[['work', 'الأكتر شغل'], ['output', 'الإنجاز'], ['activity', 'النشاط'], ['productive', 'الوقت المنتج'], ['absent', 'الغياب والتأخير'], ['suspicious', 'المشبوه'], ['name', 'الاسم']].map(([k, l]) => (
            <button key={k} className={sort === k ? 'chip active' : 'chip'} onClick={() => setSort(k)}>{l}</button>
          ))}
        </span>
        <span className="mon-report-actions">
          <ExportButtons onExport={exportAs} busy={ex.busy} />
          <button className="btn btn-sm" onClick={() => window.print()}>طباعة / PDF</button>
        </span>
      </div>
      {ex.error && <ErrorBox error={ex.error} />}
      <div className="table-wrap">
        <table className="table mon-report-table">
          <thead>
            <tr><th>الموظف</th><th>حضر</th><th>غاب</th><th>تأخير</th><th>وقت الشغل</th><th>متوسط اليوم</th><th>بيبدأ</th><th>بيخلّص</th><th>النشاط</th><th title="من وقت الشغل الفعلي، على برامج ومواقع متصنفة منتجة">منتج</th><th>خامل</th><th>مشبوه</th><th>استراحة · بعيد</th><th title="شغل فعلي على الجهاز برة المواعيد · وفي أيام الإجازة">إضافي</th><th title="البنود اللي سلّمها في أقسام الفريق والمهام اللي خلصها في نفس الأيام">الإنجاز</th>{hasAlerts && <th>تنبيهات</th>}<th>أكتر برنامج</th></tr>
          </thead>
          <tbody>
            {rows.map((x) => (
              <tr key={x.id} className="row-link" onClick={() => onEmployee(x.id)}>
                <td><b>{x.name}</b><div className="muted small">{x.group || ''}</div></td>
                <td>{x.present} / {x.work_days}{x.off_days ? <div className="muted small">إجازة {x.off_days}</div> : null}</td>
                <td>{x.absent ? <span className="badge badge-bad">{x.absent}</span> : 0}</td>
                <td>{x.late_days ? <span className="badge badge-warn">{x.late_days} · {dur(x.late_minutes)}</span> : 0}</td>
                <td className="strong">{dur(x.work)}</td>
                <td>{x.avg_day !== null ? dur(x.avg_day) : '—'}</td>
                <td className="mono">{x.avg_start || '—'}</td>
                <td className="mono">{x.avg_end || '—'}</td>
                <td><Meter v={x.activity} /></td>
                <td title={x.kinds ? `منتج ${dur(x.kinds.productive)} · غير منتج ${dur(x.kinds.unproductive)} · محايد ${dur(x.kinds.neutral)}` : undefined}><Meter v={prodPct(x)} /></td>
                <td>{dur(x.idle)}</td>
                <td>{x.suspicious ? <span className="badge badge-bad">{dur(x.suspicious)}</span> : '—'}</td>
                <td><BreakAway x={x} /></td>
                <td className="nowrap mon-ot">{otText(x)}</td>
                <td><Output x={x} /></td>
                {hasAlerts && <td>{x.alerts?.high ? <span className="badge badge-bad">{x.alerts.high} مهم</span> : null} {x.alerts?.medium ? <span className="badge badge-warn">{x.alerts.medium}</span> : null}{!x.alerts?.high && !x.alerts?.medium ? '—' : null}</td>}
                <td className="mono small">{x.apps?.[0]?.app || '—'}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </>
  )
}

/** break and «away» minutes (database 0080) in one cell */
function BreakAway({ x }) {
  if (!x.break && !x.away) return '—'
  return <span className="nowrap">{dur(x.break || 0)}{x.away ? <span className="muted"> · {dur(x.away)}</span> : null}</span>
}

function Meter({ v }) {
  if (v === null || v === undefined) return '—'
  const tone = v >= 70 ? 'ok' : v >= 45 ? 'warn' : 'bad'
  return <span className="mon-meter"><span className="mon-meter-track"><span className={`mon-meter-bar mon-meter-${tone}`} style={{ width: `${Math.min(100, v)}%` }} /></span><b>{v}%</b></span>
}

const kSum = (k) => (k ? k.productive + k.unproductive + k.neutral : 0)
const prodOf = (w) => (kSum(w.kinds) ? Math.round((100 * w.kinds.productive) / kSum(w.kinds)) : null)
const weekLabel = (d) => `${Number(d.slice(8))}/${Number(d.slice(5, 7))}`

/** the last 8 weeks (database 0109): PC work split by category, with activity and productive share on hover */
function WeekTrend({ employeeId, group, team = false }) {
  const { data, error } = useLoad(() => (team ? monitor.teamTrend(group || null, 8) : monitor.trend(employeeId, 8)), [employeeId, group, team])
  const [hover, setHover] = useState(null)
  if (error) return <ErrorBox error={error} />
  if (!data) return <Loading />
  const max = Math.max(60, ...data.map((w) => Math.max(w.work, kSum(w.kinds))))
  const top = Math.ceil(max / 60)
  const ticks = []
  for (let h = 0; h <= top; h += Math.max(1, Math.ceil(top / 4))) ticks.push(h)
  const seg = (v) => `${(v / (top * 60)) * 100}%`
  // the last full week against the one before it
  const [a, b] = [data[data.length - 3], data[data.length - 2]]
  const diff = a && b && (a.work || b.work) ? { h: Math.round((b.work - a.work) / 6) / 10, p: prodOf(a) !== null && prodOf(b) !== null ? prodOf(b) - prodOf(a) : null } : null
  const sign = (v) => (v > 0 ? `+${v}` : `${v}`)
  return (
    <div className="mon-chart mon-trend">
      <div className="mon-chart-plot">
        <div className="mon-chart-grid">{ticks.map((h) => <span key={h} style={{ bottom: `${(h / top) * 100}%` }}><i>{h}س</i></span>)}</div>
        <div className="mon-chart-bars">
          {data.map((w, i) => (
            <div key={w.week} className={`mon-chart-col ${i === data.length - 1 ? 'mon-trend-now' : ''} ${hover === w ? 'on' : ''}`} onMouseEnter={() => setHover(w)} onMouseLeave={() => setHover(null)}>
              <div className="mon-chart-stack">
                {w.kinds.unproductive > 0 && <span className="k-unproductive" style={{ height: seg(w.kinds.unproductive), background: 'var(--k)' }} />}
                {w.kinds.neutral > 0 && <span className="k-neutral" style={{ height: seg(w.kinds.neutral), background: 'var(--k)' }} />}
                {w.kinds.productive > 0 && <span className="k-productive" style={{ height: seg(w.kinds.productive), background: 'var(--k)' }} />}
              </div>
              <span className="mon-chart-x">{weekLabel(w.week)}</span>
            </div>
          ))}
        </div>
      </div>
      <div className="mon-tl-foot">
        <span className="mon-legend">
          <span><i className="mon-dot mon-tl-kind k-productive" />منتج</span><span><i className="mon-dot mon-tl-kind k-neutral" />محايد</span><span><i className="mon-dot mon-tl-kind k-unproductive" />غير منتج</span>
          <span className="muted">آخر عمود = الأسبوع ده لحد دلوقتي</span>
        </span>
        <span className="mon-tl-hover" aria-live="polite">
          {hover ? <><b>أسبوع {weekLabel(hover.week)}</b>{team ? ` · ${hover.people} موظف` : ''} · شغل {dur(hover.work)}{team && hover.people ? ` (${dur(hover.work / hover.people)} للفرد)` : ''} · حضر {hover.present} من {hover.work_days}{hover.absent ? ` · غاب ${hover.absent}` : ''}{hover.late_days ? ` · اتأخر ${hover.late_days}` : ''} · نشاط {pct(hover.activity)} · منتج {pct(prodOf(hover))}</>
            : diff ? <span className="mon-trend-diff">الأسبوع اللي فات مقارنة باللي قبله: ساعات الشغل <b><bdi dir="ltr">{sign(diff.h)}</bdi></b>{diff.p !== null && <> · الوقت المنتج <b><bdi dir="ltr">{sign(diff.p)}</bdi></b> نقطة</>}</span>
            : <span className="muted">مرّر على أي أسبوع</span>}
        </span>
      </div>
    </div>
  )
}

const DOW = [[6, 'السبت'], [0, 'الأحد'], [1, 'الاتنين'], [2, 'التلات'], [3, 'الأربع'], [4, 'الخميس'], [5, 'الجمعة']]
/** when the work happens (0117): weekday × hour, the average minutes of real work per day in that hour */
function HoursHeat({ from, to, group = null, employeeId = null, people = 1 }) {
  const { data } = useLoad(() => monitor.hours(from, to, group || null, employeeId), [from, to, group, employeeId])
  if (!data) return <Loading />
  if (!data.length) return <Empty>مفيش نشاط في الفترة دي.</Empty>
  const at = new Map(data.map((x) => [`${x.dow}-${x.hour}`, x]))
  const avg = (x) => (x && x.days ? x.active / x.days : 0)
  const max = Math.max(1, ...data.map(avg))
  const hs = data.map((x) => x.hour)
  const h0 = Math.min(8, ...hs); const h1 = Math.max(18, ...hs)
  const hours = Array.from({ length: h1 - h0 + 1 }, (_, i) => h0 + i)
  const days = DOW.filter(([d]) => d !== 5 || data.some((x) => x.dow === 5))
  return (
    <div className="mon-heat-wrap">
      <table className="mon-heat">
        <thead><tr><th />{hours.map((h) => <th key={h}>{h}</th>)}</tr></thead>
        <tbody>
          {days.map(([d, name]) => (
            <tr key={d}>
              <th>{name}</th>
              {hours.map((h) => {
                const x = at.get(`${d}-${h}`); const v = avg(x)
                return <td key={h} style={{ '--a': v / max }} title={x ? `${name} ${h}:00 — متوسط ${Math.round(v)} دقيقة شغل فعلي${people > 1 ? ' (الفريق كله)' : ''}، والجهاز شغّال ${Math.round(x.online / x.days)} دقيقة` : `${name} ${h}:00 — مفيش`} />
              })}
            </tr>
          ))}
        </tbody>
      </table>
      <p className="muted small">كل خانة = متوسط دقايق الشغل الفعلي (إيد على الماوس أو الكيبورد) في الساعة دي{people > 1 ? ' للفريق كله' : ''}. الأغمق = شغل أكتر.</p>
    </div>
  )
}

/** the employee against everyone the viewer follows, same range: the team average and his place */
function VsTeam({ e, from, to }) {
  const { data } = useLoad(() => monitor.report(from, to, null, null), [from, to])
  if (!data) return null
  const people = data.employees.filter((x) => x.present > 0)
  if (people.length < 2 || !people.some((x) => x.id === e.id)) return null
  const prodP = (x) => (kindSum(x.kinds) ? Math.round((100 * x.kinds.productive) / kindSum(x.kinds)) : null)
  const rows = [
    ['متوسط اليوم على الجهاز', (x) => x.avg_day, dur, true],
    ['نسبة النشاط', (x) => x.activity, pct, true],
    ['وقت منتج', prodP, pct, true],
    ['أيام تأخير', (x) => x.late_days, (v) => (v === null ? '—' : Math.round(v * 10) / 10), false],
    ['أيام غياب', (x) => x.absent, (v) => (v === null ? '—' : Math.round(v * 10) / 10), false],
  ]
  return (
    <div className="card">
      <h2>مقارنة بالفريق <span className="muted small">({people.length} موظف حضروا في نفس الفترة)</span></h2>
      <table className="table table-compact mon-vs">
        <thead><tr><th /><th>{e.name}</th><th>متوسط الفريق</th><th>ترتيبه</th></tr></thead>
        <tbody>
          {rows.map(([label, get, fmt, higher]) => {
            const vals = people.map(get).filter((v) => v !== null && v !== undefined)
            const mine = get(e)
            if (!vals.length || mine === null || mine === undefined) return null
            const avg = vals.reduce((a, b) => a + b, 0) / vals.length
            const rank = 1 + vals.filter((v) => (higher ? v > mine : v < mine)).length
            const better = higher ? mine >= avg : mine <= avg
            return (
              <tr key={label}>
                <td>{label}</td>
                <td className={`strong ${fmt(mine) === fmt(higher ? Math.round(avg) : avg) ? '' : better ? 'mon-vs-good' : 'mon-vs-bad'}`}>{fmt(mine)}</td>
                <td className="muted">{fmt(higher ? Math.round(avg) : avg)}</td>
                <td>{rank} من {vals.length}</td>
              </tr>
            )
          })}
        </tbody>
      </table>
    </div>
  )
}

function EmployeeReport({ r, from, to, onBack }) {
  const e = r.employees[0]
  const ex = useExport()
  const notes = useLoad(() => monitor.dayNotes(e.id, from, to), [e.id, from, to])
  const notesBy = useMemo(() => {
    const m = {}
    for (const x of notes.data || []) m[x.day] = [...(m[x.day] || []), x]
    return m
  }, [notes.data])
  const noteText = (d) => (notesBy[d.day] || []).map((x) => `${x.body} (${x.by || ''})`).join(' | ')
  const STATUS = (d) => (d.absent ? ['غياب', 'bad'] : !d.work_day ? [d.off || 'إجازة', 'muted'] : !d.first ? ['—', 'muted'] : d.late > 15 ? [`متأخر ${dur(d.late)}`, 'warn'] : ['حاضر', 'ok'])
  function exportAs(format) {
    ex.run(format, {
      fileName: `monitor-${e.name}-${from}-${to}`, title: `تقرير ${e.name}`, rows: r.detail, filters: [['الموظف', e.name], ['من', from], ['إلى', to]],
      columns: [['اليوم', (x) => t(x.day)], ['الحالة', (x) => t(STATUS(x)[0])], ['أول نشاط', (x) => t(x.first ? clock(x.first) : null)],
        ['آخر نشاط', (x) => t(x.last ? clock(x.last) : null)], ['دقايق الشغل', (x) => n(x.work)], ['النشاط %', (x) => n(x.activity)],
        ['خامل (دقيقة)', (x) => n(x.idle)], ['مقفول (دقيقة)', (x) => n(x.locked)], ['مشبوه (دقيقة)', (x) => n(x.suspicious)],
        ['استراحة (دقيقة)', (x) => n(x.break)], ['شغل بعيد عن الجهاز (دقيقة)', (x) => n(x.away)],
        ['بنود سلّمها', (x) => n(x.output?.submitted)], ['بنود اتأكدت', (x) => n(x.output?.confirmed)], ['بنود رجعتله', (x) => n(x.output?.returned)],
        ['مهام خلصت', (x) => n(x.output?.tasks_done)], ['إنجاز لكل ساعة شغل', (x) => n(perHour(x))],
        ['تأخير (دقيقة)', (x) => n(x.late)], ['إضافي (دقيقة)', (x) => n(x.ot)], ['شغل في يوم إجازة (دقيقة)', (x) => n(x.ot_off)], ['تنبيهات', (x) => n(x.alerts)], ['ملاحظات', (x) => t(noteText(x) || null)]],
    })
  }
  return (
    <>
      <div className="row-gap mon-report-back">
        <button className="btn btn-sm" onClick={onBack}>→ كل الموظفين</button>
        <b className="mon-day-name">{e.name}</b><span className="muted">{e.group || ''}</span>
        <span className="mon-report-actions">
          <ExportButtons onExport={exportAs} busy={ex.busy} />
          <button className="btn btn-sm" onClick={() => window.print()}>طباعة / PDF</button>
        </span>
      </div>
      <Totals rows={[e]} />
      <VsTeam e={e} from={from} to={to} />
      <div className="card">
        <h2>آخر 8 أسابيع</h2>
        <WeekTrend employeeId={e.id} />
      </div>
      <div className="card">
        <h2>إمتى بيشتغل</h2>
        <HoursHeat from={from} to={to} employeeId={e.id} />
      </div>
      <div className="grid-2 mon-report-grid">
        <div className="card">
          <h2>كل يوم</h2>
          <DayChart days={r.detail} />
        </div>
        <div className="card">
          <h2>أكتر البرامج</h2>
          {!e.apps.length ? <Empty>مفيش.</Empty> : (
            <table className="table table-compact"><tbody>
              {e.apps.map((a) => <tr key={a.app}><td className="mono">{a.app}</td><td>{dur(a.minutes)}</td><td>{pct(Math.round((100 * a.minutes) / Math.max(1, e.work)))}</td></tr>)}
            </tbody></table>
          )}
          <p className="muted small">بيبدأ في المتوسط <b className="mono">{e.avg_start || '—'}</b> وبيخلّص <b className="mono">{e.avg_end || '—'}</b>.</p>
        </div>
      </div>
      {ex.error && <ErrorBox error={ex.error} />}
      <div className="table-wrap">
        <table className="table table-compact">
          <thead><tr><th>اليوم</th><th>الحالة</th><th>أول نشاط</th><th>آخر نشاط</th><th>وقت الشغل</th><th>النشاط</th><th>خامل</th><th>مقفول</th><th>مشبوه</th><th>استراحة · بعيد</th><th>إضافي</th>{e.alerts && <th>تنبيهات</th>}<th>ملاحظات</th></tr></thead>
          <tbody>
            {r.detail.map((d) => {
              const [label, tone] = STATUS(d)
              return (
                <tr key={d.day} className={`row-link ${d.work_day ? '' : 'dim'}`} onClick={() => go(`monitor/day/${e.id}?d=${d.day}`)}>
                  <td>{dayShortLabel(d.day)}</td>
                  <td><span className={`badge badge-${tone}`}>{label}</span></td>
                  <td className="mono">{clock(d.first)}</td><td className="mono">{clock(d.last)}</td>
                  <td className="strong">{d.first ? dur(d.work) : '—'}</td>
                  <td>{pct(d.activity)}</td><td>{d.first ? dur(d.idle) : '—'}</td><td>{d.first ? dur(d.locked) : '—'}</td>
                  <td>{d.suspicious ? <span className="badge badge-bad">{dur(d.suspicious)}</span> : '—'}</td>
                  <td><BreakAway x={d} /></td>
                  <td className="nowrap mon-ot">{otText(d)}</td>
                  {e.alerts && <td>{d.alerts ? <span className="badge badge-bad">{d.alerts}</span> : '—'}</td>}
                  <td className="mon-note-cell" title={noteText(d)}>{notesBy[d.day] ? <span className="badge badge-muted">📝 {notesBy[d.day].length}</span> : ''}</td>
                </tr>
              )
            })}
          </tbody>
        </table>
      </div>
    </>
  )
}
