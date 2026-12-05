import { useCallback, useEffect, useRef, useState } from 'react'
import { syncStatus, requestSync } from '@api'
import { dateTime } from '../lib/format.js'
import { ErrorBox, Notice, can } from '../ui.jsx'
import './SyncPanel.css'

const POLL_MS = 8000
const QUEUE_TIMEOUT_MIN = 15

export function phaseOf(s) {
  if (!s) return 'idle'
  const { lastRun, lastRequest } = s
  if (lastRun?.status === 'running') return 'running'
  if (lastRequest?.status === 'dispatched') {
    const asked = new Date(lastRequest.requested_at).getTime()
    const startedAfter = lastRun && new Date(lastRun.started_at).getTime() >= asked - 60_000
    if (!startedAfter) return Date.now() - asked < QUEUE_TIMEOUT_MIN * 60_000 ? 'queued' : 'stuck'
  }
  return 'idle'
}

/** "Sync from Odoo" button + live status of the cost refresh. */
export default function SyncPanel({ profile, onFinished }) {
  const [status, setStatus] = useState(null)
  const [error, setError] = useState(null)
  const [msg, setMsg] = useState('')
  const [busy, setBusy] = useState(false)
  const prevPhase = useRef(null)

  const refresh = useCallback(() => syncStatus().then(setStatus).catch(setError), [])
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
      onFinished?.()
    }
  }, [phase, onFinished])

  async function start() {
    setBusy(true); setError(null); setMsg('')
    try {
      const r = await requestSync()
      setMsg(r?.message || 'بدأت المزامنة')
      await refresh()
    } catch (e) {
      setError(e)
    } finally {
      setBusy(false)
    }
  }

  const run = status?.lastRun
  return (
    <section className="card sync">
      <div className="sync-head">
        <div>
          <h2>مزامنة التكلفة من Odoo</h2>
          <div className="muted small">
            {phase === 'running' && <><span className="spinner inline" /> جاري التحديث الآن… (بدأ {dateTime(run.started_at)})</>}
            {phase === 'queued' && <><span className="spinner inline" /> تم الطلب — التحديث هيبدأ خلال لحظات</>}
            {phase === 'idle' && (run
              ? <>آخر تحديث: {dateTime(run.finished_at || run.started_at)} — {run.status === 'completed'
                  ? `${run.counts?.cost_updated ?? 0} تكلفة جديدة، ${run.counts?.review ?? 0} تحتاج مراجعة`
                  : run.status === 'failed' ? 'فشل' : ''}</>
              : 'لم يتم أي تحديث بعد')}
            {phase === 'stuck' && 'تم إرسال طلب لكن التحديث ما بدأش — راجع صفحة Actions على GitHub'}
          </div>
          {phase === 'idle' && run?.status === 'failed' && run.error_message && <div className="small warn-text">{run.error_message}</div>}
        </div>
        {can(profile, 'sync_catalog') && (
          <button className="btn btn-primary" onClick={start} disabled={busy || active}>
            {active ? 'جاري المزامنة…' : busy ? '…' : 'مزامنة الآن'}
          </button>
        )}
      </div>
      <ErrorBox error={error} />
      {msg && <Notice>{msg}</Notice>}
      <div className="muted small">التحديث بيشتغل كمان تلقائيًا كل يوم الصبح بعد مزامنة نون. Odoo بيتقرا بس — مفيش أي تعديل فيه.</div>
    </section>
  )
}
