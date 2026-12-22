// «متابعة الأجهزة ← التنبيهات» (database 0077): alerts to look at, and the rules that make them.
import { useState } from 'react'
import { monitor } from '@api'
import { useLoad, Loading, ErrorBox, Empty, Notice, go } from '../../ui.jsx'
import { dateTime, errorText } from '../../lib/format.js'
import { clock, dayShortLabel } from './shared.jsx'
import { ExportButtons, useExport } from '../toolkit.jsx'
import { t as xt } from '../../lib/exporter.js'

export const SEVERITY = {
  high: { label: 'مهم', tone: 'bad' },
  medium: { label: 'متوسط', tone: 'warn' },
  low: { label: 'للعلم', tone: 'muted' },
}
export function SeverityBadge({ s }) {
  const x = SEVERITY[s] || SEVERITY.low
  return <span className={`badge badge-${x.tone}`}>{x.label}</span>
}

// what each rule watches for, and what its number means
const RULES = {
  injected_input: ['البرامج اللي بتحرك الماوس أو بتدوس على الكيبورد لوحدها (Mouse Jiggler / Auto Clicker). ويندوز بيعلّم الحركة دي إنها مش من إيد.', { min_minutes: 'لو عدد الدقايق في اليوم وصل' }],
  mouse_only: ['جهاز USB بيحرك الماوس: حركته شكلها حقيقي، فبنكشفه من إن الماوس بيتحرك فترة طويلة على نفس الشاشة ومفيش ولا زرار اتداس. ممكن يطلع غلط لو حد بيتفرج على فيديو شغل.', { min_minutes: 'دقايق ورا بعض' }],
  frozen_screen: ['لقطات الشاشة طالعة نفس الصورة بالظبط كذا مرة ورا بعض، والجهاز بيقول إن فيه شغل (صورة ثابتة أو شاشة متزوّرة).', { min_repeats: 'عدد اللقطات المتطابقة ورا بعض' }],
  service_tamper: ['حد وقّف خدمة المتابعة أو عطّلها والحارس رجّعها، أو حد حاول يركّب نسخة مزوّرة من البرنامج.', {}],
  offline_in_hours: ['الجهاز كان شغال النهارده وبعدين بطّل يبعت وقت المواعيد (النت اتفصل، الجهاز اتقفل، أو البرنامج اتمنع). التنبيه بيتقفل لوحده لما الجهاز يرجع.', { min_minutes: 'لو بطّل يبعت أكتر من (دقيقة)' }],
  clock_changed: ['ساعة الجهاز بعيدة عن الوقت الحقيقي — ممكن حد بيغيّرها علشان يلخبط المواعيد.', { min_minutes: 'الفرق بالدقايق' }],
  collector_unstable: ['الجزء اللي بيتابع الشاشة بيقف أو بيعلّق كتير — ممكن حد بيقفله من Task Manager (البرنامج بيرجّعه لوحده).', { min_count: 'عدد المرات في اليوم' }],
  late_start: ['أول نشاط بعد بداية المواعيد بأكتر من المسموح، أو الموظف لسه مبدأش. (مقفولة في الأول — الحضور عنده تقرير لوحده.)', { grace_minutes: 'السماح بالدقايق' }],
  idle_long: ['فترة خمول واحدة طويلة وقت الشغل. (مقفولة في الأول — مش تلاعب، ممكن تكون اجتماع.)', { min_minutes: 'دقايق خمول ورا بعض' }],
  punch_no_pc: ['بصم على جهاز البصمة في يوم شغل، ومفيش إيد على الماوس أو الكيبورد في جهازه لمدة بعد البصمة (بصم وخرج، أو حد بصم مكانه).', { min_minutes: 'بعد البصمة بـ (دقيقة)' }],
  pc_no_punch: ['شغّال على الجهاز في يوم شغل ومفيش بصمة النهارده — بس للي بيبصم عادةً (بصم مرة على الأقل في آخر 30 يوم).', { min_minutes: 'دقايق شغل على الجهاز' }],
  update_stuck: ['جهاز شغّال ومتاحله نسخة أحدث وما اتحدّثش: يا إما التحديث فشل عليه كذا مرة النهارده، يا إما اشتغل وقت كفاية بعد نزول النسخة ولسه على القديمة.', { min_failures: 'عدد مرات الفشل', min_minutes: 'دقايق شغل بعد نزول النسخة' }],
  attendance_repeat: ['في نفس الأسبوع (من السبت): الموظف غاب العدد ده من أيام الشغل، أو اتأخر أكتر من ربع ساعة العدد ده من المرات. الإجازات الرسمية والإجازات المتوافق عليها مش بتتحسب. تنبيه واحد للأسبوع بيتحدّث لوحده.', { absent_days: 'أيام غياب', late_days: 'مرات تأخير' }],
  unproductive_long: ['وقت الشغل النهارده على برامج ومواقع متصنفة «غير منتج» وصل للحد ده. التصنيف من «البرامج والمواقع».', { min_minutes: 'دقايق غير منتجة في اليوم' }],
}

const STATUS_TABS = [['open', 'مفتوحة'], ['acknowledged', 'اتشافت'], ['dismissed', 'مش مشكلة'], ['all', 'الكل']]

export default function MonitorAlerts({ access, sub }) {
  const showRules = sub === 'rules'
  return (
    <>
      <div className="chips">
        <button className={!showRules ? 'chip active' : 'chip'} onClick={() => go('monitor/alerts')}>التنبيهات</button>
        <button className={showRules ? 'chip active' : 'chip'} onClick={() => go('monitor/alerts/rules')}>القواعد</button>
      </div>
      {showRules ? <Rules manage={access.manage} /> : <AlertList manage={access.manage} />}
    </>
  )
}

function AlertList({ manage }) {
  const [status, setStatus] = useState('open')
  const [sev, setSev] = useState('')
  const [tick, setTick] = useState(0)
  const { data, error, loading, reload } = useLoad(() => monitor.alerts(status, null, null, null, 300), [status, tick])
  const [scan, setScan] = useState(null)
  const [bulk, setBulk] = useState(null)
  const ex = useExport()
  if (error) return <ErrorBox error={error} onRetry={reload} />
  const rows = (data || []).filter((a) => !sev || a.severity === sev)
  const stLabel = { open: 'مفتوح', acknowledged: 'اتشاف', dismissed: 'مش مشكلة' }
  const exportAs = (format) => ex.run(format, {
    fileName: `monitor-alerts-${status}`, title: 'تنبيهات المتابعة', rows,
    filters: [['الحالة', STATUS_TABS.find(([k]) => k === status)?.[1]], ...(sev ? [['الأهمية', SEVERITY[sev].label]] : [])],
    columns: [['اليوم', (a) => xt(a.day)], ['من', (a) => xt(clock(a.started_at))], ['لحد', (a) => xt(a.ended_at ? clock(a.ended_at) : null)],
      ['الأهمية', (a) => xt((SEVERITY[a.severity] || SEVERITY.low).label)], ['النوع', (a) => xt(a.label)], ['الموظف', (a) => xt(a.employee)],
      ['القسم', (a) => xt(a.group)], ['الجهاز', (a) => xt(a.device)], ['التفاصيل', (a) => xt(a.title)], ['الحالة', (a) => xt(stLabel[a.status] || a.status)],
      ['اتعامل معاه', (a) => xt(a.handled_by)], ['ملاحظة', (a) => xt(a.note)]],
  })
  return (
    <>
      <div className="toolbar mon-alert-bar">
        <span className="chips">
          {STATUS_TABS.map(([k, l]) => <button key={k} className={status === k ? 'chip active' : 'chip'} onClick={() => setStatus(k)}>{l}</button>)}
        </span>
        <select value={sev} onChange={(e) => setSev(e.target.value)} aria-label="الأهمية">
          <option value="">كل الأهميات</option>
          {Object.entries(SEVERITY).map(([k, v]) => <option key={k} value={k}>{v.label}</option>)}
        </select>
        {manage && (
          <button className="btn btn-sm" onClick={async () => {
            setScan({ busy: true })
            try { const n = await monitor.scanNow(); setScan({ n }); setTick((t) => t + 1) } catch (e) { setScan({ error: e }) }
          }} disabled={scan?.busy}>افحص دلوقتي</button>
        )}
        {scan?.n !== undefined && <span className="muted small">{scan.n ? `${scan.n} تنبيه جديد` : 'مفيش جديد'}</span>}
        {scan?.error && <span className="badge badge-bad">{errorText(scan.error)}</span>}
        {status === 'open' && rows.length > 1 && (
          <button className="btn btn-sm" disabled={bulk?.busy} onClick={async () => {
            if (!window.confirm(`تعلّم الـ ${rows.length} تنبيه اللي ظاهرين «شفته»؟`)) return
            setBulk({ busy: true, done: 0 })
            let done = 0
            try {
              for (const a of rows) { await monitor.handleAlert(a.id, 'acknowledged', ''); done++; setBulk({ busy: true, done }) }
              setBulk({ done })
            } catch (e) { setBulk({ done, error: e }) }
            setTick((t) => t + 1)
          }}>{bulk?.busy ? `بيتعلّم… ${bulk.done}/${rows.length}` : `علّم الكل «شفته» (${rows.length})`}</button>
        )}
        {bulk?.error && <span className="badge badge-bad">{errorText(bulk.error)}</span>}
        <ExportButtons onExport={exportAs} busy={ex.busy} disabled={!rows.length} />
        {ex.error && <span className="badge badge-bad">{errorText(ex.error)}</span>}
      </div>
      <p className="muted small">الفحص بيشتغل لوحده كل دقيقة تقريبًا من الأجهزة نفسها. التنبيه المهم بيوصل في الجرس وعلى الإيميل، والباقي في الجرس بس (تقدر تغيّر ده من الإعدادات ← الإشعارات).</p>
      {loading && !data ? <Loading /> : !rows.length ? <Empty>{status === 'open' ? 'مفيش تنبيهات مفتوحة 👌' : 'مفيش تنبيهات هنا.'}</Empty> : (
        <div className="mon-alerts">{rows.map((a) => <AlertCard key={a.id} a={a} onChanged={reload} />)}</div>
      )}
    </>
  )
}

const MUTE_DAYS = [[0, 'لأ'], [1, 'النهارده بس'], [3, '3 أيام'], [7, 'أسبوع'], [30, 'شهر']]
export function AlertCard({ a, onChanged, compact = false }) {
  const [note, setNote] = useState(a.note || '')
  const [mute, setMute] = useState(0)
  const [open, setOpen] = useState(false)
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState(null)
  async function set(status) {
    setBusy(true); setErr(null)
    try {
      await monitor.handleAlert(a.id, status, note)
      if (mute && a.employee_id) await monitor.muteAlert(a.employee_id, a.kind, mute, note || null)
      setOpen(false); onChanged?.()
    } catch (e) { setErr(e) } finally { setBusy(false) }
  }
  const tone = (SEVERITY[a.severity] || SEVERITY.low).tone
  return (
    <div className={`mon-alert mon-alert-${tone} ${a.status !== 'open' ? 'mon-alert-done' : ''}`}>
      <div className="mon-alert-head">
        <SeverityBadge s={a.severity} />
        <b>{a.label}</b>
        {!compact && <span className="muted small">{a.employee || 'من غير موظف'}{a.device ? ` · ${a.device}` : ''}{a.group ? ` · ${a.group}` : ''}</span>}
        <span className="mon-alert-time small muted">{dayShortLabel(a.day)} · {clock(a.started_at)}{a.ended_at && clock(a.ended_at) !== clock(a.started_at) ? ` – ${clock(a.ended_at)}` : ''}</span>
      </div>
      <div className="mon-alert-title">{a.title}</div>
      {a.status !== 'open' && (
        <div className="small muted">
          {a.status === 'acknowledged' ? 'اتشاف' : 'اتعلّم «مش مشكلة»'} — {a.handled_by || ''} {dateTime(a.handled_at)}{a.note ? `: ${a.note}` : ''}
        </div>
      )}
      <div className="row-gap mon-alert-actions">
        {a.employee_id && !compact && <button className="btn btn-link btn-sm" onClick={() => go(`monitor/day/${a.employee_id}?d=${a.day}`)}>افتح يومه</button>}
        {a.kind === 'frozen_screen' && a.employee_id && <button className="btn btn-link btn-sm" onClick={() => go(`monitor/shots?d=${a.day}&e=${a.employee_id}`)}>اللقطات</button>}
        {a.status === 'open' ? (
          open ? (
            <span className="row-gap">
              <input value={note} onChange={(e) => setNote(e.target.value)} placeholder="ملاحظة (اختياري)" aria-label="ملاحظة" className="mon-note" />
              {a.employee_id && (
                <label className="small muted mon-mute">وقّف التنبيه ده للموظف ده:
                  <select value={mute} onChange={(e) => setMute(Number(e.target.value))} aria-label="إيقاف مؤقت">
                    {MUTE_DAYS.map(([d, l]) => <option key={d} value={d}>{l}</option>)}
                  </select>
                </label>
              )}
              <button className="btn btn-sm btn-primary" disabled={busy} onClick={() => set('acknowledged')}>شفته</button>
              <button className="btn btn-sm" disabled={busy} onClick={() => set('dismissed')}>مش مشكلة</button>
              <button className="btn btn-sm btn-ghost" onClick={() => setOpen(false)}>إلغاء</button>
            </span>
          ) : <button className="btn btn-sm" onClick={() => setOpen(true)}>اتعامل معاه</button>
        ) : <button className="btn btn-link btn-sm" disabled={busy} onClick={() => set('open')}>رجّعه مفتوح</button>}
        {err && <span className="badge badge-bad">{errorText(err)}</span>}
      </div>
    </div>
  )
}

/** the pauses still on (0118) */
function Mutes() {
  const { data, reload } = useLoad(() => monitor.alertMutes(), [])
  const [err, setErr] = useState(null)
  if (!data?.length) return null
  return (
    <div className="card mon-mutes">
      <h2>تنبيهات متوقفة مؤقتًا</h2>
      <table className="table table-compact">
        <thead><tr><th>الموظف</th><th>التنبيه</th><th>لحد</th><th>السبب</th><th>وقّفه</th><th /></tr></thead>
        <tbody>
          {data.map((m) => (
            <tr key={`${m.employee_id}-${m.kind}`}>
              <td className="strong">{m.employee}</td><td>{m.label}</td><td>{dayShortLabel(m.until)}</td><td className="muted">{m.note || '—'}</td><td className="muted">{m.by || '—'}</td>
              <td><button className="btn btn-link btn-sm" onClick={async () => { try { await monitor.muteAlert(m.employee_id, m.kind, null); reload() } catch (e) { setErr(e) } }}>رجّعه</button></td>
            </tr>
          ))}
        </tbody>
      </table>
      {err && <span className="badge badge-bad">{errorText(err)}</span>}
    </div>
  )
}

function Rules({ manage }) {
  const { data, error, reload } = useLoad(() => monitor.alertRules(), [])
  if (error) return <ErrorBox error={error} onRetry={reload} />
  if (!data) return <Loading />
  return (
    <>
      <p className="muted">كل قاعدة بتتفحص على يوم النهارده. التنبيه الواحد بيتعمل مرة واحدة لنفس الجهاز في نفس اليوم ويتحدث لو الحاجة زادت.</p>
      <Mutes />
      <div className="mon-rules">{data.map((r) => <RuleRow key={r.kind} r={r} manage={manage} onSaved={reload} />)}</div>
    </>
  )
}

function RuleRow({ r, manage, onSaved }) {
  const [enabled, setEnabled] = useState(r.enabled)
  const [severity, setSeverity] = useState(r.severity)
  const [params, setParams] = useState(r.params)
  const [s, setS] = useState({})
  const [desc, names] = RULES[r.kind] || ['', {}]
  const dirty = enabled !== r.enabled || severity !== r.severity || Object.keys(r.params).some((k) => Number(params[k]) !== Number(r.params[k]))
  async function save() {
    setS({ busy: true })
    try {
      const nums = Object.fromEntries(Object.entries(params).map(([k, v]) => [k, Number(v)]))
      await monitor.setAlertRule(r.kind, enabled, severity, nums)
      setParams(nums); setS({ done: true }); onSaved()
    } catch (e) { setS({ error: e }) }
  }
  return (
    <div className={`card mon-rule ${enabled ? '' : 'mon-rule-off'}`}>
      <div className="mon-rule-head">
        <label className="mon-inline">
          <input type="checkbox" checked={enabled} disabled={!manage} onChange={(e) => setEnabled(e.target.checked)} />
          <b>{r.label}</b>
        </label>
        {r.open > 0 && <span className="badge badge-bad">{r.open} مفتوح</span>}
      </div>
      <p className="muted small">{desc}</p>
      <div className="row-gap">
        <label className="mon-inline small">الأهمية
          <select value={severity} disabled={!manage} onChange={(e) => setSeverity(e.target.value)}>
            {Object.entries(SEVERITY).map(([k, v]) => <option key={k} value={k}>{v.label}{k === 'high' ? ' (جرس + إيميل)' : ' (جرس بس)'}</option>)}
          </select>
        </label>
        {Object.keys(r.params).map((k) => (
          <label key={k} className="mon-inline small">{names[k] || k}
            <input type="number" className="mon-num" min={1} max={600} value={params[k]} disabled={!manage}
              onChange={(e) => setParams((p) => ({ ...p, [k]: e.target.value }))} />
          </label>
        ))}
        {manage && <button className="btn btn-sm btn-primary" disabled={!dirty || s.busy} onClick={save}>حفظ</button>}
      </div>
      {s.error && <ErrorBox error={s.error} />}
      {s.done && <Notice>اتحفظت — هتطبق من الفحص الجاي</Notice>}
    </div>
  )
}
