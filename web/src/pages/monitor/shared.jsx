// Shared bits of the «متابعة الأجهزة» pages: Cairo dates and times, minute states, screenshots.
import { useEffect, useState } from 'react'
import { monitor } from '@api'
import { errorText } from '../../lib/format.js'

const TZ = 'Africa/Cairo'
const isoDay = new Intl.DateTimeFormat('en-CA', { timeZone: TZ, year: 'numeric', month: '2-digit', day: '2-digit' })
const hm = new Intl.DateTimeFormat('en-GB', { timeZone: TZ, hour: '2-digit', minute: '2-digit', hour12: false })
const dayName = new Intl.DateTimeFormat('ar-EG-u-nu-latn', { timeZone: 'UTC', weekday: 'long', day: 'numeric', month: 'long' })
const dayShort = new Intl.DateTimeFormat('ar-EG-u-nu-latn', { timeZone: 'UTC', weekday: 'short', day: 'numeric', month: 'numeric' })
const ago = new Intl.RelativeTimeFormat('ar-EG-u-nu-latn', { numeric: 'auto' })

/** today in Cairo, as YYYY-MM-DD */
export const cairoToday = () => isoDay.format(new Date())
/** YYYY-MM-DD ± n days */
export const addDays = (d, n) => {
  const x = new Date(`${d}T12:00:00Z`)
  x.setUTCDate(x.getUTCDate() + n)
  return x.toISOString().slice(0, 10)
}
export function weekStart(d) {   // Saturday (the Egyptian week)
  const dow = new Date(`${d}T12:00:00Z`).getUTCDay()
  return addDays(d, -((dow + 1) % 7))
}
export const monthStart = (d) => `${d.slice(0, 8)}01`
export const dayLabel = (d) => (d ? dayName.format(new Date(`${d}T12:00:00Z`)) : '—')
export const dayShortLabel = (d) => (d ? dayShort.format(new Date(`${d}T12:00:00Z`)) : '—')
/** a timestamp as HH:MM Cairo time */
export const clock = (v) => (v ? hm.format(new Date(v)) : '—')
/** minutes as «3س 20د» */
export function dur(min) {
  if (min === null || min === undefined) return '—'
  const m = Math.round(Number(min))
  if (m < 60) return `${m} د`
  return `${Math.floor(m / 60)} س ${String(m % 60).padStart(2, '0')} د`
}
export function since(v) {
  if (!v) return 'لم يتصل بعد'
  const s = (new Date(v).getTime() - Date.now()) / 1000
  if (s > -90) return 'الآن'
  if (s > -3600) return ago.format(Math.round(s / 60), 'minute')
  if (s > -86400) return ago.format(Math.round(s / 3600), 'hour')
  return ago.format(Math.round(s / 86400), 'day')
}
export const pct = (v) => (v === null || v === undefined ? '—' : `${v}%`)

// what a minute was (database 0076): the same words everywhere
export const STATE = {
  active: { label: 'شغّال', tone: 'ok' },
  idle: { label: 'خامل', tone: 'warn' },
  suspicious: { label: 'حركة مشبوهة', tone: 'bad' },
  locked: { label: 'مقفول', tone: 'muted' },
  break: { label: 'استراحة', tone: 'info' },
  away: { label: 'شغل بعيد عن الجهاز', tone: 'info' },
  offline: { label: 'مش متصل', tone: 'muted' },
  no_device: { label: 'مفيش جهاز', tone: 'muted' },
}
export function StateBadge({ state }) {
  const s = STATE[state] || { label: state, tone: 'muted' }
  return <span className={`badge badge-${s.tone}`}><i className={`mon-dot mon-${state}`} aria-hidden="true" />{s.label}</span>
}

// what the agent reports (agent/crates/raqeeb-service, raqeeb-collector)
export const EVENT = {
  enrolled: ['تم تسجيل الجهاز', 'ok'],
  logon: ['تسجيل دخول ويندوز', 'muted'],
  update_started: ['بدأ تحديث البرنامج', 'muted'],
  update_ok: ['تم تحديث البرنامج', 'ok'],
  update_failed: ['فشل التحديث', 'warn'],
  update_rejected: ['رفض تحديث توقيعه غلط', 'bad'],
  update_rollback: ['رجوع لنسخة سابقة', 'warn'],
  collector_exit: ['جامع البيانات وقف (اتشغل تاني)', 'warn'],
  collector_hung: ['جامع البيانات علّق (اتشغل تاني)', 'warn'],
  guard_started_service: ['الخدمة كانت واقفة والحارس شغّلها', 'bad'],
  service_reenabled: ['حد عطّل الخدمة واترجعت', 'bad'],
  hook_reset: ['إعادة تركيب متابعة الماوس والكيبورد', 'muted'],
  capture_failed: ['فشل لقطة الشاشة', 'warn'],
  screenshot_skipped: ['لقطة اتلغت (الجهاز مقفول أو خامل)', 'muted'],
  screenshots_dropped: ['لقطات اتمسحت لأن الجهاز كان أوفلاين كتير', 'warn'],
  screenshot_asked: ['لقطة بطلب من المدير', 'muted'],
  uninstall: ['إزالة البرنامج بأمر من المدير', 'bad'],
  clock_skew: ['ساعة الجهاز اتغيّرت', 'warn'],
  break_start: ['بدأ استراحة', 'muted'],
  break_end: ['خلّص الاستراحة', 'muted'],
  away_asked: ['اتسأل «كنت فين؟»', 'muted'],
  away_explained: ['جاوب «كنت فين؟»', 'muted'],
}
export const eventLabel = (k) => EVENT[k]?.[0] || k
export const eventTone = (k) => EVENT[k]?.[1] || 'muted'

export const COMMAND = {
  screenshot_now: 'لقطة شاشة دلوقتي',
  resend_config: 'إعادة إرسال الإعدادات',
  restart_collector: 'إعادة تشغيل جامع البيانات',
  update_now: 'تحديث دلوقتي',
  upload_logs: 'ابعت السجلات',
  uninstall: 'إزالة البرنامج',
}

/** what the agent costs the PC: service + collector (heartbeat `health`, database 0079) */
export function agentCost(h) {
  if (!h || h.svc_mb === undefined || h.svc_mb === null) return null
  const mem = Math.round(((h.svc_mb || 0) + (h.col_mb || 0)) * 10) / 10
  const cpu = h.svc_cpu === undefined || h.svc_cpu === null ? null : Math.round(((h.svc_cpu || 0) + (h.col_cpu || 0)) * 10) / 10
  return { mem, cpu }
}
/** the pilot's promise: under ~60 MB and ~2 % CPU on an old PC */
export const costTone = (mem, cpu) => (mem > 120 || cpu > 5 ? 'bad' : mem > 60 || cpu > 2 ? 'warn' : 'ok')
export const mbText = (mb) => (mb === null || mb === undefined ? '—' : mb >= 1024 ? `${Math.round(mb / 102.4) / 10} جيجا` : `${Math.round(mb)} ميجا`)

/** a screenshot fetched with the viewer's token (an object URL, freed on unmount) */
export function useShot(id, full = false, enabled = true) {
  const [s, setS] = useState({ url: null, error: null })
  useEffect(() => {
    if (!id || !enabled) return undefined
    let url = null; let live = true
    setS({ url: null, error: null })
    monitor.shotUrl(id, full)
      .then((u) => { url = u; if (live) setS({ url: u, error: null }); else URL.revokeObjectURL(u) })
      .catch((e) => live && setS({ url: null, error: e }))
    return () => { live = false; if (url) URL.revokeObjectURL(url) }
  }, [id, full, enabled])
  return s
}

/** thumbnail that loads once it scrolls into view */
export function ShotThumb({ shot, onOpen }) {
  const [el, setEl] = useState(null)
  const [seen, setSeen] = useState(false)
  useEffect(() => {
    if (!el || seen) return undefined
    const io = new IntersectionObserver(([e]) => { if (e.isIntersecting) setSeen(true) }, { rootMargin: '200px' })
    io.observe(el)
    return () => io.disconnect()
  }, [el, seen])
  const { url, error } = useShot(shot.id, false, seen)
  return (
    <button type="button" ref={setEl} className="mon-shot" onClick={() => onOpen(shot)} title={shot.title || ''}>
      <span className="mon-shot-img" style={{ aspectRatio: shot.w && shot.h ? `${shot.w} / ${shot.h}` : '16 / 9' }}>
        {url ? <img src={url} alt={`لقطة ${clock(shot.at)}`} /> : <span className="muted small">{error ? errorText(error) : '…'}</span>}
      </span>
      <span className="mon-shot-cap">
        <b>{clock(shot.at)}</b>
        {shot.employee && <span>{shot.employee}</span>}
        {shot.state && <StateBadge state={shot.state} />}
        {shot.same_as_before && <span className="badge badge-bad" title="نفس الصورة اللي قبلها بالظبط — ممكن الشاشة متجمدة أو فيه حاجة بتزوّر">متكررة</span>}
        {shot.black && <span className="badge badge-muted">سودا</span>}
      </span>
      {shot.app && <span className="mon-shot-app">{shot.app}</span>}
    </button>
  )
}

/** full-size viewer; opening it is written to the audit log */
export function ShotViewer({ shots, index, onIndex, onClose }) {
  const shot = shots[index]
  const { url, error } = useShot(shot?.id, true)
  useEffect(() => {
    const on = (e) => {
      if (e.key === 'Escape') onClose()
      // RTL: the left arrow goes forward
      if (e.key === 'ArrowLeft' && index < shots.length - 1) onIndex(index + 1)
      if (e.key === 'ArrowRight' && index > 0) onIndex(index - 1)
    }
    window.addEventListener('keydown', on)
    return () => window.removeEventListener('keydown', on)
  }, [index, shots.length, onIndex, onClose])
  if (!shot) return null
  return (
    <div className="mon-viewer" role="dialog" aria-modal="true" aria-label="لقطة شاشة" onClick={onClose}>
      <div className="mon-viewer-bar" onClick={(e) => e.stopPropagation()}>
        <b>{shot.employee || ''} — {clock(shot.at)}</b>
        <span className="muted">{shot.app || ''} {shot.title ? `· ${shot.title}` : ''}</span>
        <span className="muted small">فتح اللقطة بالحجم الكامل بيتسجل في سجل التدقيق</span>
        <span className="mon-viewer-nav">
          <button className="btn btn-sm" disabled={index <= 0} onClick={() => onIndex(index - 1)}>→ السابقة</button>
          <span className="small">{index + 1} / {shots.length}</span>
          <button className="btn btn-sm" disabled={index >= shots.length - 1} onClick={() => onIndex(index + 1)}>التالية ←</button>
          <button className="btn btn-sm btn-ghost" onClick={onClose}>إغلاق ✕</button>
        </span>
      </div>
      <div className="mon-viewer-body" onClick={(e) => e.stopPropagation()}>
        {url ? <img src={url} alt={`لقطة ${clock(shot.at)}`} /> : <span className="mon-viewer-wait">{error ? errorText(error) : 'جاري التحميل…'}</span>}
      </div>
    </div>
  )
}

/** a list of screenshots with the viewer */
export function ShotGrid({ shots }) {
  const [open, setOpen] = useState(-1)
  return (
    <>
      <div className="mon-shots">
        {shots.map((s, i) => <ShotThumb key={s.id} shot={s} onOpen={() => setOpen(i)} />)}
      </div>
      {open >= 0 && <ShotViewer shots={shots} index={open} onIndex={setOpen} onClose={() => setOpen(-1)} />}
    </>
  )
}
