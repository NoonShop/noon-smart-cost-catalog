import { useCallback, useEffect, useRef, useState } from 'react'
import { noonProductSyncStatus, requestNoonProductSync } from '@api'
import { dateTime } from '../lib/format.js'
import { ErrorBox, Notice } from '../ui.jsx'
import { phaseOf } from './SyncPanel.jsx'

const POLL_MS = 6000

/** "Update this product from Noon" — Noon's live status, reasons, stock and price for one SKU, then reloads. */
export default function NoonProductSync({ p, onFinished, compact = false }) {
  const [status, setStatus] = useState(null)
  const [error, setError] = useState(null)
  const [msg, setMsg] = useState('')
  const [busy, setBusy] = useState(false)
  const [justFinished, setJustFinished] = useState(false)
  const prevPhase = useRef(null)

  const refresh = useCallback(() => noonProductSyncStatus(p.sku).then(setStatus).catch(setError), [p.sku])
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
      const r = await requestNoonProductSync(p.sku)
      setMsg(r?.message || 'بدأ التحديث من نون')
      await refresh()
    } catch (e) {
      setError(e)
    } finally {
      setBusy(false)
    }
  }

  const run = status?.lastRun
  const blocked = !p.partner_sku?.trim() ? 'المنتج مالوش Partner SKU — نون مابيعرفوش غير بيه' : ''

  if (compact) {   // the product page header: the main button; what it's doing (or just did) in a line under it
    const last = run ? `آخر تحديث من نون: ${dateTime(run.finished_at || run.started_at)}` : 'حالة المنتج على نون والمخزون والسعر النهائي دلوقتي'
    const note = error ? (error.message || 'حصل خطأ')
      : phase === 'running' ? 'جاري سؤال نون…' : phase === 'queued' ? 'اتطلب — حوالي دقيقة'
      : justFinished && run?.status === 'failed' ? `فشل: ${run.error || 'خطأ'}`
      : justFinished && run?.status === 'completed' ? 'اتحدّث من نون' : msg
    return (
      <span className="act">
        <button className="btn btn-primary" onClick={start} disabled={busy || active || !!blocked} title={blocked || last}>
          {active ? <><span className="spinner inline" /> جاري التحديث…</> : 'تحديث من نون'}
        </button>
        {note && <span className={`act-note ${error || run?.status === 'failed' ? 'bad-text' : ''}`}>{note}</span>}
      </span>
    )
  }

  return (
    <section className="card product-sync">
      <div className="sync-head">
        <div>
          <h2>تحديث المنتج ده من نون</h2>
          <div className="muted small">
            {phase === 'running' && <><span className="spinner inline" /> جاري سؤال نون عن المنتج…</>}
            {phase === 'queued' && <><span className="spinner inline" /> تم الطلب — هيبدأ خلال لحظات (حوالي دقيقة في المجمل)</>}
            {phase === 'stuck' && 'تم إرسال طلب لكن التحديث ما بدأش — راجع صفحة Actions على GitHub'}
            {phase === 'idle' && (run
              ? <>آخر تحديث للمنتج من نون: {dateTime(run.finished_at || run.started_at)}{run.status === 'failed' ? ' — فشل' : ''}</>
              : 'بيجيب حالة المنتج على نون دلوقتي: Live ولا لأ والسبب، والمخزون، والسعر — من غير ما تستنى مزامنة الصبح.')}
          </div>
          {blocked && !active && <div className="small warn-text">{blocked}</div>}
        </div>
        <button className="btn btn-primary" onClick={start} disabled={busy || active || !!blocked}>
          {active ? 'جاري التحديث…' : busy ? '…' : 'تحديث من نون'}
        </button>
      </div>
      <ErrorBox error={error} />
      {msg && <Notice>{msg}</Notice>}
      {justFinished && run?.status === 'failed' && <Notice tone="bad">التحديث فشل: {run.error || 'خطأ غير معروف'}</Notice>}
      {justFinished && run?.status === 'completed' && <Notice tone="ok">خلص التحديث من نون — البيانات تحت اتحدثت.</Notice>}
      <div className="muted small">المبيعات والـ Buy Box والطلبات والرسوم بتتحدث مع مزامنة الصبح (نون بيطلّعها تقارير لكل المنتجات مع بعض).</div>
    </section>
  )
}
