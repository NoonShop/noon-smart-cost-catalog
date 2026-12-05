import { useEffect, useState } from 'react'
import { STATUS, errorText } from './lib/format.js'
import './status-info.css'

export function StatusBadge({ status }) {
  const s = STATUS[status] || { label: status, tone: 'muted' }
  return <span className={`badge badge-${s.tone}`}>{s.label}</span>
}

export function Loading({ text = 'جاري التحميل…' }) {
  return <div className="loading"><span className="spinner" />{text}</div>
}

export function ErrorBox({ error, onRetry }) {
  if (!error) return null
  return (
    <div className="alert alert-bad" role="alert">
      {errorText(error)}
      {onRetry && <button className="btn btn-link" onClick={onRetry}>إعادة المحاولة</button>}
    </div>
  )
}

export function Notice({ tone = 'ok', children }) {
  return <div className={`alert alert-${tone}`} role="status">{children}</div>
}

export function Empty({ children }) {
  return <div className="empty">{children}</div>
}

export function Stat({ label, value, tone, onClick }) {
  return (
    <button type="button" className={`stat ${tone ? `stat-${tone}` : ''}`} onClick={onClick} disabled={!onClick}>
      <span className="stat-value">{value}</span>
      <span className="stat-label">{label}</span>
    </button>
  )
}

/** Small hook: run an async loader and keep {data, error, loading, reload}. */
export function useLoad(loader, deps) {
  const [state, setState] = useState({ data: null, error: null, loading: true })
  const [tick, setTick] = useState(0)
  useEffect(() => {
    let alive = true
    setState((s) => ({ ...s, loading: true, error: null }))
    loader()
      .then((data) => alive && setState({ data, error: null, loading: false }))
      .catch((error) => alive && setState({ data: null, error, loading: false }))
    return () => { alive = false }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [...deps, tick])
  return { ...state, reload: () => setTick((t) => t + 1) }
}

export const go = (path) => { window.location.hash = `#/${path}` }

export function canEdit(profile) {
  return profile && (profile.role === 'admin' || profile.role === 'editor')
}

/** Admin: everything. Editor: only the permissions the admin gave them. Viewer: nothing. */
export function can(profile, permission) {
  if (!profile || !profile.active) return false
  if (profile.role === 'admin') return true
  return profile.role === 'editor' && (profile.permissions || []).includes(permission)
}
