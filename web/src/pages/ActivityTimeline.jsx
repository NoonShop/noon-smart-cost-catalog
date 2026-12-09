import { useMemo, useState } from 'react'
import { activityTimeline } from '@api'
import { useLoad, ErrorBox } from '../ui.jsx'
import './ActivityTimeline.css'

// «آخر التحديثات»: the last 24 hours (or 3 days) on lanes. Time runs with the reading direction: the oldest hour sits
// next to the lane names on the right, «دلوقتي» is the left edge. Shaded columns are work hours (9–5 Cairo, not Friday).
const LANES = [
  { key: 'noon', label: 'نون' },
  { key: 'odoo', label: 'Odoo' },
  { key: 'import', label: 'استيراد' },
  { key: 'backup', label: 'نسخ احتياطي', admin: true },
  { key: 'alerts', label: 'تنبيهات' },
]
const RANGES = [{ h: 24, label: '24 ساعة' }, { h: 72, label: '3 أيام' }]
const STATUS_LABEL = { completed: 'تم', failed: 'فشل', running: 'شغال', warn: 'تم مع ملاحظات', info: 'جديد' }
const tone = (s) => (s === 'completed' ? 'ok' : s === 'failed' ? 'bad' : s === 'warn' ? 'warn' : s === 'running' ? 'run' : 'info')

const parts = (ms) => Object.fromEntries(new Intl.DateTimeFormat('en-GB', { timeZone: 'Africa/Cairo', hour12: false, hour: '2-digit', minute: '2-digit', weekday: 'short' })
  .formatToParts(new Date(ms)).map((x) => [x.type, x.value]))
const DAY = { Sat: 'السبت', Sun: 'الحد', Mon: 'الاتنين', Tue: 'التلات', Wed: 'الأربع', Thu: 'الخميس', Fri: 'الجمعة' }
const hourLabel = (h) => `${((h + 11) % 12) + 1}${h < 12 ? 'ص' : 'م'}`
function clock(ms) {
  const p = parts(ms); const h = Number(p.hour) % 24
  return `${((h + 11) % 12) + 1}:${p.minute} ${h < 12 ? 'ص' : 'م'}`
}
function when(ms, now) {
  const today = new Date(now).toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' })
  const day = new Date(ms).toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' })
  const yest = new Date(now - 864e5).toLocaleDateString('en-CA', { timeZone: 'Africa/Cairo' })
  return `${day === today ? 'النهارده' : day === yest ? 'امبارح' : DAY[parts(ms).weekday]} ${clock(ms)}`
}
const dur = (a, b) => {
  if (!b) return null
  const m = Math.max(0, Math.round((b - a) / 6e4))
  return m < 1 ? 'أقل من دقيقة' : m < 60 ? `${m} دقيقة` : `${Math.floor(m / 60)} س ${m % 60 ? `${m % 60} د` : ''}`.trim()
}

const ops = (n) => (n === 1 ? 'عملية واحدة' : n === 2 ? 'عمليتين' : n >= 3 && n <= 10 ? `${n} عمليات` : `${n} عملية`)

export default function ActivityTimeline({ profile }) {
  const [hours, setHours] = useState(24)
  const { data, error, reload } = useLoad(() => activityTimeline(hours), [hours])
  const [pick, setPick] = useState(null)
  const admin = profile?.role === 'admin'

  const view = useMemo(() => {
    if (!data) return null
    const now = Date.parse(data.now); const from = Date.parse(data.from); const span = Math.max(1, now - from)
    const x = (ms) => Math.min(100, Math.max(0, ((ms - from) / span) * 100))
    const events = data.events.map((e, i) => {
      const at = Date.parse(e.at); const end = e.end ? Date.parse(e.end) : e.status === 'running' ? now : null
      return { ...e, id: `${e.lane}-${i}`, atMs: at, endMs: end, x: x(at), w: end ? x(end) - x(at) : 0 }
    })
    // the hour columns: work-hour shading and the axis ticks
    const cols = []; const ticks = []
    const step = hours <= 24 ? 3 : 12
    for (let t = from; t < now; t += 36e5) {
      const p = parts(t); const h = Number(p.hour) % 24
      cols.push({ t, x: x(t), w: x(t + 36e5) - x(t), work: p.weekday !== 'Fri' && h >= 9 && h < 17 })
      if (h % step === 0) ticks.push({ t, x: x(t), label: hours <= 24 ? hourLabel(h) : h === 0 ? DAY[p.weekday] : hourLabel(h), day: h === 0 })
    }
    const team = (data.team || []).map((b) => ({ ...b, atMs: Date.parse(b.at), x: x(Date.parse(b.at)), w: x(Date.parse(b.at) + 36e5) - x(Date.parse(b.at)) }))
    const peak = Math.max(1, ...team.map((b) => b.acts + b.done))
    // open on what matters: the newest failure, else the newest thing that isn't an alert
    const sorted = [...events].sort((a, b) => b.atMs - a.atMs)
    const first = sorted.find((e) => e.status === 'failed') || sorted.find((e) => e.lane !== 'alerts') || sorted[0] || null
    return { now, from, events, sorted, cols, ticks, team, peak, first }
  }, [data, hours])

  if (error) return <section className="ov-panel"><ErrorBox error={error} onRetry={reload} /></section>
  const v = view
  const sel = v && (v.events.find((e) => e.id === pick) || v.first)
  const lanes = LANES.filter((l) => !l.admin || admin || v?.events.some((e) => e.lane === l.key))
  const failed = v ? v.events.filter((e) => e.status === 'failed').length : 0
  const teamDone = v ? v.team.reduce((s, b) => s + b.done, 0) : 0

  return (
    <section className="ov-panel tl" aria-labelledby="tl-h">
      <div className="ov-panel-head tl-head">
        <h2 id="tl-h">آخر التحديثات</h2>
        <div className="tl-summary">
          {v && <span>{ops(v.events.filter((e) => e.lane !== 'alerts').length)}{failed ? <> · <b className="tl-bad">{failed} فشل</b></> : ''}{teamDone ? ` · الفريق قفل ${teamDone}` : ''}</span>}
          <div className="seg-toggle" role="group" aria-label="المدة">
            {RANGES.map((r) => <button key={r.h} type="button" aria-pressed={hours === r.h} onClick={() => { setHours(r.h); setPick(null) }}>{r.label}</button>)}
          </div>
        </div>
      </div>

      {!v ? <div className="tl-skeleton" aria-busy="true" /> : (
        <>
          <div className="tl-grid" style={{ '--lanes': lanes.length + 1 }}>
            <div className="tl-names" aria-hidden="true">
              {lanes.map((l) => <span key={l.key}>{l.label}</span>)}
              <span>الفريق</span>
            </div>
            <div className="tl-plot">
              <div className="tl-cols" aria-hidden="true">
                {v.cols.map((c) => c.work && <i key={c.t} style={{ insetInlineStart: `${c.x}%`, width: `${c.w}%` }} />)}
                {v.ticks.map((t) => <b key={t.t} className={t.day ? 'tl-day' : ''} style={{ insetInlineStart: `${t.x}%` }} />)}
              </div>
              {lanes.map((l) => (
                <div key={l.key} className="tl-lane" role="list" aria-label={l.label}>
                  {v.events.filter((e) => e.lane === l.key).map((e) => (
                    <button key={e.id} type="button" role="listitem"
                      className={`tl-mark t-${tone(e.status)}${e.w > 1.2 ? ' tl-span' : ''}${sel?.id === e.id ? ' on' : ''}`}
                      style={{ insetInlineStart: `${e.x}%`, ...(e.w > 1.2 ? { width: `${e.w}%` } : {}) }}
                      aria-label={`${e.title}، ${when(e.atMs, v.now)}، ${STATUS_LABEL[e.status] || ''}`}
                      aria-pressed={sel?.id === e.id}
                      onClick={() => setPick(e.id)}>
                      <span className="tl-tip" aria-hidden="true"><b>{e.title}</b><small>{clock(e.atMs)} · {e.detail}</small></span>
                    </button>
                  ))}
                </div>
              ))}
              <div className="tl-lane tl-team" role="img"
                aria-label={v.team.length ? `الفريق: ${teamDone} شغلانة اتقفلت و${v.team.reduce((s, b) => s + b.acts, 0)} حركة` : 'الفريق: مفيش حركة'}>
                {v.team.map((b) => (
                  <span key={b.at} className="tl-bar" style={{ insetInlineStart: `${b.x}%`, width: `${b.w}%` }}>
                    <span style={{ height: `${Math.max(12, ((b.acts + b.done) / v.peak) * 100)}%` }}>
                      {b.done > 0 && <i style={{ height: `${(b.done / (b.acts + b.done)) * 100}%` }} />}
                    </span>
                    <span className="tl-tip"><b>{hourLabel(Number(parts(b.atMs).hour) % 24)}</b><small>{b.done} اتقفلت · {b.acts} حركة</small></span>
                  </span>
                ))}
              </div>
            </div>
            <span />
            <div className="tl-axis" aria-hidden="true">
              {v.ticks.filter((t) => t.x < 94).map((t) => <span key={t.t} className={t.day ? 'tl-day' : ''} style={{ insetInlineStart: `${t.x}%` }}>{t.label}</span>)}
              <span className="tl-now">دلوقتي</span>
            </div>
          </div>

          <div className="tl-foot">
            {sel ? (
              <div className={`tl-detail t-${tone(sel.status)}`} aria-live="polite">
                <span className="tl-dot" aria-hidden="true" />
                <div className="tl-detail-main">
                  <b>{sel.title}</b>
                  <span>{sel.detail}</span>
                </div>
                <div className="tl-detail-meta">
                  <span>{when(sel.atMs, v.now)}</span>
                  {dur(sel.atMs, sel.endMs) && sel.status !== 'running' && <small>خدت {dur(sel.atMs, sel.endMs)}</small>}
                </div>
                <span className={`badge badge-${tone(sel.status) === 'run' ? 'muted' : tone(sel.status) === 'info' ? 'muted' : tone(sel.status)}`}>{STATUS_LABEL[sel.status]}</span>
              </div>
            ) : <p className="ov-muted tl-empty">مفيش حاجة اشتغلت في المدة دي. مزامنة نون بتشتغل كل يوم 2:03 ص، والمبيعات تاني 12:03 م و9:03 م.</p>}
            <ul className="tl-legend" aria-hidden="true">
              <li><i className="t-ok" />تم</li><li><i className="t-warn" />ملاحظات</li><li><i className="t-bad" />فشل</li>
              <li><i className="t-run" />شغال</li><li><i className="t-info" />تنبيه</li><li><i className="tl-work" />ساعات الشغل</li>
            </ul>
          </div>

          {v.sorted.length > 0 && (
            <details className="tl-list">
              <summary>كل الأحداث كقائمة ({v.sorted.length})</summary>
              <ol>
                {v.sorted.map((e) => (
                  <li key={e.id} className={`t-${tone(e.status)}`}>
                    <span className="tl-dot" aria-hidden="true" />
                    <button type="button" className="btn-link" onClick={() => setPick(e.id)}>{e.title}</button>
                    <span className="tl-list-detail">{e.detail}</span>
                    <span className="tl-list-at">{when(e.atMs, v.now)}</span>
                  </li>
                ))}
              </ol>
            </details>
          )}
        </>
      )}
    </section>
  )
}
