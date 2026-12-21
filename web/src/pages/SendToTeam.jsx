import { useEffect, useMemo, useState } from 'react'
import { teamSectionsInfo, teamItemsSend } from '@api'
import { ErrorBox, Loading, go } from '../ui.jsx'
import { SOURCE_SECTION } from '../lib/work.js'
import './TeamTasks.css'   // the send window's look lives there; that page may not have been opened yet

// «ابعت لمهام الفريق»: from any list, the ticked products go to one work section — to a person or the section's queue.
// rows: [{product_id?, sku, name?, reason?, target?, section?}]; a row's «section» (a code) overrides the suggestion.
export function useSendToTeam() {
  const [state, setState] = useState(null)
  return {
    open: (rows, source) => setState({ rows, source }),
    element: state && <SendToTeam rows={state.rows} source={state.source} onClose={() => setState(null)} />,
  }
}

const BY_ROW = 'by-row'

export default function SendToTeam({ rows, source, onClose }) {
  const [info, setInfo] = useState(null)
  const [error, setError] = useState(null)
  const [section, setSection] = useState('')
  const [to, setTo] = useState('')
  const [urgent, setUrgent] = useState(false)
  const [due, setDue] = useState('')
  const [note, setNote] = useState('')
  const [busy, setBusy] = useState(false)
  const [result, setResult] = useState(null)

  useEffect(() => {
    let live = true
    teamSectionsInfo().then((j) => { if (live) setInfo(j) }).catch((e) => live && setError(e))
    return () => { live = false }
  }, [])

  const active = useMemo(() => (info?.sections || []).filter((s) => s.active), [info])
  const codes = [...new Set(rows.map((r) => r.section).filter(Boolean))]
  const mixed = codes.length > 1

  useEffect(() => {
    if (!info || section) return
    if (mixed) { setSection(BY_ROW); return }
    const code = codes[0] || SOURCE_SECTION[source]
    const s = active.find((x) => x.code === code) || active[0]
    if (s) setSection(String(s.id))
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [info])

  useEffect(() => {
    const onKey = (e) => e.key === 'Escape' && onClose()
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [onClose])

  const sec = active.find((s) => String(s.id) === section)
  const workers = useMemo(() => {
    if (!info || !sec) return []
    const listed = sec.members.filter((m) => m.role === 'employee').map((m) => m.user)
    return info.team.filter((p) => p.can_work && (listed.length === 0 || listed.includes(p.id) || sec.members.some((m) => m.user === p.id)))
  }, [info, sec])
  const groups = useMemo(() => {
    if (section !== BY_ROW) return []
    const by = {}
    for (const r of rows) {
      const s = active.find((x) => x.code === r.section) || active.find((x) => x.code === SOURCE_SECTION[source])
      if (!s) continue
      ;(by[s.id] = by[s.id] || { s, rows: [] }).rows.push(r)
    }
    return Object.values(by)
  }, [section, rows, active, source])

  const send = async () => {
    setBusy(true); setError(null)
    try {
      const common = { urgent, due: due ? new Date(due).toISOString() : null, note: note.trim() || null, source }
      const clean = (list) => list.map((r) => ({ product_id: r.product_id, sku: r.sku, reason: r.reason || null, target: r.target || {} }))
      const parts = section === BY_ROW
        ? groups.map((g) => ({ s: g.s, rows: g.rows }))
        : [{ s: sec, rows }]
      const out = { created: 0, by_rules: 0, skipped: [], missing: [], parts: [] }
      for (const p of parts) {
        const r = await teamItemsSend({ ...common, section: p.s.id, rows: clean(p.rows), to: section === BY_ROW ? null : (to || null) })
        out.created += r.created; out.by_rules += r.by_rules
        out.skipped.push(...r.skipped.map((x) => ({ ...x, section: p.s.name })))
        out.missing.push(...r.missing)
        out.parts.push({ name: p.s.name, created: r.created })
      }
      setResult(out)
    } catch (e) { setError(e) } finally { setBusy(false) }
  }

  return (
    <div className="modal-back" role="presentation" onClick={(e) => e.target === e.currentTarget && onClose()}>
      <section className="card composer send-team" role="dialog" aria-modal="true" aria-label="ابعت لمهام الفريق">
        <div className="section-head">
          <h2>ابعت لمهام الفريق</h2>
          <button type="button" className="btn btn-ghost btn-sm" onClick={onClose} aria-label="اقفل">✕</button>
        </div>
        <p className="muted small">{rows.length} منتج. كل منتج هيبقى بند لوحده في القسم، بحالته وتاريخه.</p>
        {error && <ErrorBox error={error} />}
        {!info && !error && <Loading />}
        {info && !result && (
          <>
            <label className="field">القسم
              <select value={section} onChange={(e) => { setSection(e.target.value); setTo('') }}>
                {mixed && <option value={BY_ROW}>حسب سبب كل منتج ({codes.length} أقسام)</option>}
                {active.map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}
              </select>
            </label>
            {section === BY_ROW ? (
              <ul className="send-groups">
                {groups.map((g) => <li key={g.s.id}><b>{g.s.name}</b> <span className="muted">{g.rows.length} منتج</span></li>)}
                <li className="muted small">هيروحوا لطابور كل قسم، وقواعد التوزيع الآلي توزّعهم.</li>
              </ul>
            ) : (
              <label className="field">لمين
                <select value={to} onChange={(e) => setTo(e.target.value)}>
                  <option value="">طابور القسم (القواعد توزّعها أو حد ياخدها)</option>
                  {workers.map((p) => <option key={p.id} value={p.id} disabled={p.away}>{p.name}{p.away ? ' — في إجازة' : ''}</option>)}
                </select>
              </label>
            )}
            <div className="field-row">
              <label className="field">مطلوبة قبل (اختياري)
                <input type="datetime-local" value={due} onChange={(e) => setDue(e.target.value)} />
              </label>
              <label className="check-inline"><input type="checkbox" checked={urgent} onChange={(e) => setUrgent(e.target.checked)} /> عاجل</label>
            </div>
            <label className="field">ملاحظة للدفعة كلها (اختياري)
              <textarea rows={3} maxLength={2000} value={note} onChange={(e) => setNote(e.target.value)} />
            </label>
            <div className="send-preview">
              {rows.slice(0, 6).map((r, k) => (
                <div key={k} className="small"><bdi dir="ltr" className="mono">{r.sku}</bdi> {r.reason && <span className="muted">— {r.reason}</span>}</div>
              ))}
              {rows.length > 6 && <div className="muted small">و{rows.length - 6} كمان</div>}
            </div>
            <button type="button" className="btn btn-primary btn-block" disabled={busy || !section || (section === BY_ROW && !groups.length)} onClick={send}>
              {busy ? 'جاري الإرسال…' : `ابعت ${rows.length} منتج`}
            </button>
          </>
        )}
        {result && (
          <div className="send-result">
            <p className="strong">اتبعت {result.created} بند{result.by_rules ? `، منهم ${result.by_rules} وزّعتهم قواعد التوزيع الآلي` : ''}.</p>
            {result.parts.length > 1 && <ul>{result.parts.map((p) => <li key={p.name}>{p.name}: {p.created}</li>)}</ul>}
            {result.skipped.length > 0 && (
              <>
                <p>{result.skipped.length} منتج اتخطّى لأنه مفتوح أصلًا في نفس القسم:</p>
                <ul className="small">{result.skipped.slice(0, 20).map((x) => <li key={x.sku + x.section}><bdi dir="ltr" className="mono">{x.sku}</bdi> — {x.section}{x.who ? ` مع ${x.who}` : ' في الطابور'}</li>)}</ul>
              </>
            )}
            {result.missing.length > 0 && <p className="bad-text small">مش في الكتالوج: {result.missing.join('، ')}</p>}
            <div className="row-gap">
              <button type="button" className="btn btn-primary" onClick={() => { onClose(); go('team/mine') }}>روح لمهام الفريق</button>
              <button type="button" className="btn" onClick={onClose}>تمام</button>
            </div>
          </div>
        )}
      </section>
    </div>
  )
}
