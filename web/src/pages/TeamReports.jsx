import { useMemo, useState } from 'react'
import { teamTasksBetween, teamActivityRange, setTeamCapacity } from '@api'
import { useLoad, Loading, ErrorBox, Empty, Stat } from '../ui.jsx'
import { dateTime, errorText, count, pct } from '../lib/format.js'
import { download, t as txt, n as num, d as dt } from '../lib/exporter.js'
import { deadlineOf, isLate, isOpen, duration, eventText } from '../lib/team.js'
import { useKept } from '../lib/kept.js'

const DAY = 864e5
const ymd = (ms) => { const d = new Date(ms); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}` }
const startOfDay = (ms) => { const d = new Date(ms); d.setHours(0, 0, 0, 0); return d.getTime() }
const PRESETS = [
  ['today', 'النهارده', () => [startOfDay(Date.now()), Date.now()]],
  ['yesterday', 'امبارح', () => [startOfDay(Date.now()) - DAY, startOfDay(Date.now()) - 1]],
  ['7', 'آخر 7 أيام', () => [startOfDay(Date.now()) - 6 * DAY, Date.now()]],
  ['30', 'آخر 30 يوم', () => [startOfDay(Date.now()) - 29 * DAY, Date.now()]],
  ['month', 'الشهر ده', () => { const d = new Date(); return [new Date(d.getFullYear(), d.getMonth(), 1).getTime(), Date.now()] }],
  ['lastmonth', 'الشهر اللي فات', () => { const d = new Date(); return [new Date(d.getFullYear(), d.getMonth() - 1, 1).getTime(), new Date(d.getFullYear(), d.getMonth(), 1).getTime() - 1] }],
]
const startMs = (t) => Date.parse(t.send_at || t.created_at)
const doneIn = (t, a, b) => t.status === 'done' && t.done_at && Date.parse(t.done_at) >= a && Date.parse(t.done_at) <= b
const onTime = (t) => Date.parse(t.done_at) <= deadlineOf(t)
const workMs = (t) => Math.max(0, Date.parse(t.done_at) - startMs(t) - Number(t.held_ms || 0))

function metrics(tasks, a, b) {
  const done = tasks.filter((t) => doneIn(t, a, b))
  const ok = done.filter(onTime).length
  return {
    done: done.length, sent: tasks.filter((t) => startMs(t) >= a && startMs(t) <= b).length,
    items: done.reduce((s, t) => s + t.items.length, 0), onTime: done.length ? (ok / done.length) * 100 : null, late: done.length - ok,
    avg: done.length ? done.reduce((s, t) => s + workMs(t), 0) / done.length : null,
    rework: done.length ? (done.filter((t) => t.returned_count > 0).length / done.length) * 100 : null,
    quality: (() => { const q = done.filter((t) => t.quality); return q.length ? q.reduce((s, t) => s + t.quality, 0) / q.length : null })(),
    rated: done.filter((t) => t.quality).length,
  }
}

// ================================================================ التقارير
export function TeamReports({ openTasks, ctx }) {
  const [preset, setPreset] = useState('7')
  const [range, setRange] = useKept('TeamReports.range', PRESETS[2][2]())
  const [cmp, setCmp] = useState(true)
  const [a, b] = range
  const span = b - a + 1
  const data = useLoad(() => teamTasksBetween(new Date(cmp ? a - span : a).toISOString(), new Date(b).toISOString()), [a, b, cmp])
  const [ex, setEx] = useState({ busy: '', error: null })
  const tasks = useMemo(() => data.data || [], [data.data])
  const cur = metrics(tasks, a, b)
  const prev = cmp ? metrics(tasks, a - span, a - 1) : null
  const workers = ctx.members.filter((m) => m.can_work)
  const people = workers.map((m) => {
    const mine = tasks.filter((t) => t.to_user === m.id)
    return { m, ...metrics(mine, a, b), openNow: openTasks.filter((t) => t.to_user === m.id && isOpen(t)).length }
  })
  const types = [...new Set(tasks.filter((t) => doneIn(t, a, b)).map((t) => t.type))]
    .map((type) => ({ type, ...metrics(tasks.filter((t) => t.type === type), a, b) })).sort((x, y) => y.done - x.done)
  const holds = new Map(); const returns = []
  for (const t of tasks) for (const e of t.events) {
    const at = Date.parse(e.created_at)
    if (at < a || at > b) continue
    if (e.kind === 'hold') holds.set(e.body || 'سبب تاني', (holds.get(e.body || 'سبب تاني') || 0) + 1)
    if (e.kind === 'return') returns.push({ t, e })
  }
  const heldTotal = tasks.filter((t) => doneIn(t, a, b)).reduce((s, t) => s + Number(t.held_ms || 0), 0)

  function choose(k) { setPreset(k); setRange(PRESETS.find(([p]) => p === k)[2]()) }
  function custom(which, v) {
    if (!v) return
    const ms = Date.parse(`${v}T${which === 'from' ? '00:00:00' : '23:59:59'}`)
    setPreset(''); setRange(which === 'from' ? [ms, Math.max(ms, b)] : [Math.min(a, ms), ms])
  }
  async function exportAs(what) {
    setEx({ busy: what, error: null })
    const filters = [['الفترة', `${ymd(a)} ← ${ymd(b)}`]]
    try {
      if (what === 'people') {
        await download('xlsx', { fileName: 'team-performance', title: 'أداء الفريق', filters, rows: people,
          columns: [['الموظف', (r) => txt(r.m.name)], ['مهام خلصت', (r) => num(r.done)], ['منتجات', (r) => num(r.items)], ['في الميعاد %', (r) => (r.onTime === null ? null : Math.round(r.onTime))],
            ['خلصت متأخر', (r) => num(r.late)], ['متوسط وقت التنفيذ (ساعة)', (r) => (r.avg === null ? null : Math.round(r.avg / 36e5 * 10) / 10)],
            ['إعادة العمل %', (r) => (r.rework === null ? null : Math.round(r.rework))], ['متوسط الجودة', (r) => (r.quality === null ? null : Math.round(r.quality * 10) / 10)], ['اتبعتله', (r) => num(r.sent)], ['مفتوحة دلوقتي', (r) => num(r.openNow)]] })
      } else {
        await download('xlsx', { fileName: 'team-done-tasks', title: 'المهام اللي خلصت', filters, rows: tasks.filter((t) => doneIn(t, a, b)),
          columns: [['رقم', (t) => num(t.id)], ['المطلوب', (t) => txt(t.type)], ['من', (t) => txt(ctx.name(t.from_user))], ['لـ', (t) => txt(ctx.name(t.to_user))],
            ['اتبعتت', (t) => dt(t.send_at || t.created_at)], ['خلصت', (t) => dt(t.done_at)], ['المهلة', (t) => dt(deadlineOf(t))],
            ['في الميعاد', (t) => txt(onTime(t) ? 'أيوه' : 'لأ')], ['وقت التنفيذ (ساعة)', (t) => Math.round(workMs(t) / 36e5 * 10) / 10],
            ['رجعت للتعديل', (t) => num(t.returned_count)], ['الجودة', (t) => num(t.quality)], ['منتجات', (t) => num(t.items.length)], ['SKUs', (t) => txt(t.items.map((i) => i.sku).join(' '))]] })
      }
      setEx({ busy: '', error: null })
    } catch (e) { setEx({ busy: '', error: e }) }
  }

  return (
    <>
      <Capacity openTasks={openTasks} ctx={ctx} />
      <section className="card">
        <div className="section-head">
          <h2>تقرير الأداء والجودة</h2>
          <div className="row-gap">
            <button type="button" className="btn btn-sm" disabled={!!ex.busy || !cur.done} onClick={() => exportAs('people')}>{ex.busy === 'people' ? 'جاري التجهيز…' : '⇩ أداء كل موظف'}</button>
            <button type="button" className="btn btn-sm" disabled={!!ex.busy || !cur.done} onClick={() => exportAs('tasks')}>{ex.busy === 'tasks' ? 'جاري التجهيز…' : '⇩ المهام اللي خلصت'}</button>
            <button type="button" className="btn btn-sm btn-ghost" onClick={data.reload}>تحديث</button>
          </div>
        </div>
        <div className="rep-ctl">
          <div className="chips">
            {PRESETS.map(([k, l]) => <button key={k} type="button" className={preset === k ? 'chip active' : 'chip'} onClick={() => choose(k)}>{l}</button>)}
          </div>
          <div className="row-gap">
            <label className="dt">من <input type="date" value={ymd(a)} onChange={(e) => custom('from', e.target.value)} /></label>
            <label className="dt">لحد <input type="date" value={ymd(b)} onChange={(e) => custom('to', e.target.value)} /></label>
            <label className="inline-check"><input type="checkbox" checked={cmp} onChange={(e) => setCmp(e.target.checked)} /> قارن بالفترة اللي قبلها</label>
          </div>
        </div>
        <ErrorBox error={ex.error} />
        {data.error && <ErrorBox error={data.error} onRetry={data.reload} />}
        {data.loading && !data.data ? <Loading /> : (
          <>
            <div className="stats rep-stats">
              <Kpi label="مهام خلصت" v={cur.done} p={prev?.done} f={count} />
              <Kpi label="منتجات خلصت" v={cur.items} p={prev?.items} f={count} />
              <Kpi label="في الميعاد" v={cur.onTime} p={prev?.onTime} f={(x) => (x === null ? '—' : pct(Math.round(x)))} pts />
              <Kpi label="متوسط وقت التنفيذ" v={cur.avg} p={prev?.avg} f={(x) => (x === null ? '—' : duration(x))} lowerBetter />
              <Kpi label="معدل إعادة العمل" v={cur.rework} p={prev?.rework} f={(x) => (x === null ? '—' : pct(Math.round(x)))} pts lowerBetter />
              <Kpi label="متوسط الجودة (من 5)" v={cur.quality} p={prev?.quality} f={(x) => (x === null ? '—' : x.toFixed(1))} />
              <Kpi label="خلصت متأخر" v={cur.late} p={prev?.late} f={count} lowerBetter tone={cur.late ? 'bad' : undefined} />
              <Kpi label="اتبعتت في الفترة" v={cur.sent} p={prev?.sent} f={count} />
            </div>
            <DailyChart tasks={tasks} a={a} b={b} />
            <h3>أداء كل موظف</h3>
            <div className="table-wrap">
              <table className="table">
                <thead><tr><th>الموظف</th><th>خلص</th><th>منتجات</th><th>في الميعاد</th><th>خلصت متأخر</th><th>متوسط الوقت</th><th>إعادة العمل</th><th>الجودة</th><th>مفتوحة دلوقتي</th></tr></thead>
                <tbody>
                  {people.map((r) => (
                    <tr key={r.m.id}>
                      <td>{r.m.name}</td>
                      <td className="num strong">{r.done}</td>
                      <td className="num">{r.items}</td>
                      <td className="num"><Meter v={r.onTime} /></td>
                      <td className={`num ${r.late ? 'bad-text' : ''}`}>{r.late}</td>
                      <td className="num">{r.avg === null ? '—' : duration(r.avg)}</td>
                      <td className="num">{r.rework === null ? '—' : pct(Math.round(r.rework))}</td>
                      <td className="num">{r.quality === null ? '—' : <span title={`${r.rated} مهمة متقيّمة`}>{r.quality.toFixed(1)} ★</span>}</td>
                      <td className="num">{r.openNow}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
            <div className="grid-3 rep-grid">
              <div>
                <h3>الالتزام بالمواعيد حسب نوع المهمة</h3>
                {types.length === 0 ? <p className="muted small">مفيش مهام خلصت في الفترة دي.</p> : (
                  <table className="table table-compact">
                    <thead><tr><th>النوع</th><th>خلص</th><th>في الميعاد</th><th>متوسط الوقت</th></tr></thead>
                    <tbody>{types.map((r) => (
                      <tr key={r.type}><td>{r.type}</td><td className="num">{r.done}</td><td className="num"><Meter v={r.onTime} /></td><td className="num">{r.avg === null ? '—' : duration(r.avg)}</td></tr>
                    ))}</tbody>
                  </table>
                )}
              </div>
              <div>
                <h3>أسباب الانتظار</h3>
                {holds.size === 0 ? <p className="muted small">مفيش مهام اتحطت في الانتظار في الفترة دي.</p> : (
                  <ul className="reasons">
                    {[...holds.entries()].sort((x, y) => y[1] - x[1]).map(([r, c]) => <li key={r}><span>{r}</span><b>{c}</b></li>)}
                  </ul>
                )}
                {heldTotal > 0 && <p className="muted small">المهام اللي خلصت اتوقفت إجمالي {duration(heldTotal)}.</p>}
              </div>
              <div>
                <h3>إعادة العمل: اللي رجع للتعديل</h3>
                {returns.length === 0 ? <p className="muted small">مفيش مهام رجعت للتعديل في الفترة دي.</p> : (
                  <ul className="reasons">
                    {returns.slice(0, 12).map(({ t, e }) => (
                      <li key={e.id}><span>{t.type} — {ctx.name(t.to_user)}: {e.body}</span><span className="muted small">{dateTime(e.created_at)}</span></li>
                    ))}
                  </ul>
                )}
              </div>
            </div>
            <p className="muted small">«في الميعاد» = خلصت قبل «مطلوبة قبل»، أو قبل المهلة حسب نوع المهمة بساعات الشغل (السبت للخميس من 9 لـ 5). وقت الانتظار مش محسوب.</p>
          </>
        )}
      </section>
    </>
  )
}

function Kpi({ label, v, p, f, pts = false, lowerBetter = false, tone }) {
  let delta = null
  if (p !== undefined && p !== null && v !== null) {
    const diff = v - p
    if (diff !== 0) {
      const good = lowerBetter ? diff < 0 : diff > 0
      const text = pts ? `${diff > 0 ? '+' : ''}${Math.round(diff)} نقطة` : label === 'متوسط وقت التنفيذ' ? `${diff > 0 ? '+' : '−'}${duration(diff)}` : `${diff > 0 ? '+' : ''}${Math.round(diff)}`
      delta = <span className={`kpi-delta ${good ? 'ok-text' : 'bad-text'}`}><bdi dir="ltr">{text}</bdi> عن الفترة اللي قبلها</span>
    } else delta = <span className="kpi-delta muted">زي الفترة اللي قبلها</span>
  }
  return (
    <div className={`stat ${tone ? `stat-${tone}` : ''}`}>
      <span className="stat-value">{f(v)}</span>
      <span className="stat-label">{label}</span>
      {delta}
    </div>
  )
}

function Meter({ v }) {
  if (v === null || v === undefined) return '—'
  const tone = v >= 85 ? 'ok' : v >= 60 ? 'warn' : 'bad'
  return <span className="meter"><span className={`meter-bar m-${tone}`} style={{ width: `${Math.max(4, v)}%` }} /><b>{pct(Math.round(v))}</b></span>
}

// done per day (on time / late, stacked) next to how many were sent that day
function DailyChart({ tasks, a, b }) {
  const [tip, setTip] = useState(null)
  const days = Math.min(400, Math.round((startOfDay(b) - startOfDay(a)) / DAY) + 1)
  const week = days > 62
  const step = week ? 7 * DAY : DAY
  const buckets = []
  for (let s = startOfDay(a); s <= b; s += step) buckets.push({ s, e: Math.min(b, s + step - 1), ok: 0, late: 0, sent: 0 })
  for (const t of tasks) {
    const st = startMs(t); const bi = buckets.find((x) => st >= x.s && st <= x.e); if (bi) bi.sent++
    if (t.status === 'done' && t.done_at) {
      const d = Date.parse(t.done_at); const bd = buckets.find((x) => d >= x.s && d <= x.e)
      if (bd) { if (onTime(t)) bd.ok++; else bd.late++ }
    }
  }
  const max = Math.max(1, ...buckets.map((x) => Math.max(x.ok + x.late, x.sent)))
  const W = 760; const H = 190; const P = { l: 34, r: 8, t: 10, b: 26 }
  const cw = (W - P.l - P.r) / buckets.length; const bw = Math.max(3, Math.min(18, cw / 2 - 3))
  const y = (v) => P.t + (H - P.t - P.b) * (1 - v / max)
  const ticks = [0, Math.ceil(max / 2), max].filter((v, i, arr) => arr.indexOf(v) === i)
  const every = Math.ceil(buckets.length / 12)
  const fmt = new Intl.DateTimeFormat('ar-EG-u-nu-latn', { day: 'numeric', month: 'short' })
  return (
    <div className="rep-chart">
      <div className="lc-legend small">
        <span><i style={{ background: 'var(--ok)' }} />خلص في الميعاد</span>
        <span><i style={{ background: 'var(--bad)' }} />خلص متأخر</span>
        <span><i style={{ background: '#9aa4b1' }} />اتبعت</span>
        <span className="muted">{week ? 'كل أسبوع' : 'كل يوم'}</span>
      </div>
      <svg viewBox={`0 0 ${W} ${H}`} role="img" aria-label="المهام اللي خلصت واللي اتبعتت كل يوم" onMouseLeave={() => setTip(null)}>
        {ticks.map((v) => (
          <g key={v}><line x1={P.l} x2={W - P.r} y1={y(v)} y2={y(v)} stroke="var(--line)" /><text x={P.l - 6} y={y(v) + 4} textAnchor="end" fontSize="10" fill="var(--muted)">{v}</text></g>
        ))}
        {buckets.map((x, i) => {
          const cx = P.l + cw * i + cw / 2
          return (
            <g key={x.s} onMouseEnter={() => setTip({ i, cx })}>
              <rect x={cx - cw / 2} y={P.t} width={cw} height={H - P.t - P.b} fill={tip?.i === i ? 'rgba(0,0,0,.04)' : 'transparent'} />
              {x.sent > 0 && <rect x={cx + 1} y={y(x.sent)} width={bw} height={y(0) - y(x.sent)} rx="2" fill="#9aa4b1" />}
              {x.ok > 0 && <rect x={cx - bw - 1} y={y(x.ok)} width={bw} height={y(0) - y(x.ok)} rx="2" fill="var(--ok)" />}
              {x.late > 0 && <rect x={cx - bw - 1} y={y(x.ok + x.late)} width={bw} height={y(x.ok) - y(x.ok + x.late) - (x.ok ? 2 : 0)} rx="2" fill="var(--bad)" />}
              {i % every === 0 && <text x={cx} y={H - 8} textAnchor="middle" fontSize="10" fill="var(--muted)">{fmt.format(new Date(x.s))}</text>}
            </g>
          )
        })}
      </svg>
      {tip && (() => {
        const x = buckets[tip.i]
        return (
          <div className="lc-tip" style={{ left: `${(tip.cx / W) * 100}%` }}>
            <b>{fmt.format(new Date(x.s))}{week ? ` ← ${fmt.format(new Date(x.e))}` : ''}</b>
            <span>خلص في الميعاد: {x.ok}</span><span>خلص متأخر: {x.late}</span><span>اتبعت: {x.sent}</span>
          </div>
        )
      })()}
    </div>
  )
}

// حِمل الفريق دلوقتي: open tasks vs. what each person can carry
function Capacity({ openTasks, ctx }) {
  const [edit, setEdit] = useState(null)
  const [err, setErr] = useState(null)
  const workers = ctx.members.filter((m) => m.can_work)
  async function save(m, v) {
    setErr(null)
    try { await setTeamCapacity(m.id, Number(v)); setEdit(null); ctx.reload() } catch (e) { setErr(e) }
  }
  return (
    <section className="card">
      <h2>حِمل الفريق دلوقتي</h2>
      <p className="muted small">المهام المفتوحة عند كل واحد مقارنة بطاقته.{ctx.manage ? ' دوس على الطاقة عشان تغيّرها.' : ''}</p>
      {err && <div className="alert alert-bad">{errorText(err)}</div>}
      <div className="cap-grid">
        {workers.map((m) => {
          const open = openTasks.filter((t) => t.to_user === m.id && isOpen(t))
          const r = open.length / m.capacity
          const level = r > 1 ? ['bad', 'مضغوط'] : r >= 0.8 ? ['warn', 'قرب الحد'] : ['ok', 'متاح']
          const late = open.filter(isLate).length
          const items = open.reduce((s, t) => s + t.items.filter((i) => !i.done).length, 0)
          return (
            <div key={m.id} className="cap-card">
              <div className="cap-head"><b>{m.name}</b><span className={`badge badge-${level[0]}`}>{level[1]}</span></div>
              <div className="cap-num">
                <b>{open.length}</b>
                <span className="muted small">من {edit === m.id
                  ? <input type="number" min="1" max="200" defaultValue={m.capacity} autoFocus className="cap-input" aria-label={`طاقة ${m.name}`}
                    onBlur={(e) => save(m, e.target.value)} onKeyDown={(e) => { if (e.key === 'Enter') save(m, e.currentTarget.value); if (e.key === 'Escape') setEdit(null) }} />
                  : ctx.manage ? <button type="button" className="btn-link cap-edit" onClick={() => setEdit(m.id)}>{m.capacity}</button> : m.capacity} مهام · {items} منتج لسه</span>
              </div>
              <div className="cap-bar"><i className={`m-${level[0]}`} style={{ width: `${Math.min(100, r * 100)}%` }} /></div>
              <span className={`small ${late ? 'bad-text' : 'muted'}`}>{late ? `${late} متأخرة` : 'مفيش متأخر'}{r < 1 ? ` · يقدر يستلم ${m.capacity - open.length} كمان` : ''}</span>
            </div>
          )
        })}
      </div>
    </section>
  )
}

// ================================================================ سجل النشاط
const KINDS = [
  ['', 'كل الحركات'], ['send', 'إرسال', ['created', 'send_now']], ['start', 'استلام', ['start']], ['review', 'تسليم ومراجعة', ['submit', 'approve', 'return']],
  ['done', 'خلص', ['done', 'approve']], ['hold', 'انتظار', ['hold', 'resume']], ['reassign', 'تحويل', ['reassign']], ['comment', 'تعليقات', ['comment']],
  ['reopen', 'فتح تاني', ['reopen']], ['deleted', 'مسح', ['deleted']],
]
export function TeamLog({ ctx }) {
  const [from, setFrom] = useKept('TeamLog.from', ymd(Date.now() - 13 * DAY))
  const [to, setTo] = useKept('TeamLog.to', ymd(Date.now()))
  const [who, setWho] = useKept('TeamLog.who', '')
  const [kind, setKind] = useKept('TeamLog.kind', '')
  const [q, setQ] = useKept('TeamLog.q', '')
  const [ex, setEx] = useState({ busy: '', error: null })
  const a = Date.parse(`${from}T00:00:00`); const b = Date.parse(`${to}T23:59:59`)
  const bad = !from || !to || b < a || b - a > 400 * DAY
  const log = useLoad(() => (bad ? Promise.resolve([]) : teamActivityRange(new Date(a).toISOString(), new Date(b).toISOString())), [from, to])
  const kinds = KINDS.find(([k]) => k === kind)?.[2]
  const rows = useMemo(() => {
    const s = q.trim().toLowerCase()
    return (log.data || []).filter((e) => (!who || e.actor === who || e.task_to === who || e.task_from === who || e.to_user === who)
      && (!kinds || kinds.includes(e.kind))
      && (!s || [eventText(e, ctx.name), e.type, ctx.name(e.actor)].join(' ').toLowerCase().includes(s)))
  }, [log.data, who, kinds, q, ctx])
  const cols = [['الوقت', (e) => dt(e.created_at)], ['مين', (e) => txt(ctx.name(e.actor))], ['عمل إيه', (e) => txt(eventText(e, ctx.name))],
    ['المهمة', (e) => txt(e.type)], ['رقم المهمة', (e) => num(e.task_id)], ['لـ', (e) => txt(e.task_to ? ctx.name(e.task_to) : '')]]
  async function exportAs(format) {
    setEx({ busy: format, error: null })
    try {
      await download(format, { fileName: 'team-activity', title: 'سجل النشاط', rows, columns: cols,
        filters: [['من', from], ['لحد', to], ['العضو', who ? ctx.name(who) : 'الكل'], ['الحركة', KINDS.find(([k]) => k === kind)[1]], ['بحث', q || '—']] })
      setEx({ busy: '', error: null })
    } catch (e) { setEx({ busy: '', error: e }) }
  }
  return (
    <section className="card">
      <div className="section-head"><h2>سجل النشاط</h2>
        <div className="row-gap">
          <button type="button" className="btn btn-sm" disabled={!!ex.busy || !rows.length} onClick={() => exportAs('xlsx')}>{ex.busy === 'xlsx' ? 'جاري التجهيز…' : '⇩ Excel'}</button>
          <button type="button" className="btn btn-sm" disabled={!!ex.busy || !rows.length} onClick={() => exportAs('csv')}>{ex.busy === 'csv' ? 'جاري التجهيز…' : '⇩ CSV'}</button>
        </div>
      </div>
      <div className="log-bar">
        <select value={who} onChange={(e) => setWho(e.target.value)} aria-label="العضو">
          <option value="">كل الأعضاء</option>{ctx.members.map((m) => <option key={m.id} value={m.id}>{m.name}</option>)}
        </select>
        <select value={kind} onChange={(e) => setKind(e.target.value)} aria-label="الحركة">
          {KINDS.map(([k, l]) => <option key={k} value={k}>{l}</option>)}
        </select>
        <input type="search" value={q} onChange={(e) => setQ(e.target.value)} placeholder="دوّر في السجل" aria-label="بحث في السجل" />
        <label className="dt">من <input type="date" value={from} onChange={(e) => setFrom(e.target.value)} /></label>
        <label className="dt">لحد <input type="date" value={to} onChange={(e) => setTo(e.target.value)} /></label>
      </div>
      {bad && <div className="alert alert-warn">اختار فترة صح (لحد 400 يوم).</div>}
      <ErrorBox error={ex.error} />
      {log.error && <ErrorBox error={log.error} onRetry={log.reload} />}
      {log.loading && !log.data ? <Loading /> : log.data && (rows.length === 0 ? <Empty>مفيش نشاط بالفلاتر دي.</Empty> : (
        <>
          <p className="muted small">{rows.length} حركة</p>
          <ol className="timeline log">
            {rows.slice(0, 500).map((e) => (
              <li key={e.id}>
                <span className="muted small log-at">{dateTime(e.created_at)}</span>
                <b>{ctx.name(e.actor)}</b> <span className="ev-text">{eventText(e, ctx.name)}</span>
                {e.type && e.kind !== 'deleted' && <span className="muted small"> — {e.type}{e.task_to && e.kind !== 'created' ? ` (عند ${ctx.name(e.task_to)})` : ''}</span>}
                {e.task_id && <span className="badge badge-muted" dir="ltr">#{e.task_id}</span>}
              </li>
            ))}
          </ol>
          {rows.length > 500 && <p className="muted small">ظاهر أول 500. صدّر الملف عشان تشوف الكل.</p>}
        </>
      ))}
    </section>
  )
}
