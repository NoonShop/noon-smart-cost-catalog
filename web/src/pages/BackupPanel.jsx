import { useCallback, useEffect, useState } from 'react'
import { backupStatus, requestBackup } from '@api'
import { dateTime } from '../lib/format.js'
import { ErrorBox, Notice } from '../ui.jsx'
import './SyncPanel.css'

const POLL_MS = 8000

function size(bytes) {
  if (!bytes) return ''
  const mb = bytes / 1048576
  return mb >= 1 ? `${mb.toFixed(1)} ميجا` : `${Math.max(1, Math.round(bytes / 1024))} كيلو`
}

/** Database backup: last backup + "نسخة احتياطية الآن" (admins only). */
export default function BackupPanel({ profile }) {
  const [last, setLast] = useState(null)
  const [error, setError] = useState(null)
  const [msg, setMsg] = useState('')
  const [busy, setBusy] = useState(false)

  const refresh = useCallback(() => backupStatus().then(setLast).catch(setError), [])
  useEffect(() => { refresh() }, [refresh])

  const active = last && (last.status === 'requested' || last.status === 'running')
  useEffect(() => {
    if (!active) return undefined
    const t = setInterval(refresh, POLL_MS)
    return () => clearInterval(t)
  }, [active, refresh])
  useEffect(() => { if (!active) setMsg('') }, [active])

  if (!profile || profile.role !== 'admin' || !profile.active) return null

  async function start() {
    setBusy(true); setError(null); setMsg('')
    try {
      const r = await requestBackup()
      setMsg(r?.message || 'بدأت النسخة الاحتياطية')
      await refresh()
    } catch (e) {
      setError(e)
    } finally {
      setBusy(false)
    }
  }

  return (
    <section className="card sync">
      <div className="sync-head">
        <div>
          <h2>النسخة الاحتياطية</h2>
          <div className="muted small">
            {!last && 'لسه ما اتعملتش أي نسخة'}
            {last?.status === 'requested' && <><span className="spinner inline" /> تم الطلب — النسخة هتبدأ خلال لحظات</>}
            {last?.status === 'running' && <><span className="spinner inline" /> جاري عمل النسخة… (بدأت {dateTime(last.started_at)})</>}
            {last?.status === 'success' && <>
              آخر نسخة: {dateTime(last.finished_at)} — {size(last.size_bytes)}
              {last.on_drive ? ' — ✅ على Google Drive' : ' — ⚠️ على GitHub بس'}
            </>}
            {last?.status === 'failed' && <>آخر محاولة فشلت ({dateTime(last.finished_at || last.requested_at)})</>}
          </div>
          {last?.status === 'failed' && last.message && <div className="small warn-text">{last.message}</div>}
          {last?.status === 'success' && !last.on_drive && <div className="small warn-text">{last.message}</div>}
        </div>
        <button className="btn btn-primary" onClick={start} disabled={busy || active}>
          {active ? 'جاري النسخ…' : busy ? '…' : 'نسخة احتياطية الآن'}
        </button>
      </div>
      <ErrorBox error={error} />
      {msg && <Notice>{msg}</Notice>}
      <div className="muted small">
        بتتعمل تلقائيًا كل يوم 11:31 بالليل، مشفّرة، على Google Drive: آخر 7 نسخ يومية وآخر نسخة أسبوعية، والقديم بيتمسح لوحده.
      </div>
    </section>
  )
}
