import { useCallback, useEffect, useRef, useState } from 'react'
import { productSyncStatus, requestSync } from '@api'
import { dateTime, STATUS } from '../lib/format.js'
import { ErrorBox, Notice } from '../ui.jsx'
import { phaseOf } from './SyncPanel.jsx'

const POLL_MS = 8000
const RESULT_TEXT = {
  cost_updated: 'اتجابت تكلفة جديدة من Odoo',
  cost_unchanged: 'التكلفة زي ما هي — مفيش طلب شراء أحدث',
  review: 'محتاج مراجعة',
  skipped_locked: 'التكلفة يدوية مثبتة — متغيرتش',
}

/** "Sync this product from Odoo" — refreshes one SKU and reloads the page when done. */
export default function ProductSync({ p, onFinished, compact = false }) {
  const [status, setStatus] = useState(null)
  const [error, setError] = useState(null)
  const [msg, setMsg] = useState('')
  const [busy, setBusy] = useState(false)
  const [justFinished, setJustFinished] = useState(false)
  const prevPhase = useRef(null)

  const refresh = useCallback(() => productSyncStatus(p.sku).then(setStatus).catch(setError), [p.sku])
  useEffect(() => { refresh() }, [refresh])

  const phase = phaseOf(status)
  const active = phase === 'running' || phase === 'queued'

  useEffect(() => {
    if (!active) return undefined
    const t = setInterval(refresh, POLL_MS)
    return () => clearInterval(t)
  }, [active, refresh])

  useEffect(() => {
    const was = prevPhase.current
    prevPhase.current = phase
    if ((was === 'running' || was === 'queued') && phase === 'idle') {
      setMsg('')
      setJustFinished(true)
      onFinished?.()
    }
  }, [phase, onFinished])

  async function start() {
    setBusy(true); setError(null); setMsg(''); setJustFinished(false)
    try {
      const r = await requestSync(p.sku)
      setMsg(r?.message || 'بدأت المزامنة')
      await refresh()
    } catch (e) {
      setError(e)
    } finally {
      setBusy(false)
    }
  }

  const run = status?.lastRun
  const res = status?.result
  const blocked = !p.barcode ? 'اكتب الباركود الأول واحفظه، وبعدين اعمل مزامنة'
    : p.cost_locked ? 'التكلفة يدوية ومثبتة — ألغِ التثبيت لو عايز تجيبها من Odoo' : ''

  if (compact) {   // the product page header: one button; what it's doing (or just did) in a line under it
    const last = run ? `آخر مزامنة: ${dateTime(run.finished_at || run.started_at)}${res ? ` — ${RESULT_TEXT[res.result] || ''}` : ''}` : 'بتجيب تكلفة المنتج ده بس من Odoo'
    const note = error ? (error.message || 'حصل خطأ')
      : phase === 'running' ? 'جاري الجلب من Odoo…' : phase === 'queued' ? 'اتطلب — دقيقتين تلاتة'
      : justFinished && run?.status === 'failed' ? `فشلت: ${run.error_message || 'خطأ'}`
      : justFinished && res ? RESULT_TEXT[res.result] : msg
    return (
      <span className="act">
        <button className="btn" onClick={start} disabled={busy || active || !!blocked} title={blocked || last}>
          {active ? <><span className="spinner inline" /> Odoo…</> : 'مزامنة Odoo'}
        </button>
        {note && <span className={`act-note ${error || run?.status === 'failed' ? 'bad-text' : ''}`}>{note}</span>}
      </span>
    )
  }

  return (
    <section className="card product-sync">
      <div className="sync-head">
        <div>
          <h2>مزامنة المنتج ده من Odoo</h2>
          <div className="muted small">
            {phase === 'running' && <><span className="spinner inline" /> جاري جلب بيانات المنتج من Odoo…</>}
            {phase === 'queued' && <><span className="spinner inline" /> تم الطلب — هيبدأ خلال لحظات (من 2 لـ 3 دقايق في المجمل)</>}
            {phase === 'stuck' && 'تم إرسال طلب لكن التحديث ما بدأش — راجع صفحة Actions على GitHub'}
            {phase === 'idle' && (run
              ? <>آخر مزامنة للمنتج: {dateTime(run.finished_at || run.started_at)}
                  {run.status === 'failed' ? ' — فشلت' : res ? ` — ${RESULT_TEXT[res.result] || ''}` : ''}</>
              : 'بتجيب تكلفة المنتج ده بس من Odoo، من غير ما تستنى مزامنة الكتالوج كله.')}
          </div>
          {blocked && !active && <div className="small warn-text">{blocked}</div>}
        </div>
        <button className="btn btn-primary" onClick={start} disabled={busy || active || !!blocked}>
          {active ? 'جاري المزامنة…' : busy ? '…' : 'مزامنة المنتج'}
        </button>
      </div>
      <ErrorBox error={error} />
      {msg && <Notice>{msg}</Notice>}
      {justFinished && run?.status === 'failed' && <Notice tone="bad">المزامنة فشلت: {run.error_message || 'خطأ غير معروف'}</Notice>}
      {justFinished && run?.status === 'completed' && res && (
        <Notice tone={res.result === 'review' ? 'warn' : 'ok'}>
          خلصت المزامنة: {RESULT_TEXT[res.result]}
          {res.result === 'review' && <> — {STATUS[res.outcome]?.label || res.outcome}{res.reason ? `: ${res.reason}` : ''}</>}
        </Notice>
      )}
    </section>
  )
}
