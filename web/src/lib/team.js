// Team tasks: labels, the work calendar and "is it late?" (same rules as «لوحة أداء الفريق»).

export const TASK_TYPES = ['سحب وإعادة إضافة', 'إضافة من المستودع', 'منتج جديد', 'تخزين', 'توريد لنون', 'تحديث بيانات', 'متابعة مخزون', 'أخرى']
export const TASK_STATUS = { new: 'جديد', doing: 'شغال عليه', review: 'للمراجعة', done: 'خلص' }
export const HOLD_REASONS = ['مستني المورد', 'مستني بضاعة توصل', 'مستني رد من نون', 'مستني حد في الفريق', 'مستني صور أو بيانات']
// hours of work a job should take when the sender sets no deadline
const SLA_HOURS = { 'سحب وإعادة إضافة': 8, 'إضافة من المستودع': 8, 'منتج جديد': 16, 'تخزين': 4, 'توريد لنون': 24, 'تحديث بيانات': 4, 'متابعة مخزون': 8, 'أخرى': 8 }
export const slaHours = (type) => SLA_HOURS[type] || 8

// work days: every day but Friday, 9:00–17:00 (local time)
const START = 9; const END = 17
const isWorkDay = (d) => d.getDay() !== 5
export function addWorkHours(fromMs, hours) {
  let left = hours * 3600e3
  const d = new Date(fromMs)
  for (let guard = 0; guard < 400 && left > 0; guard++) {
    const dayStart = new Date(d); dayStart.setHours(START, 0, 0, 0)
    const dayEnd = new Date(d); dayEnd.setHours(END, 0, 0, 0)
    if (!isWorkDay(d) || d >= dayEnd) { d.setDate(d.getDate() + 1); d.setHours(START, 0, 0, 0); continue }
    if (d < dayStart) d.setTime(dayStart.getTime())
    const room = dayEnd - d
    if (left <= room) return d.getTime() + left
    left -= room
    d.setDate(d.getDate() + 1); d.setHours(START, 0, 0, 0)
  }
  return d.getTime()
}

// scheduled: sent later (0044) — not on the assignee's list yet, clock not started
export const isScheduled = (t) => !!t.send_at && Date.parse(t.send_at) > Date.now()
const startOf = (t) => Date.parse(t.send_at || t.created_at)

// next work day (not Friday) at 9:00, skipping today
export function nextWorkMorning(fromMs = Date.now(), skip = 1) {
  const d = new Date(fromMs); d.setHours(START, 0, 0, 0)
  let left = skip
  while (left > 0) { d.setDate(d.getDate() + 1); if (isWorkDay(d)) left-- }
  return d.getTime()
}

export const heldMs = (t) => Number(t.held_ms || 0) + (t.hold_at ? Math.max(0, Date.now() - Date.parse(t.hold_at)) : 0)
export function deadlineOf(t) {
  const base = t.due_at ? Date.parse(t.due_at) : addWorkHours(startOf(t), slaHours(t.type))
  return base + heldMs(t)
}
export const isOpen = (t) => (t.status === 'new' || t.status === 'doing') && !isScheduled(t)
export const isLate = (t) => isOpen(t) && !t.hold_at && Date.now() > deadlineOf(t)

const rtf = new Intl.RelativeTimeFormat('ar-u-nu-latn', { numeric: 'auto' })
export function ago(v) {
  if (!v) return ''
  const s = (Date.parse(v) - Date.now()) / 1000; const a = Math.abs(s)
  if (a < 60) return 'دلوقتي'
  if (a < 3600) return rtf.format(Math.round(s / 60), 'minute')
  if (a < 86400) return rtf.format(Math.round(s / 3600), 'hour')
  return rtf.format(Math.round(s / 86400), 'day')
}
export function duration(ms) {
  const m = Math.max(1, Math.round(Math.abs(ms) / 60000))
  if (m < 60) return `${m} دقيقة`
  const h = Math.round(m / 60)
  if (h < 36) return `${h} ساعة`
  return `${Math.round(h / 24)} يوم`
}

// "SKU | qty | price | reason" per line (tabs from Excel work too)
export function parseItems(text) {
  return text.split(/\r?\n/).map((l) => l.trim()).filter(Boolean).map((l) => {
    const p = l.split(/\t|\|/).map((x) => x.trim())
    return { sku: p[0] || '', qty: p[1] || null, price: p[2] || null, reason: p.slice(3).filter(Boolean).join(' ') || null }
  }).filter((x) => x.sku)
}

const whenFmt = new Intl.DateTimeFormat('ar-EG-u-nu-latn', { weekday: 'long', day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' })
export const when = (v) => (v ? whenFmt.format(new Date(v)) : '—')
// a task drafted on another page (e.g. restock → «ابعت للتخزين»), opened in the composer on the tasks page
export function saveTeamDraft(draft) { try { window.sessionStorage.setItem('teamDraft', JSON.stringify(draft)) } catch { /* private mode */ } }
export function takeTeamDraft() {
  try { const v = window.sessionStorage.getItem('teamDraft'); window.sessionStorage.removeItem('teamDraft'); return v ? JSON.parse(v) : null } catch { return null }
}

export function eventText(e, name) {
  switch (e.kind) {
    case 'created': return e.body ? `جدول المهمة لـ ${name(e.to_user)} تتبعت ${when(e.body)}` : `بعت المهمة لـ ${name(e.to_user)}`
    case 'send_now': return 'بعت المهمة المجدولة دلوقتي'
    case 'start': return 'استلمها وبدأ'
    case 'submit': return 'سلّمها للمراجعة'
    case 'done': return 'خلّصها'
    case 'approve': return e.body ? `اعتمدها وقيّمها ${e.body} من 5` : 'اعتمدها'
    case 'rate': return `قيّمها ${e.body} من 5`
    case 'auto_done': return `اتقفلت لوحدها: ${e.body || ''}`
    case 'return': return `رجّعها للتعديل: ${e.body || ''}`
    case 'hold': return `حطها في الانتظار: ${e.body || ''}`
    case 'resume': return `رجّعها للشغل بعد انتظار ${e.body || ''}`
    case 'reassign': return `حوّلها لـ ${name(e.to_user)}`
    case 'reopen': return 'فتحها تاني'
    case 'deleted': return `مسح مهمة: ${e.body || ''}`
    case 'comment': return e.body
    default: return e.kind
  }
}
