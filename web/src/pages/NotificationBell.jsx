import { useEffect, useRef, useState } from 'react'
import { notifyList, notifySeen } from '@api'
import { go } from '../ui.jsx'
import { kickPush } from '../lib/app.js'
import { ago } from '../lib/team.js'
import './NotificationBell.css'

const POLL_MS = 60 * 1000

// The bell: the notifications the database keeps for me (0051) — the same ones the e-mails come from.
// A notification closes by itself when the thing is done; the closed ones stay faded for 3 days.
// app: جوه تطبيق BeCare بتظهر إشعارات الموظف بس (شؤون الموظفين ومهامه)، والباقي على الموقع.
export default function NotificationBell({ profile, app = false, top = false }) {
  const [list, setList] = useState(null)
  const [open, setOpen] = useState(false)
  const [perm, setPerm] = useState(() => (typeof Notification === 'undefined' ? 'none' : Notification.permission))
  const shown = useRef(null)
  const box = useRef(null)

  const load = () => { kickPush(); return notifyList().then(setList).catch(() => {}) }
  useEffect(() => {
    let stop = false
    const tick = () => { if (!stop && document.visibilityState !== 'hidden') load() }
    load()
    const t = setInterval(tick, POLL_MS)
    const onVis = () => document.visibilityState === 'visible' && load()
    document.addEventListener('visibilitychange', onVis)
    return () => { stop = true; clearInterval(t); document.removeEventListener('visibilitychange', onVis) }
  }, [profile.id])

  useEffect(() => {
    if (!open) return
    const onDoc = (e) => { if (box.current && !box.current.contains(e.target)) setOpen(false) }
    const onKey = (e) => e.key === 'Escape' && setOpen(false)
    const onNav = () => setOpen(false)   // another page: the list closes
    document.addEventListener('mousedown', onDoc); document.addEventListener('keydown', onKey); window.addEventListener('hashchange', onNav)
    return () => { document.removeEventListener('mousedown', onDoc); document.removeEventListener('keydown', onKey); window.removeEventListener('hashchange', onNav) }
  }, [open])

  const items = (list || []).filter((x) => !app || /^(hr|team)(\/|$|\?)/.test(x.link || ''))
  const unread = items.filter((x) => x.open && !x.seen)

  // a browser notification for each new instant one that arrives while the site is open
  useEffect(() => {
    if (!list) return
    const ids = new Set(items.map((x) => `${x.id}:${x.at}`))
    if (shown.current && perm === 'granted') {
      for (const x of unread) if (!shown.current.has(`${x.id}:${x.at}`) && x.timing === 'instant') {
        try { new Notification(x.title, { body: x.body || '', tag: String(x.id), lang: 'ar', dir: 'rtl' }) } catch { /* not allowed here */ }
      }
    }
    shown.current = ids
  }, [list])   // eslint-disable-line react-hooks/exhaustive-deps

  async function openOne(x) {
    setOpen(false)
    if (!x.seen) { try { await notifySeen([x.id]) } catch { /* still go */ } load() }
    if (x.link) go(x.link)
  }
  async function seenAll() {
    try { await notifySeen(app ? unread.map((x) => x.id) : null) } catch { /* ignore */ }
    load()
  }
  async function askPermission() {
    try { setPerm(await Notification.requestPermission()) } catch { setPerm('denied') }
  }
  const tone = (x) => (!x.open ? 'done' : x.urgent ? 'bad' : x.timing === 'instant' ? 'info' : 'warn')

  return (
    <div className={top ? 'bell top' : 'bell'} ref={box}>
      <button type="button" className="bell-btn" onClick={() => setOpen(!open)} aria-expanded={open} aria-label={`الإشعارات${unread.length ? `: ${unread.length} جديد` : ''}`} title="الإشعارات">
        <svg width="18" height="18" viewBox="0 0 24 24" aria-hidden="true" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
          <path d="M6 8a6 6 0 1 1 12 0c0 7 3 9 3 9H3s3-2 3-9" /><path d="M10.3 21a1.94 1.94 0 0 0 3.4 0" /></svg>
        {unread.length > 0 && <span className="bell-n">{unread.length > 9 ? '9+' : unread.length}</span>}
      </button>
      {open && (
        <div className="bell-panel" role="dialog" aria-label="الإشعارات">
          <div className="bell-head"><b>الإشعارات</b>
            <span className="row-gap">
              {unread.length > 0 && <button type="button" className="btn-link small" onClick={seenAll}>علّم الكل مقروء</button>}
              {perm === 'default' && <button type="button" className="btn-link small" onClick={askPermission}>فعّل إشعارات المتصفح</button>}
            </span>
          </div>
          {!list ? <p className="muted small bell-empty">بحمّل…</p> : items.length === 0 ? <p className="muted small bell-empty">{app ? 'مفيش حاجة جديدة.' : 'مفيش حاجة جديدة. اللي محتاج تتصرف فيه هيظهر هنا ويوصلك على الإيميل.'}</p> : (
            <ul>
              {items.map((x) => (
                <li key={x.id}>
                  <button type="button" className={`bell-item t-${tone(x)}${x.open && !x.seen ? ' unread' : ''}${x.open ? '' : ' closed'}`} onClick={() => openOne(x)}>
                    <span className="bell-text">{x.title}</span>
                    {x.body && <span className="bell-body small">{x.body}</span>}
                    <span className="muted small">{x.open ? '' : 'اتحلت · '}{ago(x.at)}</span>
                  </button>
                </li>
              ))}
            </ul>
          )}
          {!app && <div className="bell-foot">
            <button type="button" className="btn btn-sm" onClick={() => { setOpen(false); go('team') }}>مهام الفريق</button>
            <button type="button" className="btn btn-sm btn-ghost" onClick={() => { setOpen(false); go('settings/notify') }}>إعدادات الإشعارات</button>
          </div>}
        </div>
      )}
    </div>
  )
}
