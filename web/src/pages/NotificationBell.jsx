import { useEffect, useMemo, useRef, useState } from 'react'
import { teamTasks, teamMembers, teamItems, teamSectionsInfo } from '@api'
import { go } from '../ui.jsx'
import { isLate, isScheduled, ago, deadlineOf } from '../lib/team.js'
import './NotificationBell.css'

const POLL_MS = 2 * 60 * 1000
const key = (uid) => `teamNotif.seen.${uid}`
const lsGet = (k) => { try { return window.localStorage.getItem(k) } catch { return null } }
const lsSet = (k, v) => { try { window.localStorage.setItem(k, v) } catch { /* private mode */ } }

// What concerns me in the team tasks: sent to me, returned to me, waiting my review, finished / commented by others,
// and my late tasks. Built from the tasks list every 2 minutes while the site is open.
function notificationsFor(me, tasks, name) {
  const out = []
  for (const t of tasks) {
    const ev = t.events || []
    if (t.to_user === me && !isScheduled(t)) {
      const got = [...ev].reverse().find((e) => (e.kind === 'created' || e.kind === 'reassign' || e.kind === 'send_now') && e.actor !== me)
      if (got && t.status === 'new') out.push({ id: `new-${t.id}-${got.id}`, at: t.send_at && got.kind === 'created' ? t.send_at : got.created_at, task: t, tone: t.urgent ? 'bad' : 'info',
        text: `${name(got.actor)} بعتلك مهمة${t.urgent ? ' عاجلة' : ''}: ${t.type}` })
      for (const e of ev) if (e.kind === 'return' && e.actor !== me) out.push({ id: `ret-${e.id}`, at: e.created_at, task: t, tone: 'warn', text: `${name(e.actor)} رجّعلك مهمة للتعديل: ${e.body || t.type}` })
      if (isLate(t)) out.push({ id: `late-${t.id}`, at: new Date(deadlineOf(t)).toISOString(), task: t, tone: 'bad', sticky: true, text: `مهمة متأخرة عندك: ${t.type}` })
    }
    if (t.from_user === me && t.status === 'review') {
      const e = [...ev].reverse().find((x) => x.kind === 'submit')
      out.push({ id: `rev-${t.id}-${e?.id}`, at: e?.created_at || t.status_at, task: t, tone: 'warn', text: `${name(t.to_user)} سلّم مهمة للمراجعة: ${t.type}` })
    }
    for (const e of ev) {
      if (e.actor === me) continue
      if (t.from_user === me && (e.kind === 'done' || e.kind === 'auto_done')) out.push({ id: `done-${e.id}`, at: e.created_at, task: t, tone: 'ok', text: `${e.actor ? name(e.actor) : 'النظام'} خلّص المهمة اللي بعتها: ${t.type}` })
      if (e.kind === 'comment' && (t.from_user === me || t.to_user === me)) out.push({ id: `c-${e.id}`, at: e.created_at, task: t, tone: 'info', text: `${name(e.actor)} علّق على «${t.type}»: ${e.body}` })
    }
  }
  return out.sort((a, b) => b.at.localeCompare(a.at)).slice(0, 40)
}

// work items: items handed to me (one line per section), items returned to me, and my sections' review queue
function workNotifications(me, items, info) {
  if (!items || !info) return []
  const secName = (id) => info.sections.find((s) => s.id === id)?.name || 'قسم'
  const sup = new Set(info.me?.supervises || [])
  const out = []
  const fresh = {}
  for (const i of items) {
    if (i.assignee !== me) continue
    if (i.status === 'todo' && !i.returned && i.assigned_at) (fresh[i.section_id] = fresh[i.section_id] || []).push(i)
    if (i.returned && ['todo', 'doing'].includes(i.status) && i.checked_at) {
      out.push({ id: `wret-${i.id}-${i.attempt}`, at: i.checked_at, go: 'team/mine', tone: 'warn', text: `رجعلك ${i.sku} في «${secName(i.section_id)}»: ${i.result || ''}` })
    }
  }
  for (const [sid, list] of Object.entries(fresh)) {
    const at = list.map((i) => i.assigned_at).sort().pop()
    out.push({ id: `wnew-${sid}-${at}`, at, go: 'team/mine', tone: list.some((i) => i.urgent) ? 'bad' : 'info', text: `عندك ${list.length} بند في «${secName(Number(sid))}»` })
  }
  const review = items.filter((i) => i.status === 'review' && sup.has(i.section_id))
  if (review.length) out.push({ id: 'wrev', at: review.map((i) => i.submitted_at || i.created_at).sort().pop(), go: 'team/distribute', tone: 'warn', sticky: true, text: `${review.length} بند مستني مراجعتك` })
  return out
}

export default function NotificationBell({ profile }) {
  const [tasks, setTasks] = useState(null)
  const [people, setPeople] = useState([])
  const [work, setWork] = useState({ items: null, info: null })
  const [open, setOpen] = useState(false)
  const [seen, setSeen] = useState(() => lsGet(key(profile.id)) || new Date(Date.now() - 864e5).toISOString())
  const [perm, setPerm] = useState(() => (typeof Notification === 'undefined' ? 'unsupported' : Notification.permission))
  const shown = useRef(null)
  const box = useRef(null)

  useEffect(() => {
    let stop = false
    const load = () => {
      Promise.all([teamTasks(30), teamMembers()]).then(([t, m]) => { if (!stop) { setTasks(t); setPeople(m) } }).catch(() => {})
      Promise.all([teamItems(14), teamSectionsInfo()]).then(([i, s]) => { if (!stop) setWork({ items: i, info: s }) }).catch(() => {})
    }
    load()
    const id = window.setInterval(() => { if (document.visibilityState === 'visible') load() }, POLL_MS)
    return () => { stop = true; window.clearInterval(id) }
  }, [])
  useEffect(() => {
    if (!open) return undefined
    const close = (e) => { if (box.current && !box.current.contains(e.target)) setOpen(false) }
    const esc = (e) => { if (e.key === 'Escape') setOpen(false) }
    document.addEventListener('mousedown', close); document.addEventListener('keydown', esc)
    return () => { document.removeEventListener('mousedown', close); document.removeEventListener('keydown', esc) }
  }, [open])

  const name = (id) => people.find((m) => m.id === id)?.name || 'عضو'
  const items = useMemo(() => [...(tasks ? notificationsFor(profile.id, tasks, name) : []), ...workNotifications(profile.id, work.items, work.info)]
    .sort((a, b) => String(b.at).localeCompare(String(a.at))).slice(0, 40), [tasks, people, work, profile.id])   // eslint-disable-line react-hooks/exhaustive-deps
  const unread = items.filter((x) => x.sticky || x.at > seen)

  // a browser notification for anything new since the last check (only while the site is open)
  useEffect(() => {
    if (!tasks) return
    const ids = new Set(items.map((x) => x.id))
    if (shown.current && perm === 'granted') {
      for (const x of items) if (!shown.current.has(x.id) && !x.sticky && x.at > seen) {
        try { new Notification('مهام الفريق', { body: x.text, tag: x.id, lang: 'ar', dir: 'rtl' }) } catch { /* not allowed here */ }
      }
    }
    shown.current = ids
  }, [items])   // eslint-disable-line react-hooks/exhaustive-deps

  function toggle() {
    if (open) { const now = new Date().toISOString(); setSeen(now); lsSet(key(profile.id), now) }
    setOpen(!open)
  }
  function openTask(x) {
    const now = new Date().toISOString(); setSeen(now); lsSet(key(profile.id), now); setOpen(false)
    if (x.go) { go(x.go); return }
    go(`team/tasks?view=${x.task.to_user === profile.id ? 'inbox' : x.task.from_user === profile.id ? 'sent' : 'all'}&open=${x.task.id}&st=${x.task.status === 'done' ? 'done' : x.task.status === 'review' ? 'review' : 'open'}`)
  }
  async function askPermission() {
    try { setPerm(await Notification.requestPermission()) } catch { setPerm('denied') }
  }

  return (
    <div className="bell" ref={box}>
      <button type="button" className="bell-btn" onClick={toggle} aria-expanded={open} aria-label={`الإشعارات${unread.length ? `: ${unread.length} جديد` : ''}`} title="الإشعارات">
        <svg width="18" height="18" viewBox="0 0 24 24" aria-hidden="true" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">
          <path d="M6 8a6 6 0 1 1 12 0c0 7 3 9 3 9H3s3-2 3-9" /><path d="M10.3 21a1.94 1.94 0 0 0 3.4 0" /></svg>
        {unread.length > 0 && <span className="bell-n">{unread.length > 9 ? '9+' : unread.length}</span>}
      </button>
      {open && (
        <div className="bell-panel" role="dialog" aria-label="الإشعارات">
          <div className="bell-head"><b>الإشعارات</b>
            {perm === 'default' && <button type="button" className="btn-link small" onClick={askPermission}>فعّل إشعارات المتصفح</button>}
            {perm === 'granted' && <span className="muted small">إشعارات المتصفح شغالة</span>}
          </div>
          {!tasks ? <p className="muted small bell-empty">بحمّل…</p> : items.length === 0 ? <p className="muted small bell-empty">مفيش حاجة جديدة. أي مهمة تتبعتلك أو ترجعلك هتظهر هنا.</p> : (
            <ul>
              {items.map((x) => (
                <li key={x.id}>
                  <button type="button" className={`bell-item t-${x.tone}${x.sticky || x.at > seen ? ' unread' : ''}`} onClick={() => openTask(x)}>
                    <span className="bell-text">{x.text}</span>
                    <span className="muted small">{x.sticky ? 'المهلة عدّت ' : ''}{ago(x.at)}</span>
                  </button>
                </li>
              ))}
            </ul>
          )}
          <button type="button" className="btn btn-sm btn-block" onClick={() => { setOpen(false); go('team') }}>افتح مهام الفريق</button>
        </div>
      )}
    </div>
  )
}
