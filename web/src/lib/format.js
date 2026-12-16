export const STATUS = {
  not_checked: { label: 'لم يُفحص بعد', tone: 'muted' },
  matched: { label: 'تكلفة معتمدة', tone: 'ok' },
  no_barcode: { label: 'بدون باركود', tone: 'warn' },
  barcode_not_in_odoo: { label: 'الباركود غير موجود في Odoo', tone: 'warn' },
  multiple_odoo_products: { label: 'أكثر من منتج في Odoo', tone: 'warn' },
  no_team_po: { label: 'لا يوجد طلب شراء للفريق', tone: 'warn' },
  ambiguous_po_lines: { label: 'أسعار متعددة في الطلب', tone: 'warn' },
  discount_exceeds_cost: { label: 'الخصم أكبر من التكلفة', tone: 'bad' },
  barcode_changed: { label: 'تغيّر الباركود', tone: 'warn' },
  odoo_error: { label: 'خطأ في قراءة Odoo', tone: 'bad' },
  manual_cost: { label: 'تكلفة يدوية مثبتة', tone: 'ok' },
  matched_outside_team: { label: 'تكلفة من خارج الفريق', tone: 'info' },
}

export const REVIEW_STATUSES = Object.keys(STATUS).filter((s) => !['matched', 'not_checked', 'manual_cost', 'matched_outside_team'].includes(s))

export const CHANGE_TYPE = {
  odoo_refresh: 'تحديث من Odoo',
  manual_quantity: 'تعديل عدد القطع',
  manual_discount: 'تعديل الخصم',
  manual_cost: 'تكلفة يدوية (مثبتة)',
  manual_cost_unlock: 'إلغاء تثبيت التكلفة',
}

export const PRODUCT_FIELD = {
  product_name: 'اسم المنتج', partner_sku: 'Partner SKU', barcode: 'الباركود', category: 'التصنيف', noon_url: 'رابط Noon',
}

// Problems of a product (database: public.product_problems)
export const PROBLEM = {
  review: 'تحتاج مراجعة',
  no_cost: 'بدون تكلفة',
  no_barcode: 'بدون باركود',
  no_noon_price: 'بدون سعر Noon',
  cost_at_or_above_price: 'التكلفة ≥ سعر البيع',
}

// Editor permissions (same keys as the database, migrations 0015 / 0043), in display order, by group
export const PERMISSIONS = [
  ['import', 'استيراد كتالوج Noon', 'الكتالوج'],
  ['sync_catalog', 'مزامنة الكتالوج كله من Odoo', 'الكتالوج'],
  ['sync_product', 'مزامنة منتج واحد', 'الكتالوج'],
  ['edit_details', 'تعديل بيانات المنتج (الاسم، الباركود، …)', 'الكتالوج'],
  ['edit_quantity_discount', 'تعديل عدد القطع والخصم', 'الكتالوج'],
  ['manual_cost', 'التكلفة اليدوية', 'الكتالوج'],
  ['noon_price', 'تعديل سعر Noon', 'الكتالوج'],
  ['team_send', 'يبعت مهام للفريق', 'مهام الفريق'],
  ['team_work', 'يستلم مهام ويشتغل عليها', 'مهام الفريق'],
  ['team_manage', 'يتابع ويدير كل مهام الفريق', 'مهام الفريق'],
  ['monitor_view_all', 'يتابع كل الموظفين (الوقت والحضور)', 'متابعة الأجهزة'],
  ['monitor_view_group', 'يتابع موظفي الأقسام اللي هو مشرف عليها', 'متابعة الأجهزة'],
  ['monitor_screenshots', 'يشوف لقطات الشاشة', 'متابعة الأجهزة'],
  ['monitor_alerts', 'يستلم تنبيهات التلاعب', 'متابعة الأجهزة'],
  ['monitor_manage', 'يدير الأجهزة والموظفين والسياسات', 'متابعة الأجهزة'],
]
export const ALL_PERMISSIONS = PERMISSIONS.map(([k]) => k)
// what «تحديد الكل» / a new editor gets: the monitoring permissions are always given one by one
export const DEFAULT_EDITOR_PERMISSIONS = ALL_PERMISSIONS.filter((k) => !k.startsWith('monitor_'))
export const MONITOR_PERMISSIONS = ALL_PERMISSIONS.filter((k) => k.startsWith('monitor_'))

export const PRICE_SOURCE = { excel: 'Excel', api: 'Noon API', manual: 'يدوي' }
export const ROLE = { admin: 'مدير', editor: 'محرر', viewer: 'مشاهد' }
export const DISCOUNT_TYPE = { percent: 'نسبة %', fixed: 'مبلغ ثابت' }

const num = new Intl.NumberFormat('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })
const dateFmt = new Intl.DateTimeFormat('ar-EG-u-nu-latn', { dateStyle: 'medium', timeStyle: 'short' })
const dayFmt = new Intl.DateTimeFormat('ar-EG-u-nu-latn', { dateStyle: 'medium' })

export const money = (v) => (v === null || v === undefined || v === '' ? '—' : `${num.format(Number(v))} ر.س`)
export const plain = (v) => (v === null || v === undefined || v === '' ? '—' : num.format(Number(v)))
export const dateTime = (v) => (v ? dateFmt.format(new Date(v)) : '—')
export const day = (v) => (v ? dayFmt.format(new Date(v)) : '—')

export function discountText(p) {
  if (p.discount_value === null || p.discount_value === undefined) return '—'
  return p.discount_type === 'percent' ? `${Number(p.discount_value)}%` : money(p.discount_value)
}

export function errorText(err) {
  if (!err) return ''
  const msg = err.message || String(err)
  if (/Failed to fetch|NetworkError/i.test(msg)) return 'تعذر الاتصال بالخادم — تأكد من الإنترنت وحاول مرة أخرى'
  if (/Invalid login credentials/i.test(msg)) return 'البريد أو كلمة المرور غير صحيحة'
  if (/Email not confirmed/i.test(msg)) return 'لازم تأكد بريدك الإلكتروني الأول من الرسالة اللي وصلتك'
  if (/User already registered/i.test(msg)) return 'البريد ده مسجل بالفعل — جرّب تسجيل الدخول'
  if (/Password should be/i.test(msg)) return 'كلمة المرور قصيرة — استخدم 8 حروف أو أكثر'
  return msg
}

// ---------------------------------------------------------------- Noon (daily sync, database 0020–0022)
// Items of a product's Noon history (like "سجل المنتج" in Noon Seller Center)
export const NOON_FIELD = {
  price: 'السعر', sale_price: 'سعر العرض', sale_start: 'بداية العرض', sale_end: 'نهاية العرض',
  is_active: 'التفعيل', noon_status: 'حالة نون', title: 'الاسم على نون', brand: 'الماركة', family: 'الفئة',
  listed: 'الظهور في كتالوج نون', stock: 'مخزون FBN', buy_box: 'الـ Buy Box',
  live: 'Live على نون', noon_issues: 'سبب المشكلة على نون',
}
export const NOON_FIELD_GROUPS = [
  ['', 'الكل'],
  ['price', 'السعر والعروض', ['price', 'sale_price', 'sale_start', 'sale_end']],
  ['status', 'الحالة والظهور والمشاكل', ['is_active', 'noon_status', 'listed', 'live', 'noon_issues']],
  ['stock', 'المخزون', ['stock']],
  ['buy_box', 'الـ Buy Box', ['buy_box']],
  ['details', 'الاسم والماركة والفئة', ['title', 'brand', 'family']],
]
export const BUY_BOX = {
  winning: 'صاحب الـ Buy Box', partial: 'متقاسم الـ Buy Box', lost: 'خسران الـ Buy Box', none: 'مفيش بيانات Buy Box',
}
export const BUY_BOX_TONE = { winning: 'ok', partial: 'warn', lost: 'bad', none: 'muted' }

const int = new Intl.NumberFormat('en-US', { maximumFractionDigits: 0 })
export const count = (v) => (v === null || v === undefined || v === '' ? '—' : int.format(Number(v)))
export const pct = (v) => (v === null || v === undefined || v === '' ? '—' : `${Number(v).toLocaleString('en-US', { maximumFractionDigits: 1 })}%`)

/** A value of the Noon history in words. */
export function noonValue(field, v) {
  if (v === null || v === undefined || v === '') return '—'
  if (field === 'is_active') return v === 'true' ? 'مفعّل' : 'مش مفعّل'
  if (field === 'listed') return v === 'true' ? 'موجود' : 'اختفى من الكتالوج'
  if (field === 'live') return v === 'true' ? 'Live' : 'مش Live'
  if (field === 'buy_box') return BUY_BOX[v] || v
  if (field === 'price' || field === 'sale_price') return money(v)
  if (field === 'sale_start' || field === 'sale_end') return day(v)
  if (field === 'stock') return count(v)
  return v
}

/** Change between two periods: {text, tone}. */
export function change(now, before) {
  now = Number(now || 0); before = Number(before || 0)
  if (!now && !before) return { text: 'زي ما هو', tone: 'muted' }
  if (!before) return { text: 'جديد', tone: 'ok' }
  const p = ((now - before) / before) * 100
  return { text: `${p > 0 ? '▲' : p < 0 ? '▼' : ''} ${Math.abs(p).toFixed(0)}%`, tone: p > 0 ? 'ok' : p < 0 ? 'bad' : 'muted' }
}
