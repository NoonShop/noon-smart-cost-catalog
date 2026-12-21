// Work items by section (0050): labels, deadlines, which section fits which list.
import { addWorkHours } from './team.js'

export const ITEM_STATUS = {
  queue: 'في الطابور', todo: 'جديد', doing: 'شغال عليه', hold: 'انتظار', checking: 'قيد التحقق', waiting: 'فترة انتظار', review: 'للمراجعة',
  confirmed: 'اتأكد', closed: 'اتقفل',
}
export const OPEN = ['queue', 'todo', 'doing', 'hold', 'checking', 'waiting', 'review']
export const SUBMITTED = ['checking', 'waiting', 'review']

// how a finished item ended (0096) — counts in the KPI
export const OUTCOME = {
  verified: ['اتأكد من نون', 'g'], unreviewed: ['اتقفل بدون مراجعة من نون', 'w'], approved: ['اعتمده المراجع', 'g'],
  improved: ['اتحسّن', 'g'], not_improved: ['ما اتحسّنش', 'r'], closed: ['اتقفل يدوي', ''],
}
export const isOpenItem = (i) => OPEN.includes(i.status)
export const isMineActive = (i) => ['todo', 'doing', 'hold'].includes(i.status)

export const CHECK_LABEL = {
  listing: 'الموقع بيتأكد إن المنتج Live ومفيش أسباب رفض',
  content: 'الموقع بيتأكد إن أخطاء المحتوى اختفت من فحص نون',
  images: 'الموقع بيتأكد إن مشاكل الصور اختفت من فحص نون',
  price: 'الموقع بيتأكد إن السعر اتغير والربح قد الهدف أو قد السعر المطلوب',
  buybox: 'الموقع بيتأكد إن الـ Buy Box رجع 100%',
  restock: 'الموقع بيتأكد إن الكمية وصلت مستودع نون في Odoo',
  liquidation: 'الموقع بيتأكد إن السعر نزل لسعر التصفية أو المخزون اتسحب',
  cost: 'الموقع بيتأكد إن التكلفة اتسجلت والمنتج اتطابق',
  sales: 'بعد التسليم بيستنى فترة الانتظار ويقارن المبيعات قبل وبعد',
  human: 'حد من الإدارة بيراجعه ويعتمده',
}

export const EVENT_TEXT = {
  created: 'اتبعت', take: 'خده من الطابور', assign: 'اتوزّع', unassign: 'رجع للطابور', auto_assign: 'وزّعته قاعدة',
  start: 'بدأ', hold: 'انتظار', resume: 'كمّل', submit: 'سلّم', notmine: 'قال مش قسمي', confirmed: 'فحص الليل: اتأكد',
  approve: 'اتعتمد', return: 'رجع', escalated: 'رجع للمرة التالتة — للمشرف', to_review: 'راح للمراجعة البشرية',
  close: 'اتقفل', reopen: 'اتفتح تاني', comment: 'تعليق',
  bounced: 'رجع: نون ما اتغيّرش', unreviewed: 'اتقفل بدون مراجعة من نون', improved: 'اتحسّن بعد فترة الانتظار',
  not_improved: 'ما اتحسّنش بعد فترة الانتظار', audit_ok: 'العينة الأسبوعية: سليم', audit_bad: 'العينة الأسبوعية: مش سليم',
}

// the deadline: the due date, else the section's work hours from when the current attempt started (+ time on hold)
export function itemDeadline(i, section) {
  const start = Date.parse(i.cycle_start || i.assigned_at || i.created_at)
  const base = i.due_at ? Date.parse(i.due_at) : addWorkHours(start, section?.sla_hours || 16)
  const held = Number(i.held_ms || 0) + (i.hold_at ? Math.max(0, Date.now() - Date.parse(i.hold_at)) : 0)
  return base + held
}
export const itemLate = (i, section) => ['todo', 'doing'].includes(i.status) && Date.now() > itemDeadline(i, section)

// the section a list suggests (by section code)
export const SOURCE_SECTION = {
  liquidation: 'liquidation', cost_alerts: 'price', campaign: 'price', profit: 'price', restock: 'restock', stock: 'liquidation',
  shortage: 'restock', ads: 'ads', new_not_live: 'rejection', new_buy_box: 'buybox', new_price: 'price', new_no_visits: 'ads',
  new_no_conversion: 'conversion', product: null, catalog: null, check: null,
}

export const STAG_LABEL = { high: 'ركود عالي', medium: 'ركود متوسط', low: 'ركود خفيف', none: 'مش راكد' }

export const msText = (ms) => {
  if (ms == null) return '—'
  const m = Math.round(Number(ms) / 60000)
  if (m < 60) return `${m} د`
  const h = m / 60
  return h < 10 ? `${h.toFixed(1)} س` : `${Math.round(h)} س`
}
export const pct = (a, b) => (b ? `${Math.round((a / b) * 100)}%` : '—')

// spread items over people by who has the fewest open items (the «وزّع بالتساوي» button)
export function spreadEvenly(itemIds, people, openCount) {
  const load = Object.fromEntries(people.map((p) => [p, openCount(p)]))
  const plan = {}
  for (const id of itemIds) {
    const p = people.reduce((a, b) => (load[b] < load[a] ? b : a), people[0])
    ;(plan[p] = plan[p] || []).push(id)
    load[p]++
  }
  return plan
}
