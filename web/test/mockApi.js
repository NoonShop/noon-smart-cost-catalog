import { paramsOf, calc, solve, displayPrice } from '../src/lib/pricing.js'
// In-memory stand-in for src/lib/api.js — used ONLY by UI tests (`vite build --mode mock`).
// It mirrors the database rules closely enough to exercise every screen.
const ls = window.localStorage
const role = ls.getItem('mockRole') || 'admin'
const delay = (v) => new Promise((r) => setTimeout(() => r(structuredClone(v)), 40))
const now = () => new Date().toISOString()

const ALL_PERMS = ['import', 'sync_catalog', 'sync_product', 'edit_details', 'edit_quantity_discount', 'manual_cost', 'noon_price', 'team_send', 'team_work', 'team_manage', 'monitor_view_all', 'monitor_view_group', 'monitor_screenshots', 'monitor_alerts', 'monitor_manage']
const myPerms = ls.getItem('mockPerms') !== null ? JSON.parse(ls.getItem('mockPerms')) : ALL_PERMS
const me = { id: 'u-1', email: 'osama@example.com', full_name: 'Osama', role, active: ls.getItem('mockInactive') !== '1', created_at: '2026-11-20T10:00:00Z', permissions: role === 'editor' ? myPerms : ALL_PERMS, accepted: true, last_sign_in_at: '2026-11-29T08:00:00Z' }
const users = [me, { id: 'u-2', email: 'new.member@example.com', full_name: 'عضو جديد', role: 'viewer', active: false, created_at: '2026-11-25T10:00:00Z', permissions: [], accepted: true, last_sign_in_at: null }]
const accessLogRows = []

let pid = 0
const P = (o) => ({
  id: ++pid, partner_sku: null, category: 'Beauty', noon_url: 'https://www.noon.com/saudi-en/', noon_price: 59, noon_price_source: 'excel',
  quantity: 1, discount_value: null, discount_type: null, unit_price: null, uom_name: null, gross_cost: null, final_cost: null,
  cost_source_po: null, cost_buyer_name: null, cost_order_date: null, odoo_product_id: null, odoo_product_ref: null,
  cost_updated_at: null, match_status: 'not_checked', review_reason: null, last_checked_at: null, cost_locked: false, quantity_source: 'default', quantity_note: null, ...o,
})
const products = [
  P({ sku: 'N40292817A', partner_sku: 'BC-SH-400', product_name: 'شامبو بالأرجان 400 مل', barcode: '6281000000011', unit_price: 18.5, uom_name: 'Units', gross_cost: 18.5, final_cost: 18.5, match_status: 'matched', cost_source_po: 'P04412', cost_vendor_name: 'مؤسسة الأرجان للتجارة', cost_po_qty: 120, cost_buyer_name: 'اسلام ثروت', cost_order_date: '2026-10-21T09:12:00Z', odoo_product_ref: '[BC-SH-400] Argan Shampoo 400ml', odoo_product_id: 1201, cost_updated_at: '2026-11-01T03:20:00Z', last_checked_at: '2026-11-01T03:20:00Z' }),
  P({ sku: 'N40292817B', partner_sku: 'BC-SH-400x2', product_name: 'شامبو بالأرجان 400 مل — عبوتين', barcode: '6281000000011', quantity: 2, discount_value: 5, discount_type: 'percent', unit_price: 18.5, uom_name: 'Units', gross_cost: 37, final_cost: 35.15, noon_price: 99, noon_price_basis: 'live', noon_price_checked_at: '2026-12-14T14:03:00Z', match_status: 'matched', cost_source_po: 'P04412', cost_buyer_name: 'اسلام ثروت', cost_order_date: '2026-10-21T09:12:00Z', cost_updated_at: '2026-11-01T03:20:00Z' }),
  P({ sku: 'N50011223A', product_name: 'كريم مرطب للبشرة الجافة', barcode: '6281000000222', match_status: 'ambiguous_po_lines', review_reason: 'أحدث طلب شراء (2026-10-11 08:00:00) فيه أكثر من سطر/سعر لنفس المنتج — يحتاج مراجعة', category: 'Skin Care', last_checked_at: '2026-11-01T03:20:00Z' }),
  P({ sku: 'N50011999A', product_name: 'غسول وجه', barcode: null, match_status: 'no_barcode', review_reason: 'المنتج ليس له باركود — لا يمكن البحث عنه في Odoo', category: 'Skin Care' }),
  P({ sku: 'N60000001A', product_name: 'مجفف شعر احترافي 2200 واط', barcode: '6290000000777', category: 'Electronics', noon_price: 249, match_status: 'no_team_po', review_reason: 'لا يوجد طلب شراء لهذا المنتج من مشتري فريق Noon', last_checked_at: '2026-11-01T03:20:00Z' }),
  P({ sku: 'N60000002A', product_name: 'مكواة شعر', barcode: '6290000000888', category: 'Electronics', unit_price: 3, uom_name: 'Carton', gross_cost: 3, final_cost: null, discount_value: 5, discount_type: 'fixed', match_status: 'discount_exceeds_cost', review_reason: 'الخصم الثابت (5) أكبر من إجمالي التكلفة بعد التحديث (3)', cost_source_po: 'P04501', cost_buyer_name: 'عبدالله الوراقي', cost_updated_at: '2026-11-01T03:20:00Z' }),
  P({ sku: 'N60000009A', product_name: 'ستريتنر شعر سيراميك', barcode: '6290000000999', category: 'Electronics', unit_price: 41, uom_name: 'Units', gross_cost: 41, final_cost: 41, match_status: 'matched_outside_team', review_reason: 'مفيش طلب شراء من فريق Noon — التكلفة من آخر طلب شراء (P05120) للمشتري محمد سمير بكمية 60 (أكبر من 20)', cost_source_po: 'P05120', cost_vendor_name: 'Guangzhou Beauty Tools Co.', cost_po_qty: 60, cost_buyer_name: 'محمد سمير', cost_order_date: '2026-11-03T10:00:00Z', cost_updated_at: '2026-11-04T03:20:00Z', last_checked_at: '2026-11-04T03:20:00Z' }),
  P({ sku: 'N70000003A', product_name: 'فرشاة أسنان كهربائية', barcode: '6290000000555', category: 'Personal Care', match_status: 'multiple_odoo_products', review_reason: 'الباركود مرتبط بأكثر من منتج في Odoo — يحتاج اختيار يدوي' }),
]
for (let i = 0; i < 64; i++) products.push(P({ sku: `N8${String(1000 + i)}X`, product_name: `منتج تجريبي رقم ${i + 1}`, barcode: `62999${String(10000 + i)}`, category: i % 2 ? 'Home' : 'Kitchen' }))
for (const p of products) p.created_at = '2026-11-20T10:00:00Z'
Object.assign(products.find((p) => p.sku === 'N40292817B'), { quantity_source: 'name', quantity_note: 'من اسم نون: pack of 2' })
products.find((p) => p.sku === 'N60000009A').quantity_source = 'manual'
const packReviews = [
  { sku: 'N60000002A', suggested: 3, tokens: ['3 pieces'], why: 'الرقم ممكن يكون اللي جوه العبوة', odoo_name: 'مكواة شعر' },
  { sku: 'N70000003A', suggested: 2, tokens: ['pack of 2'], why: 'مالوش اسم في Odoo نقارن بيه', odoo_name: null },
]

const history = [
  { id: 1, product_id: 2, sku: 'N40292817B', change_type: 'odoo_refresh', previous_unit_price: 17, new_unit_price: 18.5, previous_final_cost: 32.3, new_final_cost: 35.15, quantity: 2, previous_quantity: 2, discount_value: 5, discount_type: 'percent', source_po: 'P04412', vendor_name: 'مؤسسة الأرجان للتجارة', buyer_name: 'اسلام ثروت', order_date: '2026-10-21T09:12:00Z', uom_name: 'Units', created_at: '2026-11-01T03:20:00Z' },
  { id: 2, product_id: 2, sku: 'N40292817B', change_type: 'manual_quantity', previous_unit_price: 17, new_unit_price: 17, previous_final_cost: 16.15, new_final_cost: 32.3, quantity: 2, previous_quantity: 1, discount_value: 5, discount_type: 'percent', source_po: 'P03990', buyer_name: 'اسلام ثروت', order_date: '2026-08-01T09:12:00Z', uom_name: 'Units', created_at: '2026-10-05T10:00:00Z' },
]
const prices = [{ id: 1, product_id: 2, previous_price: 95, new_price: 99, source: 'excel', created_at: '2026-11-20T10:00:00Z' }]
const runResults = [
  { product_id: 3, cost_run_id: 3, outcome: 'ambiguous_po_lines', result: 'review', reason: 'x', created_at: '2026-11-01T03:20:00Z',
    details: { candidates: [{ po: 'P04470', line_id: 9001, price: 22, uom: 'Units', currency: 'SAR' }, { po: 'P04470', line_id: 9002, price: 24.5, uom: 'Units', currency: 'SAR' }] } },
  { product_id: 7, cost_run_id: 3, outcome: 'multiple_odoo_products', result: 'review', reason: 'x', created_at: '2026-11-01T03:20:00Z',
    details: { candidates: [{ id: 3301, name: '[TB-01] Electric Toothbrush' }, { id: 3302, name: '[TB-01-B] Electric Toothbrush Blue' }] } },
]
const buyersList = [
  { id: 1, display_name_ar: 'عبدالله الوراقي', odoo_user_id: 25, odoo_display_name: 'عبدالله الوراقي', active: true },
  { id: 2, display_name_ar: 'حسين شوقي', odoo_user_id: null, odoo_display_name: null, active: true },
  { id: 3, display_name_ar: 'اسلام ثروت', odoo_user_id: 27, odoo_display_name: 'اسلام ثروت', active: true },
  { id: 4, display_name_ar: 'اسامة جندي', odoo_user_id: null, odoo_display_name: null, active: true },
  { id: 5, display_name_ar: 'احمد التراس', odoo_user_id: null, odoo_display_name: null, active: true },
]
const costRuns = [
  { id: 3, trigger: 'scheduled', status: 'completed', started_at: '2026-11-01T03:17:00Z', counts: { cost_updated: 3, review: 5 } },
  { id: 2, trigger: 'manual', status: 'failed', started_at: '2026-10-30T12:00:00Z', error_message: 'بنية Odoo تغيّرت', counts: {} },
]
const imports = [{ id: 1, source: 'excel', file_name: 'noon_catalog_nov.xlsx', started_at: '2026-11-20T10:00:00Z', finished_at: '2026-11-20T10:00:05Z', status: 'completed', new_count: 71, updated_count: 0, error_count: 2 }]
let mapping = null
const REVIEW = ['no_barcode', 'barcode_not_in_odoo', 'multiple_odoo_products', 'no_team_po', 'ambiguous_po_lines', 'discount_exceeds_cost', 'barcode_changed', 'odoo_error']
window.__mock = { products, history, prices, imports, mapping: () => mapping }

const fail = (msg) => Promise.reject(new Error(msg))
const editor = () => role === 'admin' || role === 'editor'

// شؤون الموظفين مالهاش نسخة تجريبية
export const supabaseClient = null
export const hrAccess = async () => ({ manage: false, payroll: false, employee_id: null })

export const auth = {
  session: () => delay(ls.getItem('mockLoggedOut') === '1' ? null : { user: { id: me.id, email: me.email } }),
  onChange: () => () => {},
  signIn: (email, pw) => (pw === 'wrong-pass' ? fail('Invalid login credentials') : (ls.removeItem('mockLoggedOut'), window.location.reload(), delay())),
  signUp: () => delay(),
  signOut: () => { ls.setItem('mockLoggedOut', '1'); window.location.reload(); return delay() },
  resetPassword: () => delay(),
  updatePassword: () => delay(),
}
export const myProfile = () => delay(me)
// the company's work calendar (database 0082): team deadlines and monitoring
const workHours = { days: [0, 1, 2, 3, 4, 6], start: '09:00', end: '17:00' }
// official holidays (kept in HR, 0096)
const isoDay = (ms) => new Date(ms).toISOString().slice(0, 10)
const pastHoliday = Date.now() - (new Date(Date.now() - 3 * 864e5).getUTCDay() === 5 ? 4 : 3) * 864e5   // never a Friday
const holidays = [{ day: isoDay(pastHoliday), name: 'شم النسيم' }, { day: isoDay(Date.now() + 9 * 864e5), name: 'عيد الميلاد' }]
export const getWorkHours = () => delay({ ...workHours, holidays: [...holidays].sort((a, b) => a.day.localeCompare(b.day)) })
export const setWorkHours = (days, start, end) => { Object.assign(workHours, { days: [...new Set(days)].sort(), start, end }); return delay({ ...workHours }) }

export const dashboardStats = () => delay({
  total_products: products.length, with_cost: products.filter((p) => p.unit_price !== null).length,
  without_cost: products.filter((p) => p.unit_price === null).length,
  needing_review: products.filter((p) => REVIEW.includes(p.match_status)).length,
  last_import_at: imports[0]?.finished_at, last_cost_update_at: '2026-11-01T03:20:00Z', last_cost_run_at: '2026-11-01T03:25:00Z',
})
export const statusCounts = () => {
  const c = {}
  for (const p of products) c[p.match_status] = (c[p.match_status] || 0) + 1
  return delay(Object.entries(c).map(([match_status, n]) => ({ match_status, products: n })))
}
export const recentCostRuns = () => delay([...productRuns.map((r) => ({ ...r, counts: { cost_updated: 1, review: 0 } })), ...costRuns].slice(0, 5))

// Noon team tools: restock / stock value / shortage / ads (built from the mock products)
let toolSettings = { restock: { booking_days: 7, low_days: 30, showroom_days: 30, showroom_read_at: '2026-12-26T03:00:00Z', sales_until: '2026-12-24' },
  shortage: { window_days: 90, transit_days: 14, min_gap: 2 } }
export const noonToolSettings = () => delay(toolSettings)
export const setNoonToolSettings = (key, value) => {
  if (role !== 'admin') return fail('الإعدادات دي للمدير بس')
  const allowed = { restock: ['booking_days'], shortage: ['window_days', 'transit_days', 'min_gap'] }[key] || []
  for (const k of Object.keys(value)) if (!allowed.includes(k)) return fail('خانة غير معروفة: ' + k)
  if (key === 'restock' && (Number(value.booking_days) < 0 || Number(value.booking_days) > 90)) return fail('قيمة booking_days لازم تكون بين 0 و 90')
  toolSettings = { ...toolSettings, [key]: { ...toolSettings[key], ...value } }
  return delay(toolSettings)
}
const seeded = (i, k) => ((i * 9301 + k * 49297) % 233280) / 233280
// mirrors 0125: speed from the latest 30-day blocks in stock (pieces), × 60 (× 30 for step 4); the showroom keeps 60 days
export const restockList = (all = false) => {
  const low = toolSettings.restock.low_days
  const rows = products.map((p, i) => {
    const q = Math.max(p.quantity || 1, 1)
    const step = i % 11 === 10 ? null : [1, 1, 2, 3, 4][i % 5]
    const mult = step === 4 ? 30 : 60
    const rate = step === null ? null : Math.round((0.2 + seeded(i, 1) * 4) * q * 1000) / 1000
    const stock = i % 4 === 0 ? 0 : Math.floor(seeded(i, 2) * (rate || 1) * 40)
    const transit = i % 7 === 0 ? 5 : 0
    const need = rate === null ? null : Math.ceil(rate * mult)
    const rem = Math.max((need || 0) - stock - transit, 0)
    const show = Math.floor(seeded(i, 3) * 60)
    const showRate = Math.round(seeded(i, 5) * 1.2 * 1000) / 1000
    const showNeed = Math.ceil(showRate * 60)
    const spare = Math.max(show - showNeed, 0)
    const short = Math.max(showNeed - show, 0)
    const po = i % 5 === 0 ? 30 : 0
    const transfer = Math.min(rem, spare)
    const poUsed = Math.min(rem - transfer, po)
    const buyNoon = rem - transfer - poUsed
    const shortBuy = Math.max(short - Math.max(po - (rem - transfer), 0), 0)
    const cost = p.final_cost ?? (i % 6 === 0 ? null : 12 + (i % 9) * 4)
    const status = rate === null ? 'no_data' : stock <= 0 ? 'out' : stock / rate <= low ? 'soon' : 'ok'
    const days = step === 1 ? 30 : step === 2 ? 60 : 90
    const until = new Date(Date.UTC(2026, 11, 24 - (step === 3 ? 30 : step === 4 ? 180 : 0)))
    const from = new Date(until.getTime() - (days - 1) * 864e5)
    return {
      product_id: p.id, sku: p.sku, product_name: p.product_name, barcode: p.barcode, category: p.category, live: i % 9 !== 0,
      quantity: q, final_cost: cost, noon_price: p.noon_price, stock, in_transit: transit,
      units_30: Math.round((rate || 0) / q * 30), units_90: Math.round((rate || 0) / q * 90), last_order_at: now(),
      daily_rate: rate, rate_step: step, rate_from: step ? from.toISOString().slice(0, 10) : null, rate_to: step ? until.toISOString().slice(0, 10) : null,
      rate_mult: step ? mult : null, rate_units: step ? Math.round((rate / q) * days) : null,
      cover_days: rate ? Math.round(stock / rate * 10) / 10 : null, status,
      need_qty: need, noon_short: rem, showroom_qty: show, showroom_rate: showRate, showroom_need: showNeed, showroom_spare: spare,
      showroom_short: shortBuy, shared_barcode: i === 1,
      po_qty: po, po_next_date: po ? '2026-12-20T10:00:00Z' : null, po_names: po ? 'P0' + (700 + i) : null, po_used: poUsed,
      transfer_qty: transfer, buy_qty: buyNoon + shortBuy, buy_codes: Math.ceil(buyNoon / q),
      need_value: cost === null ? null : Math.round((transfer + buyNoon + shortBuy) * cost / q * 100) / 100,
      buy_value: cost === null ? null : Math.round((buyNoon + shortBuy) * cost / q * 100) / 100,
      growth_status: 'stable', stag_status: 'good',
    }
  })
  return delay(all ? rows : rows.filter((x) => (['out', 'soon'].includes(x.status) && (x.noon_short > 0 || x.showroom_short > 0)) || (x.status === 'no_data' && x.stock <= 0)))
}
export const noonInventory = () => {
  const daily = Array.from({ length: 30 }, (_, k) => {
    const d = new Date(Date.UTC(2026, 10, 8 + k))
    const units = 52000 + Math.round(Math.sin(k / 4) * 2500) + k * 60
    return { day: d.toISOString().slice(0, 10), units, value: Math.round(units * 12.9 * 100) / 100, skus: 2100, units_no_cost: 4100 }
  })
  const months = ['2026-01', '2026-02', '2026-03', '2026-04', '2026-05', '2026-06', '2026-07', '2026-08', '2026-09', '2026-10', '2026-11', '2026-12']
  const monthly = months.map((m, k) => ({ month: m, day: `${m}-28`, units: 41000 + k * 1300, value: 530000 + k * 16000, skus: 1900 + k * 18 }))
  const last = daily[daily.length - 1]
  const cats = ['العناية بالشعر', 'العناية بالبشرة', 'أجهزة طبية', 'أجهزة منزلية', 'بدون تصنيف'].map((c, k) => ({
    cat: c, skus: 600 - k * 110, units: 18000 - k * 3500, value: k === 4 ? null : 240000 - k * 52000, units_no_cost: k === 4 ? 4100 : 0 }))
  const top = products.slice(0, 12).map((p, i) => ({ sku: p.sku, product_name: p.product_name, qty: 400 - i * 25,
    final_cost: p.final_cost ?? 20, value: (400 - i * 25) * (p.final_cost ?? 20), cat: p.category || 'بدون تصنيف' }))
  return delay({ day: last.day, summary: { units: last.units, value: last.value, skus: 2113, units_no_cost: 4119, skus_no_cost: 513 },
    daily, monthly, categories: cats, top })
}
export const noonShortage = () => delay(products.slice(0, 8).map((p, i) => {
  const st0 = 40 + i * 10; const sent = 120; const sold = 90 + i * 3; const expected = st0 + sent - sold
  const now1 = expected + (i % 3 === 0 ? 6 : -(4 + i * 2))
  return { barcode: p.barcode || `77000000${i}`, skus: p.sku, product_name: p.product_name, from_day: '2026-11-15', to_day: '2026-12-07',
    stock_start: st0, sent, returned: 0, sold, expected, stock_now: now1, gap: now1 - expected,
    gap_pct: Math.round((now1 - expected) / (st0 + sent) * 1000) / 10, cost_per_piece: 15,
    gap_value: now1 < expected ? (expected - now1) * 15 : null }
}))
export const adCandidates = () => delay(products.slice(0, 18).map((p, i) => ({
  grp: ['new', 'stagnant', 'slow'][i % 3], product_id: p.id, sku: p.sku, product_name: p.product_name, category: p.category,
  live: true, stock: 10 + i * 3, stock_value: (10 + i * 3) * 15, units_30: i % 3 === 0 ? 0 : 3 + i, units_prev_30: 8 + i,
  buy_box_pct: [100, 60, null][i % 3], noon_price: p.noon_price, margin_now: i % 4 === 0 ? -0.05 : 0.18,
  growth_status: i % 3 === 2 ? 'decline' : null, stag_status: i % 3 === 1 ? 'high' : 'recent', days_no_sale: i % 3 === 1 ? 75 : null,
  reason: ['عليه مخزون على نون وعمره ما باع', 'ركود عالي — آخر بيع من 75 يوم', 'تراجع — 5 قطعة آخر 30 يوم مقابل 12'][i % 3],
})))

// one product from Noon: in the mock the run starts after 1 s and finishes after 5 s
const noonProductRuns = []
const noonProductRequests = []
export const noonProductSyncStatus = (sku) => delay({
  lastRun: noonProductRuns.find((r) => r.scope_sku === sku) || null,
  lastRequest: noonProductRequests.find((r) => r.sku === sku) || null,
})
export const requestNoonProductSync = (sku) => {
  if (!editor()) return fail('تحديث المنتج من نون متاح للمدير، وللمحرر اللي معاه صلاحية مزامنة منتج')
  const p = products.find((x) => x.sku === sku)
  if (!p?.partner_sku) return fail('المنتج مالوش Partner SKU — نون مابيعرفوش غير بيه')
  noonProductRequests.unshift({ id: noonProductRequests.length + 1, sku, status: 'dispatched', requested_at: now() })
  setTimeout(() => noonProductRuns.unshift({ id: 500 + noonProductRuns.length, scope_sku: sku, status: 'running', started_at: now() }), 1000)
  setTimeout(() => Object.assign(noonProductRuns[0], { status: 'completed', finished_at: now() }), 5000)
  return delay({ ok: true, message: 'بدأ التحديث من نون — بياخد حوالي دقيقة' })
}

// database backup: in the mock a backup runs 1 s after the request and finishes after 6 s
const backups = [{ id: 1, trigger: 'scheduled', status: 'success', requested_at: '2026-12-06T21:31:00Z', started_at: '2026-12-06T21:31:20Z',
  finished_at: '2026-12-06T21:34:00Z', file_name: 'noon-catalog-2026-12-06_2331.dump.gpg', size_bytes: 18874368, tables: 41, on_drive: true,
  message: 'اتحفظت على Google Drive و GitHub' }]
export const backupStatus = () => delay(backups[0] || null)
export const requestBackup = () => {
  if (role !== 'admin') return fail('النسخة الاحتياطية متاحة للمدير فقط')
  if (backups[0] && ['requested', 'running'].includes(backups[0].status)) return fail('فيه نسخة احتياطية شغالة بالفعل — استنى لما تخلص')
  const b = { id: backups.length + 1, trigger: 'manual', status: 'requested', requester: me.full_name, requested_at: now() }
  backups.unshift(b)
  setTimeout(() => { b.status = 'running'; b.started_at = now() }, 1000)
  setTimeout(() => Object.assign(b, { status: 'success', finished_at: now(), file_name: 'noon-catalog-mock.dump.gpg', size_bytes: 18900000,
    tables: 41, on_drive: true, message: 'اتحفظت على Google Drive و GitHub' }), 6000)
  return delay({ ok: true, id: b.id, message: 'بدأت النسخة الاحتياطية — بتاخد عادة من 2 لـ 5 دقايق' })
}

// sync from Odoo: in the mock a run starts after 1 s and completes after 12 s
const syncRequests = []
const productRuns = []   // single-product runs: {id, scope_sku, status, started_at, finished_at, result}
export const syncStatus = () => delay({ lastRun: costRuns[0] || null, lastRequest: syncRequests.find((r) => !r.target_sku) || null })
export const productSyncStatus = (sku) => {
  const run = productRuns.find((r) => r.scope_sku === sku) || null
  return delay({ lastRun: run, lastRequest: syncRequests.find((r) => r.target_sku === sku) || null, result: run?.status === 'completed' ? run.result : null })
}
export const requestSync = (sku) => {
  if (!editor()) return fail('المزامنة متاحة للمدير والمحرر فقط')
  if (costRuns[0]?.status === 'running' || productRuns.some((r) => r.status === 'running')) return fail('فيه تحديث شغال بالفعل — استنى لما يخلص')
  if (sku) {
    const p = products.find((x) => x.sku.toUpperCase() === sku.toUpperCase())
    if (!p) return fail(`المنتج ${sku} غير موجود`)
    if (!p.barcode) return fail('المنتج ملهوش باركود — اكتب الباركود الأول واحفظه')
    if (p.cost_locked) return fail('تكلفة المنتج يدوية ومثبتة — ألغِ التثبيت الأول لو عايز تجيبها من Odoo')
    syncRequests.unshift({ id: syncRequests.length + 1, status: 'dispatched', requested_at: now(), target_sku: p.sku })
    setTimeout(() => productRuns.unshift({ id: 100 + productRuns.length, scope_sku: p.sku, trigger: 'manual', status: 'running', started_at: now() }), 1000)
    setTimeout(() => {
      // the mock "Odoo" has a team purchase order at 20.00 for every barcode
      history.push({ id: history.length + 1, product_id: p.id, sku: p.sku, change_type: 'odoo_refresh', previous_unit_price: p.unit_price, new_unit_price: 20,
        previous_final_cost: p.final_cost, new_final_cost: 20 * p.quantity, quantity: p.quantity, previous_quantity: p.quantity, source_po: 'P05000',
        buyer_name: 'اسلام ثروت', order_date: now(), uom_name: 'Units', created_at: now() })
      Object.assign(p, { unit_price: 20, uom_name: 'Units', gross_cost: 20 * p.quantity, final_cost: 20 * p.quantity, cost_source_po: 'P05000',
        cost_buyer_name: 'اسلام ثروت', cost_order_date: now(), match_status: 'matched', review_reason: null, cost_updated_at: now(), last_checked_at: now(), updated_at: now() })
      Object.assign(productRuns[0], { status: 'completed', finished_at: now(), result: { outcome: 'matched', result: 'cost_updated', reason: null } })
    }, 12000)
    return delay({ ok: true, message: `بدأت مزامنة المنتج ${p.sku} — بتاخد عادة من 2 لـ 3 دقايق` })
  }
  syncRequests.unshift({ id: syncRequests.length + 1, status: 'dispatched', requested_at: now(), target_sku: null })
  setTimeout(() => costRuns.unshift({ id: costRuns.length + 10, trigger: 'manual', status: 'running', started_at: now(), counts: {} }), 1000)
  setTimeout(() => Object.assign(costRuns[0], { status: 'completed', finished_at: now(), counts: { cost_updated: 7, review: 2 } }), 12000)
  return delay({ ok: true, message: 'بدأت المزامنة — بتاخد عادة من 2 لـ 5 دقايق' })
}
export const recentImports = () => delay(imports)

function filterProducts({ search, category, filter }) {
  let rows = products
  if (search) { const s = search.toLowerCase(); rows = rows.filter((p) => [p.sku, p.product_name, p.barcode, p.partner_sku].some((v) => (v || '').toLowerCase().includes(s))) }
  if (category) rows = rows.filter((p) => p.category === category)
  if (filter === 'no_cost') rows = rows.filter((p) => p.unit_price === null)
  if (filter === 'review') rows = rows.filter((p) => REVIEW.includes(p.match_status))
  if (filter === 'recent') rows = rows.filter((p) => p.cost_updated_at)
  return rows
}
export const listProducts = (o) => {
  const rows = filterProducts(o).slice().sort((a, b) => a.sku.localeCompare(b.sku))
  const { page = 0, pageSize = 50 } = o
  return delay({ rows: rows.slice(page * pageSize, page * pageSize + pageSize), count: rows.length })
}
export const categories = () => {
  const c = {}
  for (const p of products) if (p.category) c[p.category] = (c[p.category] || 0) + 1
  return delay(Object.entries(c).sort().map(([category, n]) => ({ category, products: n })))
}
export const getProduct = (sku) => delay(products.find((p) => p.sku === sku) || null)
export const costHistory = (id) => delay(history.filter((h) => h.product_id === id).sort((a, b) => b.id - a.id))
export const priceHistory = (id) => delay(prices.filter((h) => h.product_id === id).sort((a, b) => b.id - a.id))
export const lastRunResults = (ids) => delay(runResults.filter((r) => ids.includes(r.product_id)))

function recalc(p, qty, dv, dt, change) {
  if (!editor()) return fail('ليس لديك صلاحية لهذه العملية')
  if (!(qty >= 1)) return fail('عدد القطع لازم يكون 1 أو أكثر')
  if ((dv === null) !== (dt === null)) return fail('قيمة الخصم ونوعه لازم يتحددوا مع بعض، والقيمة مش سالبة')
  if (dt === 'percent' && dv > 100) return fail('نسبة الخصم لازم تكون بين 0 و 100')
  const gross = p.unit_price === null ? null : +(p.unit_price * qty).toFixed(4)
  let fin = gross
  if (gross !== null && dt === 'percent') fin = +(gross * (1 - dv / 100)).toFixed(4)
  if (gross !== null && dt === 'fixed') { if (dv > gross) return fail(`الخصم الثابت (${dv}) أكبر من إجمالي التكلفة (${gross})`); fin = +(gross - dv).toFixed(4) }
  history.push({ id: history.length + 1, product_id: p.id, sku: p.sku, change_type: change, previous_unit_price: p.unit_price, new_unit_price: p.unit_price,
    previous_final_cost: p.final_cost, new_final_cost: fin, quantity: qty, previous_quantity: p.quantity, discount_value: dv, discount_type: dt,
    source_po: p.cost_source_po, buyer_name: p.cost_buyer_name, order_date: p.cost_order_date, uom_name: p.uom_name, created_at: now() })
  Object.assign(p, { quantity: qty, discount_value: dv, discount_type: dt, gross_cost: gross, final_cost: fin })
  if (p.match_status === 'discount_exceeds_cost' && fin !== null) Object.assign(p, { match_status: 'matched', review_reason: null })
  p.updated_at = now()
  return delay(p)
}
export const setQuantity = (sku, q) => { const p = products.find((x) => x.sku === sku); p.quantity_source = 'manual'; p.quantity_note = null; return recalc(p, q, p.discount_value, p.discount_type, 'manual_quantity') }
const realBarcode = (b) => (/^[0-9]{6,}$/.test(String(b || '').trim()) ? String(b).trim() : null)
export const productBarcodeSiblings = (sku) => {
  const p = products.find((x) => x.sku === sku); const b = realBarcode(p?.barcode)
  return delay(b ? products.filter((x) => x.id !== p.id && realBarcode(x.barcode) === b)
    .map((x) => ({ sku: x.sku, product_name: x.product_name, quantity: x.quantity, discount_value: x.discount_value, discount_type: x.discount_type, cost_locked: !!x.cost_locked })) : [])
}
export const unpinQuantity = (sku) => { const p = products.find((x) => x.sku === sku); p.quantity_source = 'default'; return delay({ applied: 0, reverted: 0, pending: packReviews.length, quantity: p.quantity }) }
export const packQtyList = () => delay({
  pending: packReviews.map((r) => { const p = products.find((x) => x.sku === r.sku); return { product_id: p.id, sku: p.sku, name: p.product_name, quantity: p.quantity, final_cost: p.final_cost, unit_price: p.unit_price, ...r } }),
  from_name: products.filter((p) => p.quantity_source === 'name').map((p) => ({ product_id: p.id, sku: p.sku, name: p.product_name, odoo_name: 'شامبو بالأرجان 400 مل', quantity: p.quantity, note: p.quantity_note, final_cost: p.final_cost, unit_price: p.unit_price })),
  pinned: products.filter((p) => p.quantity_source === 'manual').length,
})
export const packQtyDecide = (ids, action, qty = null) => {
  for (const id of ids) {
    const p = products.find((x) => x.id === id); const i = packReviews.findIndex((r) => r.sku === p.sku)
    const q = action === 'keep' ? p.quantity : (qty || (i >= 0 ? packReviews[i].suggested : p.quantity))
    if (q !== p.quantity) recalc(p, q, p.discount_value, p.discount_type, 'manual_quantity')
    p.quantity_source = 'manual'; if (i >= 0) packReviews.splice(i, 1)
  }
  return delay({ done: ids.length })
}
export const packQtyScan = () => delay({ applied: 0, reverted: 0, pending: packReviews.length })
let checkRulesMock = { good_days: 30, slow_days: 60, new_days: 14, early_days: 7, min_margin: 10, cut_slow: 25, cut_very_slow: 50, low_days: 10 }
export const checkRules = () => delay(checkRulesMock)
export const saveCheckRules = (v) => {
  if (role !== 'admin') return fail('المدير بس اللي يقدر يغير القواعد')
  const n = { ...checkRulesMock, ...Object.fromEntries(Object.entries(v).map(([k, x]) => [k, Number(x)])) }
  if (n.good_days >= n.slow_days) return fail('حد «كويس» لازم يكون أقل من حد «بطيء»')
  checkRulesMock = n; return delay(n)
}
export const salesForPeriod = (skus, period) => {
  const days = period.days || Math.max(1, Math.round((Date.parse(period.to) - Date.parse(period.from)) / 864e5) + 1)
  return delay({ from: period.from || '2026-10-10', to: period.to || '2026-12-08',
    rows: Object.fromEntries(skus.map((s, i) => [s.toUpperCase(), { units: Math.round(((i % 5) + 1) * days / 10), revenue: 0, visitors: days * 3 }])) })
}
export const setDiscount = (sku, v, t) => {
  const p = products.find((x) => x.sku === sku); const b = String(p.barcode || '').trim()
  return recalc(p, p.quantity, v, t, 'manual_discount').then((res) => {   // the product first: a refused discount stops here
    if (/^[0-9]{6,}$/.test(b)) for (const x of products) {
      if (x.id === p.id || String(x.barcode || '').trim() !== b) continue
      const val = t == null ? null : t === 'percent' ? v : Math.round((v / Math.max(1, p.quantity)) * x.quantity * 10000) / 10000
      recalc(x, x.quantity, val, t, 'manual_discount')
    }
    return res
  })
}
export const setNoonPrice = (sku, price) => {
  if (!editor()) return fail('ليس لديك صلاحية لهذه العملية')
  const p = products.find((x) => x.sku === sku)
  prices.push({ id: prices.length + 1, product_id: p.id, previous_price: p.noon_price, new_price: price, source: 'manual', created_at: now() })
  p.noon_price = price; p.noon_price_source = 'manual'
  p.updated_at = now()
  return delay(p)
}
const edits = []
export const productEdits = (id) => delay(edits.filter((e) => e.product_id === id).sort((a, b) => b.id - a.id))
export const updateProductDetails = (sku, d) => {
  if (!editor()) return fail('ليس لديك صلاحية لهذه العملية')
  const p = products.find((x) => x.sku === sku)
  const clean = (v) => (v || '').trim() || null
  if (clean(d.noon_url) && !/^https?:\/\//i.test(clean(d.noon_url))) return fail('رابط المنتج لازم يبدأ بـ http:// أو https://')
  const changes = {}
  for (const k of ['partner_sku', 'product_name', 'barcode', 'category', 'noon_url']) {
    if (clean(d[k]) !== p[k]) changes[k] = { old: p[k], new: clean(d[k]) }
  }
  if (!Object.keys(changes).length) return delay(p)
  if (changes.barcode && !p.cost_locked) {
    if (!changes.barcode.new) Object.assign(p, { match_status: 'no_barcode', review_reason: 'المنتج ليس له باركود — لا يمكن البحث عنه في Odoo' })
    else if (changes.barcode.old) Object.assign(p, { match_status: 'barcode_changed', review_reason: `تغيّر الباركود من ${changes.barcode.old} إلى ${changes.barcode.new} — التكلفة الحالية محفوظة لحد التحديث الجاي` })
    else Object.assign(p, { match_status: 'not_checked', review_reason: null })
  }
  for (const k of Object.keys(changes)) p[k] = changes[k].new
  edits.push({ id: edits.length + 1, product_id: p.id, sku, changes, created_at: now() })
  p.updated_at = now()
  return delay(p)
}
const sameBarcode = (p) => { const b = realBarcode(p.barcode); return b ? products.filter((x) => x.id !== p.id && realBarcode(x.barcode) === b) : [] }
export const setManualCost = (sku, price, note) => manualCostOne(sku, price, note).then((p) => {
  for (const x of sameBarcode(p)) manualCostOne(x.sku, price, `نفس الباركود زي ${sku}`).catch(() => {})
  return p
})
export const unlockManualCost = (sku) => unlockOne(sku).then((p) => { for (const x of sameBarcode(p)) unlockOne(x.sku); return p })
const manualCostOne = (sku, price, note) => {
  if (!editor()) return fail('ليس لديك صلاحية لهذه العملية')
  if (!(price >= 0)) return fail('تكلفة الوحدة لازم تكون رقم 0 أو أكبر')
  const p = products.find((x) => x.sku === sku)
  const gross = +(price * p.quantity).toFixed(4)
  let fin = gross
  if (p.discount_type === 'percent') fin = +(gross * (1 - p.discount_value / 100)).toFixed(4)
  if (p.discount_type === 'fixed') { if (p.discount_value > gross) return fail(`الخصم الثابت (${p.discount_value}) أكبر من إجمالي التكلفة (${gross}) — عدّل الخصم الأول`); fin = +(gross - p.discount_value).toFixed(4) }
  history.push({ id: history.length + 1, product_id: p.id, sku, change_type: 'manual_cost', previous_unit_price: p.unit_price, new_unit_price: price,
    previous_final_cost: p.final_cost, new_final_cost: fin, quantity: p.quantity, previous_quantity: p.quantity, discount_value: p.discount_value,
    discount_type: p.discount_type, note: note || null, created_at: now() })
  Object.assign(p, { unit_price: price, uom_name: null, gross_cost: gross, final_cost: fin, cost_source_po: null, cost_buyer_name: null,
    cost_order_date: null, cost_locked: true, match_status: 'manual_cost', review_reason: null, cost_updated_at: now(), updated_at: now() })
  return delay(p)
}
const unlockOne = (sku) => {
  if (!editor()) return fail('ليس لديك صلاحية لهذه العملية')
  const p = products.find((x) => x.sku === sku)
  if (!p.cost_locked) return delay(p)
  history.push({ id: history.length + 1, product_id: p.id, sku, change_type: 'manual_cost_unlock', previous_unit_price: p.unit_price, new_unit_price: p.unit_price,
    previous_final_cost: p.final_cost, new_final_cost: p.final_cost, quantity: p.quantity, previous_quantity: p.quantity, note: 'إلغاء تثبيت التكلفة اليدوية', created_at: now() })
  Object.assign(p, { cost_locked: false, match_status: 'not_checked', review_reason: 'تم إلغاء تثبيت التكلفة اليدوية — هتتحدث من Odoo في المزامنة الجاية', updated_at: now() })
  return delay(p)
}
export const reviewProducts = (status) => delay(products.filter((p) => (status ? p.match_status === status : REVIEW.includes(p.match_status))))

export const savedMapping = () => delay(mapping)
export const saveMapping = (m) => { mapping = m; return delay() }
export const importCatalog = (fileName, map, rows) => {
  if (!editor()) return fail('ليس لديك صلاحية لهذه العملية')
  // same rules as the database: rows of a repeated SKU are merged when they agree, otherwise that SKU is rejected
  const groups = new Map()
  for (const r of rows) {
    const k = (r.sku || '').trim().toUpperCase()
    if (!k) continue
    if (!groups.has(k)) groups.set(k, [])
    groups.get(k).push(r)
  }
  const isErr = (v) => /^\s*#/.test(v || '')
  const norm = (f, v) => (!v || isErr(v) ? null : f === 'noon_price' ? Number(v).toFixed(2) : String(v).trim())
  let n = 0, u = 0, same = 0, merged = 0
  const priceIgnored = rows.filter((r) => isErr(r.noon_price)).length
  const errors = []
  const done = new Set()
  for (const r0 of rows) {
    const sku = (r0.sku || '').trim()
    if (!sku) { errors.push({ row_no: r0.row_no, sku: null, error: 'SKU فارغ' }); continue }
    const g = groups.get(sku.toUpperCase())
    if (done.has(sku.toUpperCase())) continue
    done.add(sku.toUpperCase())
    let r = r0
    if (g.length > 1) {
      merged += g.length - 1
      const conflicts = []
      r = { row_no: r0.row_no, sku }
      for (const f of ['partner_sku', 'product_name', 'barcode', 'category', 'noon_url', 'noon_price']) {
        const vals = [...new Set(g.map((x) => norm(f, x[f])).filter((v) => v !== null))]
        if (vals.length > 1) conflicts.push(`${f}: ${vals.join(' / ')}`)
        r[f] = g.map((x) => x[f]).find((v) => v && !isErr(v)) || ''
      }
      if (conflicts.length) { errors.push({ row_no: r0.row_no, sku, error: `الـ SKU متكرر ${g.length} مرة في الملف ببيانات مختلفة — ${conflicts.join('؛ ')}` }); continue }
    }
    if (r.barcode && /e\+/i.test(r.barcode)) { errors.push({ row_no: r.row_no, sku, error: `الباركود "${r.barcode}" مكتوب بصيغة علمية من Excel — لازم يتصدّر كنص` }); continue }
    const price = r.noon_price && !isErr(r.noon_price) ? Number(r.noon_price) : null
    if (price !== null && Number.isNaN(price)) { errors.push({ row_no: r.row_no, sku, error: `سعر غير صالح: "${r.noon_price}"` }); continue }
    const p = products.find((x) => x.sku.toUpperCase() === sku.toUpperCase())
    if (!p) { products.push(P({ sku, product_name: r.product_name || null, barcode: r.barcode || null, category: r.category || null, noon_url: r.noon_url || null, noon_price: price, partner_sku: r.partner_sku || null, match_status: r.barcode ? 'not_checked' : 'no_barcode', created_at: now() })); n++ }
    else if ((r.product_name && r.product_name !== p.product_name) || (price !== null && price !== p.noon_price)) { p.product_name = r.product_name || p.product_name; p.noon_price = price ?? p.noon_price; u++ }
    else same++
  }
  const id = imports.length + 1
  imports.unshift({ id, source: 'excel', file_name: fileName, started_at: now(), finished_at: now(), status: 'completed', new_count: n, updated_count: u, error_count: errors.length, _errors: errors })
  return delay({ import_run_id: id, total: rows.length, new: n, updated: u, unchanged: same, errors: errors.length, needs_cost: n, merged, price_ignored: priceIgnored })
}
export const importErrors = (id) => delay(imports.find((i) => i.id === id)?._errors || [])
export const exportProducts = (filter) => delay(filterProducts({ filter }))

const problemsOf = (p) => [REVIEW.includes(p.match_status) && 'review', p.final_cost === null && 'no_cost', !p.barcode && 'no_barcode',
  (p.noon_price === null || p.noon_price === undefined) && 'no_noon_price',
  p.final_cost !== null && p.noon_price != null && p.final_cost >= p.noon_price && 'cost_at_or_above_price'].filter(Boolean)
// ---------------------------------------------------------------- Noon (daily sync)
const NOON = {
  N40292817A: { noon_listed: true, noon_active_price: 59, noon_sale_price: 55, noon_status: 'live', units_30: 42, units_prev_30: 30, revenue_30: 2310, visitors_30: 610, last_sale_day: '2026-11-29', buy_box_pct: 100, buy_box_state: 'winning', stock_qty: 18 },
  N40292817B: { noon_listed: true, noon_active_price: 99, noon_sale_price: null, noon_status: 'live', units_30: 0, units_prev_30: 3, revenue_30: 0, visitors_30: 40, last_sale_day: '2026-10-12', buy_box_pct: null, buy_box_state: 'none', stock_qty: 0 },
  N50011223A: { noon_listed: true, noon_active_price: 45, noon_sale_price: null, noon_status: 'live', units_30: 5, units_prev_30: 9, revenue_30: 225, visitors_30: 180, last_sale_day: '2026-11-27', buy_box_pct: 60, buy_box_state: 'partial', stock_qty: 7 },
  N60000001A: { noon_listed: false, noon_active_price: 249, noon_sale_price: null, noon_status: 'live', units_30: 0, units_prev_30: 0, revenue_30: 0, visitors_30: 0, last_sale_day: null, buy_box_pct: null, buy_box_state: 'none', stock_qty: 0 },
}
const noonOf = (p) => {
  if (NOON[p.sku]) return NOON[p.sku]
  const m = /^N8(\d+)X$/.exec(p.sku)
  if (!m || Number(m[1]) % 3) return {}
  const i = Number(m[1]) - 1000
  return { noon_listed: true, noon_active_price: 20 + i, noon_sale_price: null, noon_status: 'live', units_30: i % 7, units_prev_30: (i * 3) % 5, revenue_30: (i % 7) * 20, visitors_30: i * 4, last_sale_day: i % 7 ? '2026-11-28' : null, buy_box_pct: i % 2 ? 100 : 50, buy_box_state: i % 2 ? 'winning' : 'partial', stock_qty: i % 4 ? i : 0 }
}
const NOON_CHANGES = [
  { id: 9, sku: 'N40292817A', day: '2026-11-29', field: 'buy_box', old_value: 'partial', new_value: 'winning' },
  { id: 8, sku: 'N40292817A', day: '2026-11-28', field: 'stock', old_value: '25', new_value: '18' },
  { id: 7, sku: 'N40292817A', day: '2026-11-26', field: 'sale_price', old_value: '57.00', new_value: '55.00' },
  { id: 6, sku: 'N40292817A', day: '2026-11-26', field: 'sale_end', old_value: '2026-12-01', new_value: '2032-01-01' },
  { id: 5, sku: 'N40292817A', day: '2026-11-20', field: 'buy_box', old_value: 'winning', new_value: 'partial' },
  { id: 4, sku: 'N40292817A', day: '2026-11-12', field: 'is_active', old_value: 'false', new_value: 'true' },
  { id: 3, sku: 'N40292817A', day: '2026-11-10', field: 'price', old_value: '62.00', new_value: '59.00' },
  { id: 2, sku: 'N60000001A', day: '2026-11-29', field: 'listed', old_value: 'true', new_value: 'false' },
  { id: 1, sku: 'N40292817B', day: '2026-11-15', field: 'stock', old_value: '4', new_value: '0' },
  { id: 10, sku: 'N60000001A', day: '2026-11-30', field: 'live', old_value: 'true', new_value: 'false' },
  { id: 11, sku: 'N60000001A', day: '2026-11-30', field: 'noon_issues', old_value: null, new_value: 'Out of stock — No stock in FBN' },
]
// live on Noon or not + Noon's reasons (Offer API + Content API)
const LISTING = {
  N40292817A: { partner_sku: 'BC-SH-400', sku: 'N40292817A', live: true, is_active: true, net_stock: 18, issues: [], content: null, error: null, checked_at: '2026-11-30T15:00:00Z' },
  N50011999A: { partner_sku: 'FW-1', sku: 'N50011999A', live: false, is_active: true, net_stock: 0, error: null, checked_at: '2026-11-30T15:00:00Z',
    issues: [{ reason: 'Brand restricted', subreason: 'Brand approval needed', description: 'You need brand approval to sell this brand.' }],
    content: { overall: 'inactive', qc: { en: 'مرفوض' }, completeness: { en: '80.0%' }, problems: ['QC مرفوض: Wrong image', 'INVALID_BRAND: brand not approved', 'خانة ناقصة: size'] } },
  N60000001A: { partner_sku: 'HD-2200', sku: 'N60000001A', live: false, is_active: true, net_stock: 0, error: null, checked_at: '2026-11-30T15:00:00Z',
    issues: [{ reason: 'Out of stock', subreason: 'No stock in FBN', description: 'Send stock to an FBN warehouse.' }], content: { problems: [] } },
}
const issueText = (l) => [...(l.issues || []).map((i) => [i.reason, i.subreason].filter(Boolean).join(' — ')), ...(l.content?.problems || [])].join(' | ') || null
export const noonProduct = (sku) => {
  const p = products.find((x) => x.sku === sku)
  const n = p ? noonOf(p) : {}
  const listing = LISTING[sku] || null
  if (!n.noon_status) return delay({ offer: null, stats: null, listing, daily: [], changes: NOON_CHANGES.filter((c) => c.sku === sku), orders_90: { items: 0 }, fees_90: { items: 0 } })
  const daily = []
  for (let i = 89; i >= 0; i--) {
    const d = new Date(Date.UTC(2026, 10, 29) - i * 864e5).toISOString().slice(0, 10)
    const units = sku === 'N40292817A' ? (i * 7) % 4 : 0
    daily.push({ day: d, units, revenue: units * 55, visitors: 15 + (i % 9), total_visitors: 17 + (i % 9), buy_box_pct: i > 9 && i < 20 ? 60 : n.buy_box_pct, stock: i > 60 ? null : 18 + (i % 12) })
  }
  return delay({
    offer: { sku, title: p.product_name, brand: 'arac', family: p.category, price: 62, sale_price: n.noon_sale_price, sale_start: n.noon_sale_price ? '2026-11-26' : null, sale_end: n.noon_sale_price ? '2032-01-01' : null, active_price: n.noon_active_price, is_active: true, noon_status: n.noon_status, listed: n.noon_listed, first_seen_at: '2026-11-30T14:52:00Z' },
    listing,
    stats: { k: sku, ...n, listed: n.noon_listed, buy_box_day: n.buy_box_pct ? '2026-11-29' : null, stock_day: '2026-11-29', sales_last_day: '2026-11-29' },
    daily,
    changes: NOON_CHANGES.filter((c) => c.sku === sku),
    orders_90: { items: 96, cancelled: 3, returned: 1, last_order_at: '2026-11-29T10:00:00Z' },
    fees_90: { items: 92, net_proceeds: 3864.5, referral_fee: -690.2, fulfillment_fee: -820.4, total: 3864.5 },
  })
}
export const searchNoonChanges = (f = {}, { page = 0, pageSize = 1000 } = {}) => {
  let rows = NOON_CHANGES.map((c) => ({ ...c, product_name: products.find((p) => p.sku === c.sku)?.product_name }))
  if (f.fields?.length) rows = rows.filter((c) => f.fields.includes(c.field))
  if (f.day_from) rows = rows.filter((c) => c.day >= f.day_from)
  if (f.q) rows = rows.filter((c) => c.sku.toLowerCase().includes(f.q.toLowerCase()))
  return delay({ rows: rows.slice(page * pageSize, page * pageSize + pageSize).map((r) => ({ ...r, total_count: rows.length })), count: rows.length })
}
export const exportNoonChanges = (f) => searchNoonChanges(f, { pageSize: 100000 }).then((r) => r.rows)

// ---------------------------------------------------------------- pricing (mirrors database 0025)
const pricingSettingsRow = { id: 1, target_pct: 15, ads_pct: 4.3, other_pct: 1.2, offplatform_pct: 0.5, returns_pct: 1, extra_storage: 0, ad_credit_pct: 5, health_rate: 25, home_rate: 25, home_fixed: 3.5, home_from: '2026-11-01', home_to: '2027-01-01', fee_vat: false }
const PCATS = [
  ['health', 'الصحة: مستلزمات وأجهزة طبية وتغذية صحية', 8.5, 50, 11, 'health'], ['hair_skin_brand', 'العناية بالشعر والبشرة والعناية الشخصية — ماركات', 9, 50, 12.5, null],
  ['personal_generic', 'العناية الشخصية — منتج بدون ماركة (Generic)', 15, null, 15, null], ['electric_brand', 'أجهزة العناية الشخصية الكهربائية — ماركات', 13, null, 13, null],
  ['home_kitchen', 'المنزل: القهوة والشاي وأدوات المطبخ والتخزين', 14, null, 14, 'home'], ['other', 'كل الفئات الأخرى', 14, null, 14, null],
].map(([code, name_ar, rate_low, rate_limit, rate_high, contract], i) => ({ code, name_ar, rate_low, rate_limit, rate_high, contract, portion: false, sort: i + 1 }))
const PSIZES = [['small_envelope', 'ظرف صغير', 5.5, 7.5], ['std_parcel_250', 'طرد قياسي حتى 250 جم', 7.2, 9.2], ['std_parcel_1000', 'طرد قياسي 500 جم – 1 كجم', 8, 10]]
  .map(([code, name_ar, fee_under, fee_over], i) => ({ code, name_ar, fee_under, fee_over, sort: i + 1 }))
const overrides = {}
const pricingLog = []
const autoCat = (p) => (p.category === 'Health' ? 'health' : p.category === 'Electronics' ? 'electric_brand' : p.category === 'Kitchen' ? 'home_kitchen' : ['Beauty', 'Skin Care', 'Personal Care'].includes(p.category) ? 'hair_skin_brand' : 'other')
function pricingInputs(p) {
  const o = overrides[p.id] || {}
  const n = noonOf(p)
  const cat = PCATS.find((c) => c.code === (o.category || autoCat(p)))
  const size = PSIZES.find((z) => z.code === (o.size || 'std_parcel_250'))
  return {
    product_id: p.id, sku: p.sku, cost: p.final_cost, quantity: p.quantity, noon_price: n.noon_active_price ?? p.noon_price,
    family: p.category, brand: 'arac', category_code: cat.code, category_name: cat.name_ar, category_auto: autoCat(p), category_source: o.category ? 'manual' : 'auto',
    r1: cat.rate_low, lim: cat.rate_limit, r2: cat.rate_high, portion: false, contract: cat.contract,
    size_code: size.code, size_name: size.name_ar, u25: size.fee_under, o25: size.fee_over, size_auto: null, size_source: o.size ? 'manual' : 'default',
    vat_exempt: o.vat ?? cat.code === 'health', vat_source: o.vat === undefined || o.vat === null ? 'auto' : 'manual', settings: { ...pricingSettingsRow },
  }
}
function pricingOf(p) {
  const j = pricingInputs(p)
  if (j.cost === null || j.cost === undefined) return { ...j, base_price: null, display_price: null }
  const q = paramsOf(j)
  const r = solve(q)
  const now = Number(j.noon_price) > 0 ? calc(Number(j.noon_price), q) : null
  return { ...j, base_price: r?.S ?? null, display_price: r ? displayPrice(r.S, q) : null, at_current: now, history: pricingLog.filter((l) => l.product_id === p.id) }
}
export const productPricing = (sku) => { const p = products.find((x) => x.sku === sku); return delay(p ? pricingOf(p) : null) }
export const setProductPricing = (sku, { category = null, size = null, vatExempt = null } = {}) => {
  if (!(role === 'admin' || (role === 'editor' && myPerms.includes('edit_details')))) return fail('ليس لديك صلاحية: تعديل بيانات المنتج')
  const p = products.find((x) => x.sku === sku)
  const o = overrides[p.id] || {}
  for (const [f, a, b] of [['category', o.category, category], ['size', o.size, size], ['vat_exempt', o.vat, vatExempt]]) {
    if ((a ?? null) !== (b ?? null)) pricingLog.unshift({ field: f, old: a == null ? null : String(a), new: b == null ? null : String(b), at: now(), by: me.full_name, product_id: p.id })
  }
  overrides[p.id] = { category, size, vat: vatExempt }
  return delay(pricingOf(p))
}
export const pricingLists = () => delay({ categories: PCATS, sizes: PSIZES })
export const pricingSettings = () => delay(pricingSettingsRow)
const settingsLog = []
export const updatePricingSettings = (values) => {
  if (role !== 'admin') return fail('غير مصرح')
  for (const [k, v] of Object.entries(values)) { settingsLog.unshift({ id: settingsLog.length + 1, field: k, old_value: String(pricingSettingsRow[k]), new_value: String(v), changed_at: now() }); pricingSettingsRow[k] = v }
  return delay(pricingSettingsRow)
}
export const pricingSettingsLog = () => delay(settingsLog)

// growth + stagnation (database 0028) — the same rules, on the mock's numbers
const STAG_DEMO = ['high', 'medium', 'mild', 'good', 'resumed', 'recent']
function movementOf(p, i) {
  const n = noonOf(p)
  const u = Number(n.units_30 || 0), b = Number(n.units_prev_30 || 0), stock = n.stock_qty
  const pct = b > 0 ? Math.round(((u - b) * 10000) / b) / 100 : null
  const growth = stock === 0 && u + b > 0 && (u < b || u === 0) ? 'out_of_stock' : !u && !b ? 'no_sales' : !b ? 'started' : !u ? 'stopped'
    : pct >= 50 ? 'strong_growth' : pct >= 15 ? 'growth' : pct >= 5 ? 'stable' : pct >= 0 ? 'unstable' : pct >= -50 ? 'decline' : 'strong_decline'
  const stag = stock === null || stock === undefined || stock === 0 ? 'no_stock' : !p.barcode ? 'no_barcode' : STAG_DEMO[i % 7] || 'no_transfer'
  const judged = !['no_stock', 'no_barcode', 'no_transfer'].includes(stag)
  return {
    growth_status: growth, growth_pct: pct, below_usual: i % 5 === 0, stag_status: stag,
    cover_days: judged ? [240, 130, 90, 35, 50, null][STAG_DEMO.indexOf(stag)] : null,
    days_since_in: judged ? [150, 120, 60, 100, 95, 8][STAG_DEMO.indexOf(stag)] : null,
    last_in_day: judged ? '2026-08-01' : null,
    movement_action: { high: 'راجع السعر أو اعمل عرض، وماتوردش تاني', medium: 'راجع السعر والـ Buy Box', mild: 'تابعه', resumed: 'تابعه',
      good: 'كمّل', recent: 'استنى — وارد حديثًا', no_stock: 'راجع التوريد', no_barcode: 'ضيف الباركود عشان يتربط بتحويلات Odoo' }[stag]
      || 'مفيش تحويل متسجل — مايتحكمش عليه',
    units_30_m: u, units_prev_30_m: b, stock_m: stock,
  }
}
export const productMovement = (sku) => {
  const i = products.findIndex((x) => x.sku === sku)
  if (i < 0) return delay(null)
  const p = products[i]
  const m = movementOf(p, i)
  return delay({ ...m, ref_day: '2026-11-29', units_30: m.units_30_m, units_prev_30: m.units_prev_30_m, stock_qty: m.stock_m,
    action: m.movement_action, usual_monthly: 40, not_live_days: i % 4 === 0 ? 3 : 0, last_in_qty: 12, sold_since_in: 20,
    daily_rate: 0.2, last_sale_day: '2026-11-20', days_no_sale: 9, barcode: p.barcode, same_barcode_skus: [],
    transfers: m.last_in_day ? [{ day: '2026-08-01', direction: 'in', picking: 'WH/INT/09185', qty: 12, uom: 'Units' }] : [],
    computed_at: '2026-12-01T10:00:00Z' })
}
export const movementSummary = () => {
  const g = {}, st = {}
  products.forEach((p, i) => { const m = movementOf(p, i); g[m.growth_status] = (g[m.growth_status] || 0) + 1; st[m.stag_status] = (st[m.stag_status] || 0) + 1 })
  return delay({ growth: g, stagnation: st, below_usual: 2, ref_day: '2026-11-29', transfers_last: '2026-12-01T06:01:28Z' })
}

function searchRows(f) {
  let rows = products.map((p, i) => {
    const l = LISTING[p.sku]
    const pr = pricingOf(p)
    const margin = pr.at_current ? pr.at_current.margin : null
    return { ...p, ...noonOf(p), problems: problemsOf(p), noon_live: l ? l.live : null, noon_issues: l ? issueText(l) : null, noon_checked_at: l?.checked_at || null,
      price_category: pr.category_code, price_base: pr.base_price, price_display: pr.display_price, price_current: pr.noon_price ?? null,
      price_margin_now: margin, price_profit_now: pr.at_current ? pr.at_current.profit : null, ...movementOf(p, i) }
  })
  if (f.q) { const s = f.q.toLowerCase(); rows = rows.filter((p) => [p.sku, p.product_name, p.barcode, p.partner_sku].some((v) => (v || '').toLowerCase().includes(s))) }
  if (f.categories?.length) rows = rows.filter((p) => f.categories.includes(p.category))
  if (f.statuses?.length) rows = rows.filter((p) => f.statuses.includes(p.match_status))
  if (f.cost === 'with') rows = rows.filter((p) => p.final_cost !== null)
  if (f.cost === 'without') rows = rows.filter((p) => p.final_cost === null)
  if (f.qty_source) rows = rows.filter((p) => (p.quantity_source || 'default') === f.qty_source)
  if (f.cost_source === 'manual') rows = rows.filter((p) => p.cost_locked)
  if (f.cost_source === 'outside') rows = rows.filter((p) => p.match_status === 'matched_outside_team')
  if (f.cost_source === 'team') rows = rows.filter((p) => !p.cost_locked && p.cost_source_po && p.match_status !== 'matched_outside_team')
  if (f.cost_source === 'none') rows = rows.filter((p) => p.unit_price === null)
  if (f.has_problem) rows = rows.filter((p) => p.problems.length)
  if (f.problems?.length) rows = rows.filter((p) => p.problems.some((k) => f.problems.includes(k)))
  if (f.added_from) rows = rows.filter((p) => p.created_at >= f.added_from)
  if (f.added_to) rows = rows.filter((p) => p.created_at.slice(0, 10) <= f.added_to)
  if (f.cost_updated_from) rows = rows.filter((p) => p.cost_updated_at && p.cost_updated_at >= f.cost_updated_from)
  if (f.cost_updated_to) rows = rows.filter((p) => p.cost_updated_at && p.cost_updated_at.slice(0, 10) <= f.cost_updated_to)
  const on = (p) => p.noon_listed !== undefined
  if (f.noon_listing === 'listed') rows = rows.filter((p) => p.noon_listed === true)
  if (f.noon_listing === 'unlisted') rows = rows.filter((p) => p.noon_listed === false)
  if (f.noon_listing === 'not_on_noon') rows = rows.filter((p) => !on(p) && !p.noon_live)
  if (f.noon_listing === 'not_live') rows = rows.filter((p) => p.noon_live === false)
  if (f.noon_listing === 'not_checked') rows = rows.filter((p) => !p.noon_checked_at)
  if (f.noon_sales === 'none') rows = rows.filter((p) => p.noon_listed && !p.units_30)
  if (f.noon_sales === 'selling') rows = rows.filter((p) => p.units_30 > 0)
  if (f.noon_sales === 'up') rows = rows.filter((p) => on(p) && p.units_30 > p.units_prev_30)
  if (f.noon_sales === 'down') rows = rows.filter((p) => on(p) && p.units_30 < p.units_prev_30)
  if (f.buy_box === 'not_winning') rows = rows.filter((p) => p.noon_listed && p.buy_box_state !== 'winning')
  if (f.buy_box === 'none') rows = rows.filter((p) => p.noon_listed && p.buy_box_state === 'none')
  if (f.buy_box === 'winning' || f.buy_box === 'partial') rows = rows.filter((p) => p.buy_box_state === f.buy_box)
  if (f.fbn_stock === 'out') rows = rows.filter((p) => p.noon_listed && !p.stock_qty)
  if (f.fbn_stock === 'in') rows = rows.filter((p) => p.stock_qty > 0)
  const t = pricingSettingsRow.target_pct / 100
  if (f.pricing === 'below_target') rows = rows.filter((p) => p.price_margin_now !== null && p.price_margin_now >= 0.01 && p.price_margin_now < t - 0.00005)
  if (f.pricing === 'loss') rows = rows.filter((p) => p.price_margin_now !== null && p.price_margin_now < 0.01)
  if (f.pricing === 'at_target') rows = rows.filter((p) => p.price_margin_now !== null && p.price_margin_now >= t - 0.00005)
  if (f.pricing === 'no_price') rows = rows.filter((p) => p.price_base === null || p.price_current === null)
  const G = { growing: ['strong_growth', 'growth'], declining: ['decline', 'strong_decline', 'stopped'] }
  const S = { stagnant: ['mild', 'medium', 'high'], not_assessable: ['no_transfer', 'no_barcode'] }
  if (f.growth) rows = rows.filter((p) => (G[f.growth] || [f.growth]).includes(p.growth_status))
  if (f.stagnation) rows = rows.filter((p) => (S[f.stagnation] || [f.stagnation]).includes(p.stag_status))
  if (f.below_usual) rows = rows.filter((p) => p.below_usual)
  return rows
}
const colSortMock = (sort) => {
  const [key, dir] = String(sort).split(':'); if (dir !== 'asc' && dir !== 'desc') return null
  const field = { name: 'product_name', status: 'match_status', discount: 'discount_value', noon_price: 'noon_price', profit: 'price_margin_now',
    buy_box: 'buy_box_pct', stock: 'stock_qty', growth: 'growth_pct', cost_updated: 'cost_updated_at' }[key] || key
  return (a, b) => {
    const x = a[field], y = b[field]
    if (x === null || x === undefined) return y === null || y === undefined ? 0 : 1
    if (y === null || y === undefined) return -1
    const c = typeof x === 'number' || typeof y === 'number' ? Number(x) - Number(y) : String(x).localeCompare(String(y), 'ar')
    return dir === 'asc' ? c : -c
  }
}
export const barcodesForSkus = async (skus) => {
  const want = new Set((skus || []).map((k) => String(k).toUpperCase()))
  return new Map(products.filter((p) => p.barcode && want.has(p.sku.toUpperCase())).map((p) => [p.sku.toUpperCase(), p.barcode]))
}
export const skusForBarcode = (code) => {
  const c = String(code || '').replace(/[^0-9]/g, '')
  return delay(c.length < 5 ? [] : products.filter((p) => String(p.barcode || '').includes(c)).map((p) => p.sku))
}
export const searchProducts = (f, { page = 0, pageSize = 50, sort = 'sku' } = {}) => {
  const num = (v, nullsLast = -1e9) => (v === null || v === undefined ? nullsLast : Number(v))
  const by = {
    cost_updated: (a, b) => (b.cost_updated_at || '').localeCompare(a.cost_updated_at || ''),
    units_30: (a, b) => num(b.units_30) - num(a.units_30),
    units_change: (a, b) => num(b.units_30 - b.units_prev_30) - num(a.units_30 - a.units_prev_30),
    buy_box: (a, b) => num(a.buy_box_pct, -1) - num(b.buy_box_pct, -1),
    stock: (a, b) => num(a.stock_qty, 1e9) - num(b.stock_qty, 1e9),
    margin: (a, b) => num(a.price_margin_now, 1e9) - num(b.price_margin_now, 1e9),
    growth: (a, b) => num(b.growth_pct) - num(a.growth_pct),
    decline: (a, b) => num(a.growth_pct, 1e9) - num(b.growth_pct, 1e9),
    stagnation: (a, b) => {
      const r = (x) => { const i = ['high', 'medium', 'mild', 'resumed', 'recent', 'good'].indexOf(x.stag_status); return i < 0 ? 9 : i }
      return r(a) - r(b)
    },
  }[sort] || colSortMock(sort) || (() => 0)
  const rows = searchRows(f || {}).sort((a, b) => by(a, b) || a.sku.localeCompare(b.sku))
  const out = rows.slice(page * pageSize, page * pageSize + pageSize).map((r) => ({ ...r, total_count: rows.length }))
  return delay({ rows: out, count: rows.length })
}
export const exportSearchProducts = (f, sort) => searchProducts(f, { pageSize: 100000, sort }).then((r) => r.rows)
export const exportCostHistory = () => delay(history)

const peopleList = [
  { id: 'e1', full_name: 'أحمد', code: '101', team_id: 1, team_name: 'نون', team_code: 'noon', odoo_name: null, active: true },
  { id: 'e2', full_name: 'سارة', code: '102', team_id: 2, team_name: 'أمازون', team_code: 'amazon', odoo_name: null, active: true },
]
export const companyPeople = () => delay(peopleList)
export const linkBuyer = (buyerId, employeeId) => {
  const b = buyersList.find((x) => x.id === buyerId)
  const old = peopleList.find((p) => p.id === b.employee_id); if (old) old.odoo_name = null
  b.employee_id = employeeId || null
  const e = peopleList.find((p) => p.id === employeeId)
  if (e) { e.odoo_name = b.display_name_ar; if (!e.team_id) Object.assign(e, { team_id: 1, team_name: 'نون', team_code: 'noon' }) }
  return delay()
}
export const buyers = () => delay(buyersList)
export const addBuyer = (name) => { if (role !== 'admin') return fail('new row violates row-level security policy'); buyersList.push({ id: buyersList.length + 1, display_name_ar: name, odoo_user_id: null, active: true }); return delay() }
export const updateBuyer = (id, patch) => { Object.assign(buyersList.find((b) => b.id === id), patch); return delay() }
export const profiles = () => delay(role === 'admin' ? users : [me])
export const setUserRole = (id, r, active) => { Object.assign(users.find((u) => u.id === id), { role: r, active }); return delay() }
export const arrivedByInvite = ls.getItem('mockInvite') === '1'
export const listUsers = () => (role === 'admin' ? delay(users) : fail('ليس لديك صلاحية لهذه العملية'))
export const setUserAccess = (id, r, active, permissions) => {
  if (role !== 'admin') return fail('ليس لديك صلاحية لهذه العملية')
  if (id === me.id && (r !== 'admin' || !active)) return fail('لا يمكن للمدير تقليل صلاحيته أو إيقاف حسابه بنفسه')
  const u = users.find((x) => x.id === id)
  const old = { role: u.role, active: u.active, permissions: u.permissions }
  Object.assign(u, { role: r, active, permissions: permissions ? [...new Set(permissions)].sort() : u.permissions })
  accessLogRows.unshift({ id: accessLogRows.length + 1, user_id: id, email: u.email, action: 'changed', old_value: old, new_value: { role: u.role, active: u.active, permissions: u.permissions }, changed_at: now() })
  return delay(u)
}
export const inviteUser = ({ email, fullName, role: r, permissions }) => {
  if (role !== 'admin') return fail('دعوة المستخدمين متاحة للمدير فقط')
  email = email.trim().toLowerCase()
  const found = users.find((u) => u.email === email)
  if (found && found.accepted) return fail('البريد ده عنده حساب بالفعل — غيّر صلاحيته من جدول المستخدمين')
  const perms = r === 'admin' ? ALL_PERMS : r === 'editor' ? [...new Set(permissions)].sort() : []
  const u = found || { id: `u-${users.length + 1}`, email, created_at: now(), accepted: false, last_sign_in_at: null }
  Object.assign(u, { full_name: fullName || u.full_name || email, role: r, active: true, permissions: perms, invited_at: now(), invited_by_name: me.full_name })
  if (!found) users.push(u)
  accessLogRows.unshift({ id: accessLogRows.length + 1, user_id: u.id, email, action: found ? 're_invited' : 'invited', new_value: { role: r, active: true, permissions: perms }, changed_at: now() })
  if (email.endsWith('@outside.com')) {   // simulates "email not delivered" (no SMTP)
    return delay({ ok: true, emailed: false, link: 'https://example.supabase.co/auth/v1/verify?token=abc&type=invite',
      message: 'الحساب اتعمل بس الإيميل متبعتش (خدمة الإيميل مش متوصلة). انسخ لينك الدعوة وابعته له بنفسك — صالح لفترة محدودة.' })
  }
  return delay({ ok: true, emailed: true, message: found ? `اتبعتت الدعوة تاني لـ ${email}` : `اتبعتت دعوة لـ ${email}` })
}
export const manageUser = (id, action, f = {}) => {
  if (role !== 'admin') return fail('تعديل المستخدمين للمدير بس')
  const u = users.find((x) => x.id === id)
  if (!u) return fail('المستخدم ده مش موجود')
  if (action === 'set_password') {
    if (!f.password || f.password.length < 8) return fail('كلمة المرور لازم تبقى 8 حروف أو أرقام على الأقل')
    accessLogRows.unshift({ id: accessLogRows.length + 1, user_id: id, email: u.email, action: 'changed', old_value: null, new_value: { password: 'set_by_admin' }, changed_at: now() })
    return delay({ ok: true, message: `اتغيرت كلمة المرور لـ ${u.full_name || u.email}. ابعتهاله بنفسك ويقدر يدخل بيها على طول.` })
  }
  if (action === 'edit') {
    const email = (f.email ?? u.email).trim().toLowerCase()
    if (users.some((x) => x.id !== id && x.email === email)) return fail('البريد ده عليه حساب تاني')
    const old = { email: u.email, full_name: u.full_name }
    Object.assign(u, { email, full_name: (f.full_name ?? u.full_name).trim() })
    accessLogRows.unshift({ id: accessLogRows.length + 1, user_id: id, email, action: 'changed', old_value: old, new_value: { email, full_name: u.full_name }, changed_at: now() })
    return delay({ ok: true, message: `اتحفظت بيانات ${u.full_name}` })
  }
  if (action === 'delete') {
    if (id === me.id) return fail('مينفعش تمسح حسابك')
    if (u.active) return fail('أوقف المستخدم الأول، وبعدها تقدر تمسحه')
    users.splice(users.indexOf(u), 1)
    return delay({ ok: true, message: `اتمسح الحساب ${u.email}` })
  }
  return fail('طلب غير معروف')
}
export const accessLog = () => delay(role === 'admin' ? accessLogRows : [])

// ------------------------------------------------------------------ team tasks (mirrors 0042)
const myTeam = (perm) => role === 'admin' || (role === 'editor' && me.permissions.includes(perm))
const teamPeople = [
  { id: 'u-1', name: 'Osama', role, can_send: myTeam('team_send'), can_work: myTeam('team_work'), can_manage: myTeam('team_manage'), capacity: 8 },
  { id: 't-abd', name: 'عبدالله الوراقي', role: 'editor', can_send: true, can_work: true, can_manage: false, capacity: 3 },
  { id: 't-hus', name: 'حسين شوقي', role: 'editor', can_send: true, can_work: true, can_manage: false, capacity: 8 },
  { id: 't-ali', name: 'علي الزناري', role: 'viewer', can_send: false, can_work: false, can_manage: false, capacity: 8 },
]
const tName = (id) => teamPeople.find((m) => m.id === id)?.name || 'عضو'
const hoursAgo = (h) => new Date(Date.now() - h * 3600e3).toISOString()
let ttId = 0; let tiId = 0; let teId = 0
const teamTaskRows = []
const teamEvents = []
function tItem(sku, o = {}) {
  const p = products.find((x) => x.sku.toUpperCase() === sku.toUpperCase())
  return { id: ++tiId, sku, qty: o.qty ?? null, price: o.price ?? null, reason: o.reason ?? null, done: !!o.done, product_name: p?.product_name ?? null, product_sku: p?.sku ?? null }
}
function tEvent(task_id, actor, kind, body = null, to_user = null, at = now()) {
  teamEvents.push({ id: ++teId, task_id, actor, kind, body, to_user, created_at: at })
}
function seedTask(o) {
  const t = { id: ++ttId, from_user: 'u-1', to_user: 't-abd', type: 'تخزين', note: null, urgent: false, due_at: null, status: 'new', hold_reason: null,
    hold_at: null, held_ms: 0, returned_count: 0, created_at: hoursAgo(2), updated_at: now(), status_at: hoursAgo(2), status_by: null, done_at: null, ...o, items: o.items || [] }
  teamTaskRows.push(t); tEvent(t.id, t.from_user, 'created', null, t.to_user, t.created_at)
  return t
}
seedTask({ to_user: 'u-1', from_user: 't-abd', type: 'سحب وإعادة إضافة', urgent: true, created_at: hoursAgo(30), due_at: hoursAgo(2), items: [tItem('N40292817A', { qty: '10', reason: 'السعر اتغير' }), tItem('N50011223A')] })
seedTask({ to_user: 'u-1', from_user: 't-hus', type: 'منتج جديد', note: 'الصور في الدرايف', created_at: hoursAgo(1), items: [tItem('N81000X'), tItem('NEW-SKU-1')] })
seedTask({ to_user: 't-abd', type: 'تخزين', status: 'doing', created_at: hoursAgo(5), items: [tItem('N81001X', { qty: '24' })] })
seedTask({ to_user: 't-hus', type: 'تحديث بيانات', status: 'review', created_at: hoursAgo(20), items: [tItem('N60000001A')] })
seedTask({ to_user: 't-abd', type: 'إضافة من المستودع', hold_at: hoursAgo(3), hold_reason: 'مستني المورد', created_at: hoursAgo(26), items: [tItem('N81002X')] })
seedTask({ to_user: 't-hus', type: 'تخزين', status: 'done', done_at: hoursAgo(4), created_at: hoursAgo(28), items: [tItem('N81003X', { done: true })] })
// history for reports and the archive: finished tasks over the last 60 days, some late, some returned, some held
for (let i = 0; i < 24; i++) {
  const ago = 8 + i * 58; const took = 2 + (i % 5) * 6
  const t = seedTask({ to_user: ['t-abd', 't-hus', 'u-1'][i % 3], from_user: ['u-1', 't-abd'][i % 2], type: ['تخزين', 'منتج جديد', 'سحب وإعادة إضافة', 'تحديث بيانات'][i % 4],
    status: 'done', created_at: hoursAgo(ago + took), done_at: hoursAgo(ago), returned_count: i % 6 === 0 ? 1 : 0, held_ms: i % 4 === 0 ? 3 * 3600e3 : 0, quality: i % 3 === 2 ? null : 3 + (i % 3),
    items: [tItem(`N810${String(30 + i).padStart(2, '0')}X`, { done: true }), tItem(`N810${String(55 + (i % 9)).padStart(2, '0')}X`, { done: i % 2 === 0 })] })
  if (i % 4 === 0) tEvent(t.id, t.to_user, 'hold', ['مستني المورد', 'مستني رد من نون'][i % 8 === 0 ? 0 : 1], null, hoursAgo(ago + took - 1))
  if (i % 6 === 0) tEvent(t.id, t.from_user, 'return', 'الصور ناقصة', null, hoursAgo(ago + 1))
  tEvent(t.id, t.to_user, 'done', null, null, hoursAgo(ago))
}

const teamJson = (t) => ({ ...t, events: teamEvents.filter((e) => e.task_id === t.id) })
const teamFail = (m) => fail(m)
const isTeamWriter = () => role === 'admin' || role === 'editor'
export const teamMembers = () => delay(teamPeople.map((m) => ({ ...m, is_me: m.id === 'u-1' })))
export const teamTasks = () => delay(teamTaskRows.filter((t) => t.status !== 'done' || Date.parse(t.done_at) > Date.now() - 30 * 864e5)
  .sort((a, b) => b.created_at.localeCompare(a.created_at)).map(teamJson))
export const teamTasksForSku = (sku) => delay(teamTaskRows.flatMap((t) => t.items.filter((i) => i.sku.toUpperCase() === sku.toUpperCase())
  .map((i) => ({ id: t.id, type: t.type, status: t.status, urgent: t.urgent, hold_reason: t.hold_reason, from_user: t.from_user, to_user: t.to_user,
    from_name: tName(t.from_user), to_name: tName(t.to_user), created_at: t.created_at, done_at: t.done_at, due_at: t.due_at, qty: i.qty, price: i.price, reason: i.reason, item_done: i.done }))))
export const teamTasksBetween = (from, to) => delay(teamTaskRows.filter((t) => {
  const s = Date.parse(t.send_at || t.created_at); const d = t.done_at ? Date.parse(t.done_at) : null; const f = Date.parse(from); const e = Date.parse(to)
  return (s >= f && s <= e) || (d && d >= f && d <= e) || (t.status !== 'done' && s <= e)
}).sort((a, b) => b.created_at.localeCompare(a.created_at)).map(teamJson))
export const teamActivityRange = (from, to) => delay(teamEvents.filter((e) => e.created_at >= from && e.created_at <= to).slice().reverse().map((e) => {
  const t = teamTaskRows.find((x) => x.id === e.task_id)
  return { ...e, type: t?.type, task_from: t?.from_user, task_to: t?.to_user }
}))
export const setTeamCapacity = (userId, cap) => {
  if (!myTeam('team_manage')) return teamFail('ليس لديك صلاحية: يتابع ويدير كل مهام الفريق')
  if (!(cap >= 1 && cap <= 200)) return teamFail('الطاقة من 1 لـ 200 مهمة')
  teamPeople.find((m) => m.id === userId).capacity = cap
  return delay()
}
export const teamActivity = () => delay(teamEvents.slice().reverse().map((e) => ({ ...e, type: teamTaskRows.find((t) => t.id === e.task_id)?.type })))
export const createTeamTask = ({ to, type, items, note, urgent, due, sendAt }) => {
  if (!myTeam('team_send')) return teamFail('ليس لديك صلاحية: يبعت مهام للفريق')
  const m = teamPeople.find((x) => x.id === to)
  if (!m || !m.can_work) return teamFail('الشخص ده مش معاه صلاحية يستلم مهام')
  if (!type?.trim()) return teamFail('اكتب المطلوب')
  if (!items.length && !note?.trim()) return teamFail('ضيف منتج واحد على الأقل أو اكتب ملاحظة')
  const dup = items.filter((x) => teamTaskRows.some((t) => t.to_user === to && t.type === type.trim() && t.status !== 'done'
    && t.items.some((i) => i.sku.toUpperCase() === x.sku.toUpperCase()))).map((x) => x.sku.toUpperCase())
  if (dup.length) return teamFail(`نفس المهمة لسه مفتوحة عند ${m.name}: ${dup.join('، ')}`)
  const later = sendAt && Date.parse(sendAt) > Date.now() ? sendAt : null
  const t = seedTask({ from_user: 'u-1', to_user: to, type: type.trim(), note: note?.trim() || null, urgent: !!urgent, due_at: due, created_at: now(), status_at: now(),
    send_at: later, items: items.map((x) => tItem(x.sku, x)) })
  if (later) teamEvents[teamEvents.length - 1].body = later
  return delay(t.id)
}
export const teamTaskAction = (id, action, body = null, to = null) => {
  if (!isTeamWriter()) return teamFail('ليس لديك صلاحية لهذه العملية')
  const t = teamTaskRows.find((x) => x.id === id)
  if (!t) return teamFail('المهمة دي مش موجودة')
  const admin = myTeam('team_manage'); const isTo = t.to_user === 'u-1'; const isFrom = t.from_user === 'u-1'
  const held = t.held_ms + (t.hold_at ? Date.now() - Date.parse(t.hold_at) : 0)
  const set = (o) => Object.assign(t, o, { updated_at: now() })
  const st = (s, o = {}) => set({ status: s, status_at: now(), status_by: 'u-1', ...o })
  if (action === 'comment') { if (!body?.trim()) return teamFail('اكتب التعليق'); tEvent(id, 'u-1', 'comment', body.trim()); return delay() }
  if (action === 'delete') {
    if (!(admin || (isFrom && t.status === 'new'))) return teamFail('المسح للي بعت المهمة وهي لسه جديدة، أو للمدير')
    teamTaskRows.splice(teamTaskRows.indexOf(t), 1); tEvent(null, 'u-1', 'deleted', t.type, t.to_user); return delay()
  }
  if (t.send_at && Date.parse(t.send_at) > Date.now()) {
    if (action !== 'send_now' || !(isFrom || admin)) return teamFail('المهمة دي لسه مجدولة ومتبعتتش')
    set({ send_at: null, created_at: now(), status_at: now() }); tEvent(id, 'u-1', 'send_now', null, t.to_user); return delay()
  }
  if (['start', 'submit', 'hold', 'resume'].includes(action) && !(isTo || admin)) return teamFail('دي مش مهمتك')
  if (['approve', 'return', 'reopen', 'rate'].includes(action) && !(isFrom || admin)) return teamFail('المراجعة للي بعت المهمة أو للمدير')
  if (action === 'start') st('doing')
  else if (action === 'submit') st('review', { held_ms: held, hold_at: null, hold_reason: null })
  else if (action === 'done') st('done', { done_at: now(), held_ms: held, hold_at: null, hold_reason: null })
  else if (action === 'approve') st('done', { done_at: now(), quality: body ? Number(body) : null })
  else if (action === 'rate') { if (t.status !== 'done') return teamFail('التقييم بعد ما المهمة تخلص'); set({ quality: Number(body) }) }
  else if (action === 'return') { if (!body?.trim()) return teamFail('اكتب إيه اللي محتاج يتعدل'); st('doing', { returned_count: t.returned_count + 1 }) }
  else if (action === 'hold') { if (!body) return teamFail('اختار سبب الانتظار'); set({ hold_at: now(), hold_reason: body }) }
  else if (action === 'resume') { body = `${Math.round((Date.now() - Date.parse(t.hold_at)) / 60000)} دقيقة`; set({ held_ms: held, hold_at: null, hold_reason: null }) }
  else if (action === 'reassign') {
    const m = teamPeople.find((x) => x.id === to)
    if (!m || !m.can_work || to === t.to_user) return teamFail('اختار حد تاني')
    st('new', { to_user: to, held_ms: held, hold_at: null, hold_reason: null })
  } else if (action === 'reopen') st('doing', { done_at: null })
  else return teamFail('إجراء مش معروف')
  tEvent(id, 'u-1', action, body, action === 'reassign' ? to : null)
  return delay()
}
export const teamTaskItemDone = (itemId, done) => {
  const t = teamTaskRows.find((x) => x.items.some((i) => i.id === itemId))
  if (!t || !(t.to_user === 'u-1' || myTeam('team_manage'))) return teamFail('دي مش مهمتك')
  t.items.find((i) => i.id === itemId).done = done
  return delay()
}

// ------------------------------------------------------------------ commerce tools (mirrors 0047, simplified formula)
const fee = (price) => price * 0.25 + price * 0.06            // contract + ads/storage/returns allowance, close enough for the UI
const profitAt = (cost, price) => (cost == null || !(price > 0) ? null : +(price - fee(price) - cost).toFixed(2))
const priceFor = (cost, pct) => (cost == null ? null : Math.ceil(((cost) / (1 - 0.31 - pct / 100)) * 20) / 20)
const display = (v) => (v == null ? null : Math.floor(v) + (v - Math.floor(v) <= 0.45 ? 0.45 : 0.95))
const cost = (p, i) => (p.final_cost ?? (i % 7 === 3 ? null : 10 + (i % 9) * 4))
const priced = products.slice(0, 40).map((p, i) => ({ p, i, c: cost(p, i), price: p.noon_price ?? 25 + (i % 11) * 6 }))
let campaignRuleSaved = { min_margin: 1, max_discount: null }
export const campaignRule = () => delay({ ...campaignRuleSaved })
export const setCampaignRule = (minMargin, maxDiscount) => {
  if (role !== 'admin') return fail('ليس لديك صلاحية لهذه العملية')
  campaignRuleSaved = { min_margin: Number(minMargin), max_discount: maxDiscount == null || maxDiscount === '' ? null : Number(maxDiscount) }
  return delay({ ...campaignRuleSaved })
}
export const campaignCheck = (rows, rule = null) => {
  if (!Array.isArray(rows) || !rows.length) return fail('القايمة فاضية')
  const minM = Number(rule ? rule.min_margin : campaignRuleSaved.min_margin)
  const maxD = rule ? (rule.max_discount ?? null) : campaignRuleSaved.max_discount
  return delay(rows.map((r, k) => {
    const hit = priced.find((x) => x.p.sku.toUpperCase() === String(r.sku || '').trim().toUpperCase())
    const price = Number(String(r.price ?? '').replace(/[^0-9.]/g, '')) || null
    const base = { line: k + 1, sku: r.sku, product_id: hit?.p.id ?? null, product_name: hit?.p.product_name ?? null, cost: hit?.c ?? null,
      current_price: hit?.price ?? null, margin_now: hit && hit.c != null ? +((profitAt(hit.c, hit.price) / hit.price) * 100).toFixed(1) : null, campaign_price: price,
      rule_min_margin: minM, rule_max_discount: maxD }
    if (!r.sku) return { ...base, verdict: 'bad_line', note: '' }
    if (!hit) return { ...base, verdict: 'no_product', note: 'الـ SKU مش في الكتالوج' }
    if (hit.c == null) return { ...base, verdict: 'no_cost', note: 'المنتج من غير تكلفة' }
    if (!price) return { ...base, verdict: 'bad_price', note: 'السعر مش رقم' }
    const pr = profitAt(hit.c, price); const m = +((pr / price) * 100).toFixed(1)
    const disc = hit.price ? +((1 - price / hit.price) * 100).toFixed(1) : null
    const floor = +Math.max(priceFor(hit.c, minM), maxD != null && hit.price ? hit.price * (1 - maxD / 100) : 0).toFixed(2)
    const verdict = m < 1 ? 'loss' : (m < minM - 0.05 || (maxD != null && disc > maxD + 0.05)) ? 'below_rule' : 'ok'
    return { ...base, profit: pr, margin: m, breakeven: priceFor(hit.c, 0), floor_price: floor, discount: disc, verdict,
      note: verdict === 'loss' ? `هتخسر ${(-pr).toFixed(2)} ريال في كل قطعة` : verdict === 'below_rule' ? `أقل من القاعدة، أقل سعر مسموح ${floor}` : 'تمام حسب القاعدة' }
  }))
}
export const liquidationList = () => delay(priced.filter(({ i }) => i % 3 === 0).map(({ p, i, c, price }) => {
  const stock = 5 + (i % 6) * 9; const be = display(priceFor(c, 0)); const clr = display(priceFor(c, 5)); const m = c == null ? null : +((profitAt(c, price) / price) * 100).toFixed(1)
  const live = i % 12 !== 6
  const code = !live ? 'fix' : c == null ? 'cost' : m < 0 ? 'pull' : price > clr * 1.03 ? 'discount' : 'ads'
  const action = { fix: 'المنتج مش Live على نون: صلّح الليستنج الأول', cost: 'المنتج من غير تكلفة: كمّل التكلفة عشان نحسب سعر التصفية',
    pull: `بيخسر بالسعر الحالي: اسحبه من نون أو بيعه بسعر التعادل ${be}`, discount: `خصم: نزّل السعر لـ ${clr} (مكسب 5%) ومعاه إعلان`,
    ads: 'السعر قريب من التعادل: إعلان أو عرض كمية (2 بسعر أقل)' }[code]
  return { product_id: p.id, sku: p.sku, product_name: p.product_name, category: p.category, live, stag_status: i % 2 ? 'medium' : 'high',
    stag_label: i % 2 ? 'ركود متوسط' : 'ركود عالي', stock, final_cost: c, locked_value: c == null ? null : +(stock * c).toFixed(2), units_30: i % 4, days_no_sale: 40 + i * 3,
    days_since_in: 90 + i, current_price: price, margin_now: m, profit_now: profitAt(c, price), breakeven: be, clearance_price: clr,
    clearance_margin: clr ? 5.1 : null, action, action_code: code }
}).sort((a, b) => (b.locked_value || 0) - (a.locked_value || 0)))
export const newProductsFollowup = (days = 14) => delay(priced.filter(({ i }) => i % 5 === 1).map(({ p, i, c, price }) => {
  const age = 15 + i * 2; const code = ['not_live', 'buy_box', 'price', 'no_visits', 'no_conversion'][i % 5]
  return { product_id: p.id, sku: p.sku, product_name: p.product_name, category: p.category, first_in_day: new Date(Date.now() - age * 864e5).toISOString().slice(0, 10),
    days_since_in: age, stock: 6 + i, live: code !== 'not_live', issues: code === 'not_live' ? 'INVALID_BRAND' : null, buy_box_pct: code === 'buy_box' ? 30 : 100,
    visitors_30: code === 'no_visits' ? 0 : 40 + i, current_price: price, display_price: display(priceFor(c, 15)), margin_now: 18,
    reason: { not_live: 'مش Live على نون: INVALID_BRAND', buy_box: 'مش كسبان الـ Buy Box (30%)', price: 'السعر أعلى من المقترح بأكتر من 15%',
      no_visits: 'مفيش زيارات: محتاج إعلان أو تحسين العنوان والصور', no_conversion: 'فيه زيارات ومفيش بيع: راجع الصور والسعر والوصف' }[code], reason_code: code }
}).filter((x) => x.days_since_in >= days))
export const productProfit = (days = 30) => delay(priced.filter(({ c }) => c != null).map(({ p, i, c, price }) => {
  const units = Math.round((3 + (i % 8) * 5) * days / 30); const avg = +(price * (0.92 + (i % 4) * 0.03)).toFixed(2); const ppu = profitAt(c, avg)
  return { product_id: p.id, sku: p.sku, product_name: p.product_name, category: p.category, units, cancelled: i % 3, revenue: +(units * avg).toFixed(2), avg_price: avg,
    final_cost: c, profit_per_unit: ppu, profit: +(ppu * units).toFixed(2), margin: +((ppu / avg) * 100).toFixed(1), current_price: price, margin_now: +((profitAt(c, price) / price) * 100).toFixed(1) }
}).sort((a, b) => b.profit - a.profit))
export const returnsReport = () => delay(priced.slice(0, 30).map(({ p, i }) => {
  const d = 20 + i * 3; const u = i % 9 === 4 ? 9 : i % 4; const c = i % 3
  return { product_id: p.id, sku: p.sku, product_name: p.product_name, category: p.category, delivered: d, undeliverable: u, cancelled: c,
    return_rate: +((u * 100) / (d + u)).toFixed(1), cancel_rate: +((c * 100) / (d + u + c)).toFixed(1), unusual: u >= 3 && u / (d + u) > 0.1, store_rate: 3 }
}).filter((x) => x.undeliverable || x.cancelled).sort((a, b) => b.undeliverable - a.undeliverable))
export const costAlerts = () => delay(priced.filter(({ i, c }) => c != null && i % 6 === 2).map(({ p, i, c, price }) => ({
  product_id: p.id, sku: p.sku, product_name: p.product_name, changed_at: new Date(Date.now() - (i + 2) * 864e5).toISOString(),
  old_cost: +(c * 0.8).toFixed(2), new_cost: c, increase_pct: 25, source_po: `P${13000 + i}`, buyer_name: 'أحمد', current_price: price,
  margin_now: +((profitAt(c, price) / price) * 100 - 9).toFixed(1), target_pct: 15, display_price: display(priceFor(c, 15)), price_changed_after: i % 4 === 0,
})))
const expiryRows = [
  { id: 1, product_id: products[2].id, sku: products[2].sku, product_name: products[2].product_name, expiry_date: new Date(Date.now() + 12 * 864e5).toISOString().slice(0, 10), qty: 14, location: 'noon', note: null },
  { id: 2, product_id: products[5].id, sku: products[5].sku, product_name: products[5].product_name, expiry_date: new Date(Date.now() - 3 * 864e5).toISOString().slice(0, 10), qty: 3, location: 'showroom', note: 'دفعة قديمة' },
  { id: 3, product_id: products[9].id, sku: products[9].sku, product_name: products[9].product_name, expiry_date: new Date(Date.now() + 140 * 864e5).toISOString().slice(0, 10), qty: 40, location: 'noon', note: null },
]
let expiryId = 3
const expiryOut = (e) => ({ ...e, days_left: Math.round((Date.parse(e.expiry_date) - Date.parse(new Date().toISOString().slice(0, 10))) / 864e5), final_cost: 12, value: (e.qty || 0) * 12, noon_stock: 20, created_at: now(), created_by_name: 'Osama' })
export const expiryList = (days = 3650) => delay(expiryRows.map(expiryOut).filter((e) => e.days_left <= days).sort((a, b) => a.expiry_date.localeCompare(b.expiry_date)))
export const addProductExpiry = (rows) => {
  if (!editor()) return fail('ليس لديك صلاحية لهذه العملية')
  if (rows.some((r) => !/^\d{4}-\d{2}-\d{2}$/.test(r.expiry_date || ''))) return fail('في صف تاريخه أو كميته أو مكانه مش مظبوط (التاريخ YYYY-MM-DD)')
  const missing = []; let added = 0
  for (const r of rows) {
    const p = products.find((x) => x.sku.toUpperCase() === String(r.sku).trim().toUpperCase() || x.barcode === String(r.sku).trim())
    if (!p) { missing.push(r.sku); continue }
    expiryRows.push({ id: ++expiryId, product_id: p.id, sku: p.sku, product_name: p.product_name, expiry_date: r.expiry_date, qty: r.qty ? Number(r.qty) : null, location: r.location || 'noon', note: r.note || null }); added++
  }
  return delay({ added, missing: [...new Set(missing)] })
}
export const deleteProductExpiry = (id) => { if (!editor()) return fail('ليس لديك صلاحية لهذه العملية'); expiryRows.splice(expiryRows.findIndex((e) => e.id === id), 1); return delay() }

export const managerOverview = () => delay({
  sales: { day: '2026-12-07', units: 812, revenue: 30210, avg_units_7: 905.4, avg_revenue_7: 33120, units_30: 27400, revenue_30: 1008000 },
  stock: { day: '2026-12-07', units: 55157, value: 708400, no_cost: 513 },
  restock: { out: 110, soon: 246, value: 486000 },
  issues: { not_live: 12, buy_box_lost: 41, losing: 38, below_target: 210, cost_up: 10, expired: 1, expiring_30: 1, stagnant: 240, stagnant_value: 37755, stopped: 17, no_cost: 96 },
  movers: {
    up: [{ sku: 'N81001X', product_name: 'منتج تجريبي رقم 2', units_30: 140, units_prev_30: 60, growth_pct: 133.3 }, { sku: 'N81002X', product_name: 'منتج تجريبي رقم 3', units_30: 90, units_prev_30: 50, growth_pct: 80 }],
    down: [{ sku: 'N81003X', product_name: 'منتج تجريبي رقم 4', units_30: 20, units_prev_30: 95, growth_pct: -78.9 }],
  },
})

// ------------------------------------------------------------------ work items by section (mirrors 0050)
const SECTION_SEED = [
  ['rejection', 'رفض نون ومش Live', 'listing', 8], ['content', 'تعديل المحتوى', 'content', 16], ['images', 'تعديل الصور', 'images', 16],
  ['price', 'تعديل السعر', 'price', 8], ['buybox', 'الـ Buy Box', 'buybox', 8], ['restock', 'التوريد والتخزين', 'restock', 24],
  ['liquidation', 'التصفية', 'sales', 24], ['cost', 'التكلفة والبيانات', 'cost', 16], ['listing', 'منتج جديد وإعادة إضافة', 'listing', 16],
  ['ads', 'الإعلانات', 'human', 24], ['conversion', 'مراجعة التحويل', 'human', 24], ['stagnant', 'المنتجات الراكدة', 'sales', 24],
]
const AUTO_CODES = ['rejection', 'content', 'images', 'price', 'buybox', 'cost', 'stagnant']
const LONG = ['liquidation', 'ads', 'conversion', 'stagnant']
const sections = SECTION_SEED.map(([code, name, check_kind, sla_hours], i) => ({
  id: i + 1, code, name, check_kind, sla_hours, active: true, auto_create: false, sort: i + 1,
  term: LONG.includes(code) ? 'long' : 'short', review_days: null, wait_days: 7, success: { min_units: 1, min_lift_pct: 20 }, fill_mode: 'order', distribute: false,
  steps: code === 'price' ? ['السعر الجديد مش أقل من سعر التعادل', 'غيّرت السعر على نون'] : ['صلّحت المطلوب', 'رفعت التعديل على نون'],
  reasons: code === 'price' ? ['السعر أقل من سعر التعادل', 'السعر ماتغيرش على نون'] : ['المشكلة لسه موجودة على نون', 'التعديل مش كامل'],
}))
const sectionMembers = [{ section_id: 4, user_id: 't-abd', role: 'supervisor', sort: 0, daily_cap: null }]
const owners = {}   // product_id → user (0097)
let kpiOpts = { weights: { achievement: 25, quality: 25, on_time: 15, impact: 25, attendance: 10 }, absence_penalty: 10, late_penalty: 3, sample_pct: 10, absence_alert: 2, late_alert: 3, rank_for_all: false }
const samples = []
let teamOpts = { grace_days: 2, self_take: true, buybox_days: 3 }
const awayOf = {}
const workItems = []; const workEvents = []; const workBatches = []
let wiId = 0; let weId = 0; let wbId = 0
const secOf = (id) => sections.find((s) => s.id === id)
const isManager = () => myTeam('team_manage')
const worksIn = (u, sid) => {
  const p = teamPeople.find((x) => x.id === u); if (!p || !p.can_work) return false
  const mem = sectionMembers.filter((m) => m.section_id === sid)
  return mem.some((m) => m.user_id === u) || !mem.some((m) => m.role === 'employee')
}
const supervises = (u, sid) => (u === 'u-1' ? isManager() : false) || sectionMembers.some((m) => m.user_id === u && m.section_id === sid && m.role === 'supervisor')
function wEvent(item, actor, kind, body = null, to_user = null, data = null, at = now()) {
  workEvents.push({ id: ++weId, item_id: item.id, actor, kind, body, to_user, attempt: item.attempt, data, created_at: at })
}
function addWork(sid, sku, o = {}) {
  const p = products.find((x) => x.sku.toUpperCase() === sku.toUpperCase() || (x.partner_sku || '').toUpperCase() === sku.toUpperCase())
  if (!p) return { missing: true }
  const open = workItems.find((w) => w.section_id === sid && w.product_id === p.id && !['confirmed', 'closed'].includes(w.status))
  if (open) return { skipped: open }
  const at = o.created_at || now()
  const w = { id: ++wiId, batch_id: o.batch_id ?? null, section_id: sid, product_id: p.id, sku: p.sku, product_name: p.product_name, partner_sku: p.partner_sku || null,
    reason: o.reason ?? null, target: o.target || {}, before: { price: p.noon_price, margin: -3.2, live: true, stock: 12, value: 480 + p.id * 10, at },
    status: o.to ? 'todo' : 'queue', assignee: o.to || null, rule_id: null, urgent: !!o.urgent, due_at: o.due || null, attempt: 1, returns: 0, returned: false,
    escalated: false, result: null, hold_reason: null, hold_at: null, held_ms: 0, cycle_start: o.to ? at : null, assigned_at: o.to ? at : null, started_at: null,
    submitted_at: null, checked_at: null, confirmed_at: null, closed_at: null, quality: null, created_by: o.by === undefined ? 'u-1' : o.by, created_at: at, note: o.note || null,
    outcome: null, after: null, on_time: null, bounces: 0, cover_for: null, wait_until: null, sales_before: null, sales_after: null, audit: null, ...o.extra }
  if (w.assignee && !owners[p.id]) owners[p.id] = w.assignee
  workItems.push(w); wEvent(w, w.created_by, 'created', w.reason, w.assignee, null, at)
  return { item: w }
}
// seed: a morning's worth of work
;[
  [4, 'N40292817A', { to: 'u-1', reason: 'بيخسر 4.20 ريال في القطعة', target: { price: '109.95' }, urgent: true }],
  [4, 'N50011223A', { to: 'u-1', reason: 'التكلفة زادت 12%', target: { price: '64.45' } }],
  [2, 'N60000001A', { to: 'u-1', reason: 'خانة ناقصة: brand | خانة قيمتها غلط: size' }],
  [1, 'N60000009A', { to: 't-hus', reason: 'INVALID_BRAND' }],
  [2, 'N81000X', { reason: 'خانة ناقصة: model_number' }],
  [3, 'N81001X', { reason: 'صورة 1: LOW_RESOLUTION' }],
  [7, 'N81002X', { reason: 'راكد 90 يوم — 1,240 ريال محبوسة', target: { price: '39.95' } }],
  [10, 'N81003X', { to: 't-abd', reason: 'منتج جديد واقف 21 يوم' }],
  [12, 'N81004X', { to: 'u-1', reason: 'ركود عالي — مباعش من 75 يوم، والمخزون على نون 30' }],
  [2, 'N81005X', { to: 'u-1', reason: 'خانة ناقصة: color' }],
].forEach(([sid, sku, o]) => addWork(sid, sku, o))
{
  const back = workItems.find((w) => w.sku === 'N50011223A')
  Object.assign(back, { attempt: 2, returns: 1, returned: true, result: 'السعر على نون ماتغيرش (لسه 59.95)' })
  wEvent(back, 'u-1', 'submit', 'غيّرت السعر', null, { ms: 1800e3 }, hoursAgo(50)); wEvent(back, null, 'return', back.result, 'u-1', null, hoursAgo(3))
  const rev = workItems.find((w) => w.sku === 'N81003X')
  Object.assign(rev, { status: 'review', submitted_at: hoursAgo(2) }); wEvent(rev, 't-abd', 'submit', 'الحملة شغالة', null, { ms: 3600e3 }, hoursAgo(2))
  const wait = workItems.find((w) => w.sku === 'N81004X')
  Object.assign(wait, { status: 'waiting', submitted_at: hoursAgo(30), wait_until: new Date(Date.now() + 5.5 * 864e5).toISOString(), sales_before: 0, on_time: true })
  wEvent(wait, 'u-1', 'submit', 'نزّلت السعر وعملت عرض', null, { ms: 3000e3 }, hoursAgo(30))
  const bounced = workItems.find((w) => w.sku === 'N81005X')
  Object.assign(bounced, { status: 'doing', started_at: hoursAgo(26), bounces: 1, returned: true, result: 'المنتج ما اتغيّرش على نون من ساعة ما اتبعتلك — اتأكد إنك عدّلته وحفظته على نون وسلّم تاني' })
  wEvent(bounced, 'u-1', 'submit', null, null, { ms: 600e3 }, hoursAgo(25)); wEvent(bounced, null, 'bounced', bounced.result, 'u-1', null, hoursAgo(4))
  const chk = workItems.find((w) => w.sku === 'N60000009A')
  Object.assign(chk, { status: 'checking', submitted_at: hoursAgo(10), result: 'INVALID_BRAND' }); wEvent(chk, 't-hus', 'submit', null, null, { ms: 2400e3 }, hoursAgo(10))
}
// history: confirmed / returned over the last 3 weeks for the reports
for (let i = 0; i < 18; i++) {
  const r = addWork([4, 2, 1, 10][i % 4], `N810${String(30 + i).padStart(2, '0')}X`, { to: ['t-abd', 't-hus', 'u-1'][i % 3], created_at: hoursAgo(30 + i * 24) })
  if (!r.item) continue
  const w = r.item; const sub = hoursAgo(28 + i * 24)
  wEvent(w, w.assignee, 'submit', null, null, { ms: (1 + (i % 4)) * 1800e3 }, sub)
  if (i % 5 === 0) { w.returns = 1; w.attempt = 2; wEvent(w, null, 'return', 'المشكلة لسه موجودة على نون', w.assignee, null, hoursAgo(26 + i * 24)) }
  const unrev = i % 7 === 3
  Object.assign(w, { status: 'confirmed', submitted_at: sub, confirmed_at: hoursAgo(20 + i * 24), result: unrev ? 'اتقفلت بدون مراجعة: نون مارجّعش نتيجة في 2 يوم' : 'اتأكد',
    quality: w.section_id === 10 ? 4 : null, outcome: w.section_id === 10 ? 'approved' : unrev ? 'unreviewed' : 'verified', on_time: i % 4 !== 1 })
  wEvent(w, null, unrev ? 'unreviewed' : 'confirmed', w.result, null, null, w.confirmed_at)
  if (i < 6) samples.push({ id: samples.length + 1, week: hoursAgo(24 * 3).slice(0, 10), item_id: w.id, verdict: null, note: null, reviewed_at: null, reviewed_by: null })
}
const rules = [{ id: 1, name: 'الرواكد لعبدالله', section_id: 7, trigger: 'instant', filters: { stag: ['high', 'medium'] }, mode: 'single',
  targets: [{ user: 't-abd', share: 1 }], threshold: null, over_targets: [], daily_cap: 40, open_cap: null, sort: 1, active: true }]
let ruleId = 1

function applyRules(ids, trigger, dry = false, only = null) {
  const out = []; const given = {}
  const openOf = (u) => workItems.filter((w) => w.assignee === u && ['todo', 'doing', 'hold'].includes(w.status)).length + out.filter((o) => o.user === u).length
  for (const r of rules.filter((x) => (only ? x.id === only : x.active && (trigger === 'daily' || x.trigger === 'instant'))).sort((a, b) => a.sort - b.sort)) {
    const items = workItems.filter((w) => w.status === 'queue' && (!ids || ids.includes(w.id)) && !out.some((o) => o.item_id === w.id) && (!r.section_id || w.section_id === r.section_id)
      && (!r.filters?.text || (w.reason || '').includes(r.filters.text)))
    if (!items.length) continue
    let targets = r.mode === 'threshold' && r.threshold && items.length >= r.threshold ? r.over_targets : r.targets
    if (r.mode === 'single') targets = targets.slice(0, 1)
    for (const w of items) {
      let pick = null; let best = null
      for (const t of targets) {
        if (awayOf[t.user] || !worksIn(t.user, w.section_id)) continue
        if (r.open_cap && openOf(t.user) >= r.open_cap) continue
        const share = ['ratio', 'threshold'].includes(r.mode) ? Math.max(Number(t.share) || 1, 0.01) : 1
        const score = r.mode === 'capacity' ? openOf(t.user) / (teamPeople.find((p) => p.id === t.user)?.capacity || 8) : ((given[t.user] || 0) + 1) / share
        if (best === null || score < best) { best = score; pick = t.user }
      }
      if (!pick) continue
      out.push({ item_id: w.id, user: pick, rule_id: r.id }); given[pick] = (given[pick] || 0) + 1
    }
  }
  if (!dry) out.forEach((o) => { const w = workItems.find((x) => x.id === o.item_id); Object.assign(w, { assignee: o.user, status: 'todo', assigned_at: now(), cycle_start: now(), rule_id: o.rule_id }); wEvent(w, null, 'auto_assign', rules.find((r) => r.id === o.rule_id)?.name, o.user) })
  return out
}

export const teamSectionsInfo = () => delay({
  sections: sections.map((s) => ({ ...s, members: sectionMembers.filter((m) => m.section_id === s.id).map((m) => ({ user: m.user_id, role: m.role, sort: m.sort || 0, daily_cap: m.daily_cap ?? null })),
    open: workItems.filter((w) => w.section_id === s.id && !['confirmed', 'closed'].includes(w.status)).length, queue: workItems.filter((w) => w.section_id === s.id && w.status === 'queue').length })),
  team: teamPeople.filter((p) => p.role !== 'viewer').map((p) => ({ id: p.id, name: p.name, away: !!awayOf[p.id], off: !!awayOf[p.id], capacity: p.capacity, can_work: p.can_work,
    manager: p.id === 'u-1' ? isManager() : p.can_manage, owns: Object.values(owners).filter((u) => u === p.id).length })),
  opts: teamOpts, kpi: kpiOpts,
  me: { manager: isManager(), viewer: role === 'viewer', send: myTeam('team_send'), supervises: sections.filter((s) => supervises('u-1', s.id)).map((s) => s.id), works_in: sections.filter((s) => s.active && worksIn('u-1', s.id)).map((s) => s.id) },
})
const withOwner = (w) => ({ ...w, owner: owners[w.product_id] || null })
export const teamItems = () => {
  const all = isManager() || role === 'viewer'
  return delay(workItems.map(withOwner).filter((w) => (!['confirmed', 'closed'].includes(w.status) || Date.parse(w.confirmed_at || w.closed_at) > Date.now() - 14 * 864e5)
    && (all || w.assignee === 'u-1' || supervises('u-1', w.section_id) || (w.status === 'queue' && worksIn('u-1', w.section_id))))
    .sort((a, b) => (b.urgent - a.urgent) || b.created_at.localeCompare(a.created_at)))
}
export const teamItemDetail = (id) => {
  const w = workItems.find((x) => x.id === id)
  return delay({ ...withOwner(w), now: { ...w.before, price: w.status === 'confirmed' ? (w.before.price || 0) + 5 : w.before.price, at: now() }, events: workEvents.filter((e) => e.item_id === id) })
}
export const teamItemsForSku = (sku) => delay(workItems.filter((w) => w.sku.toUpperCase() === sku.toUpperCase()).map((w) => ({ ...w, section_name: secOf(w.section_id).name, events: workEvents.filter((e) => e.item_id === w.id).length })))
export const teamItemsSend = ({ section, rows, to = null, urgent = false, due = null, note = null }) => {
  if (!myTeam('team_send')) return fail('مش معاك صلاحية تبعت لمهام الفريق')
  const s = secOf(section); if (!s || !s.active) return fail('اختار قسم شغّال')
  if (!rows?.length) return fail('اختار منتج واحد على الأقل')
  if (to && !worksIn(to, section)) return fail('الشخص ده مش في القسم ده أو مش معاه صلاحية يستلم')
  const batch = ++wbId; workBatches.push({ id: batch, section_id: section, note })
  const ids = []; const skipped = []; const missing = []
  for (const r of rows) {
    const p = r.product_id ? products.find((x) => x.id === r.product_id) : null
    const res = addWork(section, p?.sku || r.sku || '', { to, urgent, due, note, reason: r.reason, target: r.target, batch_id: batch })
    if (res.missing) missing.push(r.sku || String(r.product_id))
    else if (res.skipped) skipped.push({ sku: res.skipped.sku, status: res.skipped.status, assignee: res.skipped.assignee, who: res.skipped.assignee ? tName(res.skipped.assignee) : null })
    else ids.push(res.item.id)
  }
  const ruled = !to && ids.length ? applyRules(ids, 'instant').length : 0
  return delay({ batch: ids.length ? batch : null, created: ids.length, by_rules: ruled, skipped, missing })
}
export const teamItemAction = (ids, action, body = null, to = null, data = null) => {
  if (!isTeamWriter()) return fail('ليس لديك صلاحية لهذه العملية')
  const b = body?.trim() || null
  if (['hold', 'notmine', 'return', 'close'].includes(action) && !b) return fail('اكتب السبب')
  if (action === 'approve' && b && !/^[1-5]$/.test(b)) return fail('التقييم من 1 لـ 5')
  if (action === 'assign' && !to) return fail('اختار الشخص')
  let n = 0
  for (const w of workItems.filter((x) => ids.includes(x.id))) {
    const sup = supervises('u-1', w.section_id); const human = secOf(w.section_id).check_kind === 'human'
    const ok = {
      take: w.status === 'queue' && worksIn('u-1', w.section_id) && (sup || teamOpts.self_take),
      assign: sup && !['confirmed', 'closed', 'checking'].includes(w.status) && w.assignee !== to,
      unassign: sup && ['todo', 'doing', 'hold', 'review'].includes(w.status),
      start: w.assignee === 'u-1' && w.status === 'todo',
      hold: (w.assignee === 'u-1' || sup) && ['todo', 'doing'].includes(w.status),
      resume: (w.assignee === 'u-1' || sup) && w.status === 'hold',
      submit: w.assignee === 'u-1' && ['todo', 'doing'].includes(w.status),
      notmine: w.assignee === 'u-1' && ['todo', 'doing', 'hold'].includes(w.status),
      approve: sup && ['review', 'checking'].includes(w.status),
      return: sup && ['review', 'checking', 'confirmed'].includes(w.status),
      close: sup && !['confirmed', 'closed'].includes(w.status),
      reopen: sup && w.status === 'closed',
      comment: true,
    }[action]
    if (!ok) continue
    n++
    if (action === 'take') Object.assign(w, { assignee: 'u-1', status: 'todo', assigned_at: now(), cycle_start: now() })
    if (action === 'assign') { if (to && !worksIn(to, w.section_id)) return fail(`الشخص ده مش في قسم «${secOf(w.section_id).name}»`); Object.assign(w, { assignee: to, status: ['queue', 'review', 'hold'].includes(w.status) ? 'todo' : w.status, escalated: false, assigned_at: now(), cycle_start: now(), hold_at: null, hold_reason: null }) }
    if (action === 'unassign' || action === 'notmine') Object.assign(w, { assignee: null, status: 'queue', hold_at: null, hold_reason: null })
    if (action === 'start') Object.assign(w, { status: 'doing', started_at: w.started_at || now() })
    if (action === 'hold') Object.assign(w, { hold_prev: w.status, status: 'hold', hold_at: now(), hold_reason: b })
    if (action === 'resume') Object.assign(w, { status: w.hold_prev || 'todo', held_ms: w.held_ms + (Date.now() - Date.parse(w.hold_at)), hold_at: null, hold_reason: null })
    if (action === 'submit') {
      const s = secOf(w.section_id); const waiting = s.term === 'long' && s.check_kind === 'sales'
      Object.assign(w, { status: human ? 'review' : waiting ? 'waiting' : 'checking', submitted_at: now(), on_time: true, after: { ...w.before, at: now() },
        ...(waiting ? { wait_until: new Date(Date.now() + s.wait_days * 864e5).toISOString(), sales_before: 0 } : {}) })
    }
    if (action === 'approve') Object.assign(w, { status: 'confirmed', confirmed_at: now(), quality: b ? Number(b) : w.quality, result: 'اعتمده Osama', escalated: false, outcome: 'approved' })
    if (action === 'return') Object.assign(w, { outcome: null, status: (to || w.assignee) ? 'todo' : 'queue', assignee: to || w.assignee, returned: true, returns: w.returns + 1, attempt: w.attempt + 1, result: b, escalated: false, confirmed_at: null, cycle_start: now() })
    if (action === 'close') Object.assign(w, { status: 'closed', closed_at: now(), result: b, outcome: 'closed' })
    if (action === 'reopen') Object.assign(w, { status: w.assignee ? 'todo' : 'queue', closed_at: null, outcome: null })
    wEvent(w, 'u-1', action, b, action === 'assign' ? to : null, action === 'submit' ? { ms: 1200e3, ...(data?.steps ? { steps: data.steps } : {}) } : null)
  }
  if (!n) return fail('الإجراء ده مش متاح على البنود اللي اخترتها')
  return delay(n)
}
const needManager = () => (isManager() ? null : fail('مش معاك صلاحية تدير مهام الفريق'))
export const teamSectionSave = ({ id, name, sla, active, auto, steps, reasons }) => {
  const e = needManager(); if (e) return e
  if (!name || name.trim().length < 2) return fail('اكتب اسم القسم')
  if (!id) { const s = { id: sections.length + 1, code: null, name: name.trim(), check_kind: 'human', sla_hours: sla || 16, active: active ?? true, auto_create: false, sort: sections.length + 1, steps: steps || [], reasons: reasons || [], term: 'short', review_days: null, wait_days: 7, success: { min_units: 1, min_lift_pct: 20 }, fill_mode: 'order', distribute: false }; sections.push(s); return delay(s.id) }
  const s = secOf(id); Object.assign(s, { name: name.trim(), sla_hours: sla ?? s.sla_hours, active: active ?? s.active, auto_create: AUTO_CODES.includes(s.code) ? (auto ?? s.auto_create) : false })
  if (steps) s.steps = steps.filter((x) => x.trim()); if (reasons) s.reasons = reasons.filter((x) => x.trim())
  return delay(id)
}
export const teamSectionMember = (section, user, r) => {
  const e = needManager(); if (e) return e
  const i = sectionMembers.findIndex((m) => m.section_id === section && m.user_id === user)
  if (i >= 0) sectionMembers.splice(i, 1)
  if (r) sectionMembers.push({ section_id: section, user_id: user, role: r, sort: 0, daily_cap: null })
  return delay()
}
export const teamSetAway = (user, away, release = false) => {
  if (user !== 'u-1' && !isManager()) return fail('مش معاك صلاحية')
  awayOf[user] = !!away; let n = 0
  if (away && release) workItems.filter((w) => w.assignee === user && ['todo', 'hold'].includes(w.status)).forEach((w) => { Object.assign(w, { assignee: null, status: 'queue' }); n++ })
  return delay(n)
}
export const teamSettingsSave = (o) => {
  const e = needManager(); if (e) return e
  if (o.grace_days !== undefined && !(o.grace_days >= 1 && o.grace_days <= 14)) return fail('مهلة نون من 1 لـ 14 يوم')
  teamOpts = { ...teamOpts, ...o }; return delay(teamOpts)
}
export const teamRules = () => delay(rules.slice().sort((a, b) => a.sort - b.sort).map((r) => ({ ...r, assigned: workItems.filter((w) => w.rule_id === r.id).length, confirmed: 0, returned: 0 })))
export const teamRuleSave = (r) => {
  const e = needManager(); if (e) return e
  if (!r.name || r.name.trim().length < 2) return fail('اكتب اسم القاعدة')
  const targets = (r.targets || []).filter((t) => t.user); const over = (r.over_targets || []).filter((t) => t.user)
  if (!targets.length) return fail('اختار مين ياخد البنود')
  if (r.mode === 'threshold' && (!r.threshold || !over.length)) return fail('اكتب العدد ومين ياخد لما البنود توصله')
  const row = { trigger: 'instant', filters: {}, mode: 'single', threshold: null, daily_cap: null, open_cap: null, active: true, ...r, targets, over_targets: over, section_id: r.section_id || null }
  if (r.id) Object.assign(rules.find((x) => x.id === r.id), row)
  else rules.push({ ...row, id: ++ruleId, sort: Math.max(0, ...rules.map((x) => x.sort)) + 1 })
  return delay(r.id || ruleId)
}
export const teamRuleAction = (id, action) => {
  const e = needManager(); if (e) return e
  const i = rules.findIndex((r) => r.id === id); const r = rules[i]
  if (action === 'delete') rules.splice(i, 1)
  if (action === 'on' || action === 'off') r.active = action === 'on'
  if (action === 'up' || action === 'down') {
    const sorted = rules.slice().sort((a, b) => a.sort - b.sort); const k = sorted.indexOf(r); const o = sorted[action === 'up' ? k - 1 : k + 1]
    if (o) { const t = r.sort; r.sort = o.sort; o.sort = t }
  }
  return delay()
}
export const teamRulesDryRun = (rule = null) => delay(applyRules(null, 'daily', true, rule).map((o) => {
  const w = workItems.find((x) => x.id === o.item_id); return { item_id: o.item_id, user: o.user, rule_id: o.rule_id, sku: w.sku, section_id: w.section_id, reason: w.reason }
}))
export const teamRulesRun = () => { const e = needManager(); if (e) return e; return delay(applyRules(null, 'daily').length) }
// ------------------------------------------------------------------ the cycle, the weekly sample, KPI (mirrors 0097)
export const teamSectionCycleSave = (id, c) => {
  const e = needManager(); if (e) return e
  const s = secOf(id); if (!s) return fail('القسم مش موجود')
  if (c.review_days !== undefined && c.review_days !== null && c.review_days !== '' && !(Number(c.review_days) >= 1 && Number(c.review_days) <= 30)) return fail('مدة مراجعة نون من 1 لـ 30 يوم')
  if (c.wait_days !== undefined && !(Number(c.wait_days) >= 1 && Number(c.wait_days) <= 90)) return fail('فترة الانتظار من 1 لـ 90 يوم')
  if (c.term) s.term = c.term
  if ('review_days' in c) s.review_days = c.review_days === '' || c.review_days == null ? null : Number(c.review_days)
  if (c.wait_days !== undefined) s.wait_days = Number(c.wait_days)
  s.success = { ...s.success, ...(c.min_units !== undefined ? { min_units: Math.max(1, Number(c.min_units)) } : {}), ...(c.min_lift_pct !== undefined ? { min_lift_pct: Number(c.min_lift_pct) } : {}) }
  if (c.fill_mode) s.fill_mode = c.fill_mode
  if (typeof c.distribute === 'boolean') s.distribute = c.distribute
  return delay()
}
export const teamSectionMemberCap = (section, user, sort, cap) => {
  const e = needManager(); if (e) return e
  if (cap != null && !(cap >= 1 && cap <= 10000)) return fail('السعة اليومية من 1 لـ 10000')
  const m = sectionMembers.find((x) => x.section_id === section && x.user_id === user)
  if (!m) return fail('الشخص ده مش في القسم — ضيفه الأول')
  if (sort != null) m.sort = sort
  m.daily_cap = cap ?? null
  return delay()
}
export const teamOwnerSet = (skus, user) => {
  const e = needManager(); if (e) return e
  let n = 0
  for (const sku of skus) { const p = products.find((x) => x.sku.toUpperCase() === String(sku).trim().toUpperCase()); if (!p) continue; if (user) owners[p.id] = user; else delete owners[p.id]; n++ }
  return delay(n)
}
export const teamAuditList = () => {
  const e = needManager(); if (e) return e
  return delay(samples.map((a) => ({ ...withOwner(workItems.find((w) => w.id === a.item_id)), sample_id: a.id, week: a.week, verdict: a.verdict, sample_note: a.note, reviewed_at: a.reviewed_at, reviewed_by: a.reviewed_by }))
    .sort((x, y) => (x.verdict === null ? 0 : 1) - (y.verdict === null ? 0 : 1)))
}
export const teamAuditDecide = (id, ok, note = null) => {
  const e = needManager(); if (e) return e
  const a = samples.find((x) => x.id === id); if (!a) return fail('العينة مش موجودة')
  if (!ok && !note?.trim()) return fail('اكتب إيه اللي مش مظبوط')
  Object.assign(a, { verdict: ok ? 'ok' : 'bad', note: note?.trim() || null, reviewed_at: now(), reviewed_by: 'u-1' })
  const w = workItems.find((x) => x.id === a.item_id); w.audit = a.verdict
  wEvent(w, 'u-1', ok ? 'audit_ok' : 'audit_bad', note?.trim() || null)
  if (!ok) { Object.assign(w, { status: 'todo', outcome: null, confirmed_at: null, returned: true, returns: w.returns + 1, attempt: w.attempt + 1, result: `مراجعة العينة: ${note.trim()}`, cycle_start: now() }); wEvent(w, 'u-1', 'return', w.result, w.assignee) }
  return delay()
}
function kpiOf(u, from, to) {
  const inR = (v) => v && v >= from && v < to
  const done = workItems.filter((w) => w.assignee === u && ['verified', 'unreviewed', 'approved', 'improved', 'not_improved'].includes(w.outcome) && inR(w.confirmed_at || w.closed_at))
  const success = done.filter((w) => w.outcome !== 'not_improved').length
  const judged = done.filter((w) => w.outcome !== 'unreviewed')
  const first = judged.filter((w) => !w.returns && !w.bounces && w.audit !== 'bad').length
  const sub = workItems.filter((w) => w.assignee === u && inR(w.submitted_at) && w.on_time != null)
  const better = done.filter((w) => w.outcome === 'improved').length; const worse = done.filter((w) => w.outcome === 'not_improved').length
  const days = Math.max(1, Math.round((Math.min(Date.parse(to), Date.now()) - Date.parse(from)) / 864e5 * 6 / 7))
  const cap = sectionMembers.filter((m) => m.user_id === u && m.daily_cap).reduce((a, m) => a + m.daily_cap, 0) || teamPeople.find((p) => p.id === u)?.capacity || 8
  const r1 = (x) => Math.round(x * 10) / 10
  const ach = r1(Math.min(100, (success * 100) / (cap * days)))
  const q = judged.length ? r1((first * 100) / judged.length) : null
  const t = sub.length ? r1((sub.filter((w) => w.on_time).length * 100) / sub.length) : null
  const imp = better + worse ? r1((better * 100) / (better + worse)) : null
  const att = { 'u-1': { work_days: 14, absent: 0, late: 1, score: 97 }, 't-abd': { work_days: 14, absent: 2, late: 3, score: 71 }, 't-hus': { work_days: 14, absent: 0, late: 0, score: 100 } }[u] || null
  const parts = [['achievement', ach], ['quality', q], ['on_time', t], ['impact', imp], ['attendance', att?.score ?? null]].filter(([, v]) => v != null)
  const wsum = parts.reduce((a, [k]) => a + kpiOpts.weights[k], 0)
  return { from: from.slice(0, 10), to: to.slice(0, 10), capacity: cap, work_days: days, achievement: ach, quality: q, on_time: t, impact: imp, attendance: att?.score ?? null,
    score: wsum ? r1(parts.reduce((a, [k, v]) => a + v * kpiOpts.weights[k], 0) / wsum) : null,
    counts: { success, unreviewed: done.filter((w) => w.outcome === 'unreviewed').length, first_ok: first, judged: judged.length, submitted: sub.length, on_time: sub.filter((w) => w.on_time).length,
      improved: better, not_improved: worse, bounced: workEvents.filter((e) => e.kind === 'bounced' && workItems.find((w) => w.id === e.item_id)?.assignee === u).length,
      returned: workEvents.filter((e) => ['return', 'escalated'].includes(e.kind) && inR(e.created_at) && workItems.find((w) => w.id === e.item_id)?.assignee === u).length, audit_bad: done.filter((w) => w.audit === 'bad').length },
    hr: att }
}
const monthStart = (d = new Date()) => new Date(Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), 1)).toISOString()
function todayOf(u) {
  const t0 = new Date(); t0.setHours(0, 0, 0, 0); const a = t0.toISOString()
  return { closed: workItems.filter((w) => w.assignee === u && w.confirmed_at >= a && w.outcome !== 'not_improved').length, submitted: workItems.filter((w) => w.assignee === u && w.submitted_at >= a).length,
    returned: workEvents.filter((e) => ['return', 'escalated', 'bounced'].includes(e.kind) && e.created_at >= a && workItems.find((w) => w.id === e.item_id)?.assignee === u).length,
    open: workItems.filter((w) => w.assignee === u && ['todo', 'doing', 'hold'].includes(w.status)).length,
    waiting: workItems.filter((w) => w.assignee === u && ['checking', 'waiting', 'review'].includes(w.status)).length, late: 0,
    capacity: sectionMembers.filter((m) => m.user_id === u && m.daily_cap).reduce((x, m) => x + m.daily_cap, 0) || teamPeople.find((p) => p.id === u)?.capacity || 8 }
}
const pastMonths = (u) => [1, 2, 3].map((k) => { const d = new Date(); d.setUTCDate(1); d.setUTCMonth(d.getUTCMonth() - k); return { month: d.toISOString().slice(0, 10), score: { 'u-1': [78, 72, 69], 't-abd': [64, 70, 61], 't-hus': [85, 81, 88] }[u]?.[k - 1] ?? 70 } })
export const teamKpiMe = () => delay({ today: todayOf('u-1'), month: kpiOf('u-1', monthStart(), new Date(Date.now() + 864e5).toISOString()),
  months: pastMonths('u-1').map((m) => ({ ...m, data: { score: m.score } })), weights: kpiOpts.weights, rank: kpiOpts.rank_for_all ? 2 : null })
export const teamKpiTeam = (month = null) => {
  const e = needManager(); if (e) return e
  const from = month ? new Date(month).toISOString() : monthStart()
  const to = (() => { const d = new Date(from); d.setUTCMonth(d.getUTCMonth() + 1); return d.toISOString() })()
  const people = teamPeople.filter((p) => p.can_work).map((p) => ({ user: p.id, name: p.name, today: todayOf(p.id), ...kpiOf(p.id, from, to), trend: pastMonths(p.id).reverse() }))
    .sort((a, b) => (b.score ?? -1) - (a.score ?? -1))
  return delay({ month: from.slice(0, 10), live: !month || from === monthStart(), weights: kpiOpts.weights, people })
}
export const teamKpiSettingsSave = (o) => {
  const e = needManager(); if (e) return e
  if (o.weights) {
    const w = { ...kpiOpts.weights, ...Object.fromEntries(Object.entries(o.weights).map(([k, v]) => [k, Number(v)])) }
    const sum = Object.values(w).reduce((a, b) => a + b, 0)
    if (sum !== 100) return fail(`مجموع الأوزان لازم يكون 100 (دلوقتي ${sum})`)
    kpiOpts = { ...kpiOpts, weights: w }
  }
  for (const k of ['absence_penalty', 'late_penalty', 'sample_pct', 'absence_alert', 'late_alert']) if (o[k] !== undefined && o[k] !== '') kpiOpts[k] = Number(o[k])
  if (typeof o.rank_for_all === 'boolean') kpiOpts.rank_for_all = o.rank_for_all
  return delay(kpiOpts)
}
export const teamManagerBoard = () => {
  const e = needManager(); if (e) return e
  return delay({
    sections: sections.filter((s) => s.active).map((s) => { const l = workItems.filter((w) => w.section_id === s.id)
      return { id: s.id, name: s.name, term: s.term, distribute: s.distribute, queue: l.filter((w) => w.status === 'queue').length, open: l.filter((w) => ['todo', 'doing', 'hold'].includes(w.status)).length,
        checking: l.filter((w) => w.status === 'checking').length, waiting: l.filter((w) => w.status === 'waiting').length, review: l.filter((w) => w.status === 'review').length,
        escalated: l.filter((w) => w.escalated).length, late: s.id === 4 ? 1 : 0, closed_30: l.filter((w) => w.outcome && w.outcome !== 'closed' && w.outcome !== 'not_improved').length } }),
    audit_pending: samples.filter((a) => !a.verdict).length,
    attendance: teamPeople.filter((p) => p.can_work).map((p) => { const a = kpiOf(p.id, monthStart(), now()).hr; return a && { user: p.id, name: p.name, ...a, alert: a.absent >= kpiOpts.absence_alert || a.late >= kpiOpts.late_alert } }).filter(Boolean),
    hr_pending: role === 'admin' ? 3 : null, owners: Object.keys(owners).length })
}
export const teamItemsReport = (from, to) => {
  const inR = (v) => v && v >= from && v < to
  const ev = workEvents.filter((e) => inR(e.created_at))
  const conf = workItems.filter((w) => inR(w.confirmed_at))
  const subm = ev.filter((e) => e.kind === 'submit'); const back = ev.filter((e) => ['return', 'escalated'].includes(e.kind))
  const ownerOf = (e) => workItems.find((w) => w.id === e.item_id)
  const avg = (a) => (a.length ? Math.round(a.reduce((x, y) => x + y, 0) / a.length) : null)
  const all = isManager() || role === 'viewer'
  const people = teamPeople.filter((p) => p.role !== 'viewer' && (all || p.id === 'u-1')).map((p) => ({
    u: p.id, name: p.name, submitted: subm.filter((e) => e.actor === p.id).length, confirmed: conf.filter((w) => w.assignee === p.id).length,
    first_ok: conf.filter((w) => w.assignee === p.id && !w.returns).length, returned: back.filter((e) => ownerOf(e)?.assignee === p.id).length,
    avg_ms: avg(subm.filter((e) => e.actor === p.id).map((e) => e.data?.ms || 0)), recurred: 0,
    quality: (() => { const q = conf.filter((w) => w.assignee === p.id && w.quality).map((w) => w.quality); return q.length ? q.reduce((a, b) => a + b, 0) / q.length : null })(),
    open_now: workItems.filter((w) => w.assignee === p.id && !['confirmed', 'closed'].includes(w.status)).length, late: 0 }))
  const secs = !all ? [] : sections.map((s) => ({ id: s.id, name: s.name, check_kind: s.check_kind,
    created: workItems.filter((w) => w.section_id === s.id && inR(w.created_at)).length,
    submitted: subm.filter((e) => ownerOf(e)?.section_id === s.id).length, confirmed: conf.filter((w) => w.section_id === s.id).length,
    first_ok: conf.filter((w) => w.section_id === s.id && !w.returns).length, returned: back.filter((e) => ownerOf(e)?.section_id === s.id).length,
    avg_ms: avg(subm.filter((e) => ownerOf(e)?.section_id === s.id).map((e) => e.data?.ms || 0)), recurred: 0,
    open_now: workItems.filter((w) => w.section_id === s.id && !['confirmed', 'closed'].includes(w.status)).length,
    queue_now: workItems.filter((w) => w.section_id === s.id && w.status === 'queue').length,
    oldest_open: workItems.filter((w) => w.section_id === s.id && !['confirmed', 'closed'].includes(w.status)).map((w) => w.created_at).sort()[0] || null,
    impact_n: s.check_kind === 'human' ? conf.filter((w) => w.section_id === s.id).length : 0, impact_sold: s.check_kind === 'human' ? Math.floor(conf.filter((w) => w.section_id === s.id).length / 2) : 0,
    quality: null, lift_n: s.code === 'price' ? 4 : 0, units_before: s.code === 'price' ? 12 : null, units_after: s.code === 'price' ? 31 : null }))
  const weeks = []
  for (let t = Date.parse(from); t < Date.parse(to); t += 7 * 864e5) {
    const a = new Date(t).toISOString(); const z = new Date(t + 7 * 864e5).toISOString()
    weeks.push({ week: a.slice(0, 10), created: workItems.filter((w) => w.created_at >= a && w.created_at < z).length, confirmed: workItems.filter((w) => w.confirmed_at && w.confirmed_at >= a && w.confirmed_at < z).length })
  }
  return delay({ work_days: Math.max(1, Math.round((Date.parse(to) - Date.parse(from)) / 864e5 * 6 / 7)), people, sections: secs, weekly: all ? weeks : [],
    rules: all ? rules.map((r) => ({ id: r.id, name: r.name, assigned: workItems.filter((w) => w.rule_id === r.id).length, confirmed: 0, returned: 0 })) : [],
    reasons: [{ reason: 'المشكلة لسه موجودة على نون', n: back.length }].filter((x) => x.n) })
}

// ------------------------------------------------------------------ notifications (mirrors 0051)
const NOTIFY_SEED = [
  ['item_urgent', 'بند عاجل اتبعتلك', 'employee', 'instant', true, true, {}], ['item_new', 'بنود جديدة اتبعتتلك', 'employee', 'digest', true, false, {}],
  ['item_returned', 'بند رجعلك من فحص الليل', 'employee', 'digest', true, false, {}], ['item_returned_review', 'بند رجّعه المراجع', 'employee', 'instant', true, false, {}],
  ['item_due_soon', 'بند فاضل على مهلته ساعة', 'employee', 'instant', false, false, { minutes: 60 }], ['item_late', 'بند عدّى المهلة', 'employee', 'digest', true, false, {}],
  ['comment', 'تعليق على بند أو مهمة ليك', 'employee', 'instant', false, false, {}], ['task_new', 'مهمة عامة جديدة', 'employee', 'instant', true, false, {}],
  ['task_returned', 'مهمة رجعتلك للتعديل', 'employee', 'instant', true, false, {}], ['task_review', 'مهمة مستنية مراجعتك', 'employee', 'digest', true, false, {}],
  ['item_escalated', 'بند رجع للمرة التالتة ومحتاج قرارك', 'supervisor', 'instant', true, true, {}], ['item_notmine', 'موظف قال «مش قسمي»', 'supervisor', 'instant', false, false, {}],
  ['queue_stale', 'بنود في الطابور من غير توزيع', 'supervisor', 'twice', true, false, { hours: 4 }], ['review_stale', 'بنود مستنية مراجعتك', 'supervisor', 'twice', true, false, { hours: 4 }],
  ['biz_not_live', 'منتج مهم وقف Live أو اترفض وعليه مخزون', 'manager', 'instant', true, false, { top: 50, min_value: 500 }],
  ['biz_buybox', 'منتج من الأعلى مبيعًا خسر الـ Buy Box', 'manager', 'instant', true, false, { top: 50 }],
  ['biz_losing', 'منتج بيبيع وبقى بيخسر', 'manager', 'instant', true, false, { top: 50 }], ['sync_failed', 'مزامنة نون أو Odoo وقفت', 'manager', 'instant', true, true, { hours: 30 }],
  ['weekly_team', 'تقرير الفريق الأسبوعي', 'manager', 'weekly', true, false, {}],
  ['monitor_daily', 'ملخص متابعة الأجهزة الصبح (امبارح)', 'manager', 'digest', true, false, {}],
]
const notifyTypes = NOTIFY_SEED.map(([code, label, audience, timing, email, locked, params], i) => ({ code, label, audience, timing, email, active: true, locked, params, sort: i }))
const mutes = new Set()
let notifs = null; let nId = 0
function seedNotifs() {
  notifs = []
  const push = (code, title, body, link, at, extra = {}) => notifs.push({ id: ++nId, code, title, body, link, n: 1, at, seen: false, open: true, ...extra })
  const forMe = teamTaskRows.filter((t) => t.to_user === 'u-1' && t.status === 'new' && !(t.send_at && t.send_at > now()))
  forMe.forEach((t) => push('task_new', `${tName(t.from_user)} بعتلك مهمة: ${t.type}`, t.note, `team/tasks?view=inbox&open=${t.id}`, t.created_at))
  teamTaskRows.filter((t) => t.from_user === 'u-1' && t.status === 'review').forEach((t) => push('task_review', `${tName(t.to_user)} سلّم «${t.type}» للمراجعة`, null, `team/tasks?view=sent&open=${t.id}`, t.status_at || t.created_at))
  push('item_urgent', 'بند عاجل في «تعديل السعر»: N40292817A', 'بيخسر 4.20 ريال في القطعة', 'team/mine', hoursAgo(1))
  push('biz_losing', 'N81005X بيخسر 3.10 ريال في القطعة', 'منتج تجريبي رقم 6 — رقم 4 في المبيعات، السعر 49.95', 'product/N81005X', hoursAgo(2))
  push('item_returned', 'رجعلك N50011223A في «تعديل السعر»', 'السعر على نون ماتغيرش (لسه 59.95)', 'team/mine', hoursAgo(3), { seen: true })
  push('item_late', 'N81040X عدّى المهلة في «تعديل المحتوى»', null, 'team/mine', hoursAgo(30), { open: false, seen: true })
}
const typeOf = (c) => notifyTypes.find((t) => t.code === c)
export const notifyList = () => {
  if (!notifs) seedNotifs()
  return delay(notifs.filter((x) => typeOf(x.code).active && (typeOf(x.code).locked || !mutes.has(x.code)))
    .map((x) => ({ ...x, urgent: typeOf(x.code).locked || typeOf(x.code).audience === 'manager', timing: typeOf(x.code).timing }))
    .sort((a, b) => (b.open - a.open) || b.at.localeCompare(a.at)))
}
export const notifySeen = (ids = null) => {
  if (!notifs) seedNotifs()
  let n = 0
  notifs.forEach((x) => { if (!x.seen && (!ids || ids.includes(x.id))) { x.seen = true; n++ } })
  return delay(n)
}
const notifyManager = () => role === 'admin'
export const notifySettings = () => delay({ types: notifyTypes.map((t) => ({ ...t, muted: mutes.has(t.code) })), manager: notifyManager(), email: 'osama@shop.test' })
export const notifyTypeSave = (code, { timing = null, email = null, active = null, params = null }) => {
  if (!notifyManager()) return fail('مش معاك صلاحية')
  const t = typeOf(code)
  const allowed = ['weekly_team', 'monitor_weekly'].includes(code) ? ['weekly'] : code === 'monitor_daily' ? ['digest'] : ['queue_stale', 'review_stale'].includes(code) ? ['twice', 'page'] : ['instant', 'digest', 'page']
  if (timing && !allowed.includes(timing)) return fail('التوقيت ده مش متاح للإشعار ده')
  if (t.locked && active === false) return fail('الإشعار ده مايتقفلش')
  if (params) for (const [k, v] of Object.entries(params)) if (!(k in t.params) || !/^[0-9]+$/.test(String(v))) return fail(`القيمة «${k}» لازم تكون رقم صحيح`)
  Object.assign(t, { timing: timing ?? t.timing, email: email ?? t.email, active: active ?? t.active, params: params ? { ...t.params, ...Object.fromEntries(Object.entries(params).map(([k, v]) => [k, Number(v)])) } : t.params })
  return delay()
}
export const notifyMute = (code, mute) => {
  if (typeOf(code).locked) return fail('الإشعار ده مايتكتمش')
  if (mute) mutes.add(code); else mutes.delete(code)
  return delay()
}

// ------------------------------------------------------------------ sales for any period, pinned costs (mirrors 0052)
export const noonProductMoney = (sku, from, to) => {
  if (!(Date.parse(to) >= Date.parse(from))) return fail('الفترة غلط')
  const n = sku === 'N40292817A' ? 28 : 0
  const sales = n * 32.2, fees = -Math.round(n * 12.4 * 100) / 100, adj = n ? -21.5 : 0, cost = n * 13.32, ads = Math.round(sales * 0.04 * 100) / 100
  return delay({ from, to, fees_until: '2026-11-25', estimated_from: n ? '2026-11-26' : null, settled_units: n,
    sales: Math.round(sales * 100) / 100, fees, referral_fee: Math.round(fees * 0.3 * 100) / 100, fulfillment_fee: Math.round(fees * 0.7 * 100) / 100,
    adjustments: adj, fee_pct: n ? Math.round(-100 * (fees + adj) / sales * 10) / 10 : null, manager: true,
    cost: Math.round(cost * 100) / 100, ads, net: Math.round((sales + fees + adj - cost - ads) * 100) / 100, no_cost: false,
    orders: { items: n + 5, cancelled: n ? 3 : 0, returned: n ? 2 : 0 } })
}
export const noonProductSales = (sku, from, to) => {
  const a = Date.parse(from); const b = Date.parse(to)
  if (!(b >= a)) return fail('الفترة غلط')
  const days = Math.round((b - a) / 864e5) + 1
  if (days > 731) return fail('أقصى فترة سنتين')
  const unitsOf = (t) => (sku === 'N40292817A' ? Math.round(Math.abs(Math.sin(t / 864e5 / 3)) * 4) : 0)
  const daily = []
  for (let t = a; t <= b; t += 864e5) {
    const u = unitsOf(t)
    daily.push({ day: new Date(t).toISOString().slice(0, 10), units: u, revenue: u * 55, visitors: 20, total_visitors: 24, buy_box_pct: 90, stock: 12, days: 1 })
  }
  let rows = daily
  if (days > 120) {
    const wk = {}
    for (const d of daily) {
      const dt = new Date(d.day + 'T00:00:00Z'); dt.setUTCDate(dt.getUTCDate() - ((dt.getUTCDay() + 6) % 7))
      const k = dt.toISOString().slice(0, 10)
      const w = (wk[k] = wk[k] || { day: k, units: 0, revenue: 0, visitors: 0, total_visitors: 0, buy_box_pct: 90, stock: 12, days: 0 })
      w.units += d.units; w.revenue += d.revenue; w.visitors += d.visitors; w.total_visitors += d.total_visitors; w.days++
    }
    rows = Object.values(wk)
  }
  const units = daily.reduce((s, d) => s + d.units, 0)
  let prevUnits = 0
  for (let t = a - days * 864e5; t < a; t += 864e5) prevUnits += unitsOf(t)
  const best = daily.filter((d) => d.units > 0).sort((x, y) => y.units - x.units)[0]
  return delay({ from, to, days, bucket: days > 120 ? 'week' : 'day', last_day: '2026-11-29', rows,
    total: { units, revenue: units * 55, visitors: days * 20, days_sold: daily.filter((d) => d.units > 0).length, buy_box_pct: 90, conversion: units ? +(units * 100 / (days * 20)).toFixed(2) : null, best_day: best ? { day: best.day, units: best.units } : null },
    prev: { from: new Date(a - days * 864e5).toISOString().slice(0, 10), to: new Date(a - 864e5).toISOString().slice(0, 10), units: prevUnits, revenue: prevUnits * 55 } })
}
export const pinnedCosts = () => delay(products.filter((p) => p.cost_locked).map((p, i) => ({
  id: p.id, sku: p.sku, product_name: p.product_name, unit_price: p.unit_price, final_cost: p.final_cost,
  pinned_at: i === 0 ? '2026-08-20T10:00:00Z' : p.cost_updated_at || hoursAgo(200), note: i === 0 ? 'سعر المورد الجديد' : null, pinned_by: 'Osama',
  odoo_price: i === 0 ? Number(p.unit_price) * 1.12 : Number(p.unit_price), odoo_po: 'P00412', odoo_vendor: 'مورد', odoo_checked_at: hoursAgo(20),
  diff_pct: i === 0 ? 12 : 0,
})))
// two generated products get a pinned (manual) cost to start with
products.filter((p) => /^N810(5[0-1])X$/.test(p.sku))
  .forEach((p, i) => Object.assign(p, { unit_price: 25 + i, gross_cost: 25 + i, final_cost: 25 + i, cost_locked: true, match_status: 'manual_cost', cost_updated_at: '2026-08-20T10:00:00Z' }))
export const storeDaily = (days = 60) => {
  const out = []
  for (let i = days - 1; i >= 0; i--) {
    const t = Date.UTC(2026, 11, 7) - i * 864e5
    const units = Math.round(760 + Math.sin(i / 3) * 140 + (i % 7 === 2 ? -180 : 0) + (days - i) * 2)
    out.push({ day: new Date(t).toISOString().slice(0, 10), units, revenue: units * 37 })
  }
  out[out.length - 1] = { ...out[out.length - 1], units: 812, revenue: 30210 }
  return delay(out)
}

// ------------------------------------------------------------------ system health (mirrors 0053)
let noonJobs = 0
export const productsCheck = (codes) => {
  const want = [...new Set(codes.map((c) => String(c).trim().toUpperCase()).filter(Boolean))]
  if (!want.length) return Promise.reject(new Error('ابعت كود منتج واحد على الأقل'))
  const items = []; const notFound = []
  const SAMPLE = [
    [{ k: 'not_live', level: 'bad', section: 'rejection', text: 'مش Live على نون: الصورة الأساسية مرفوضة (وعليه 14 قطعة مخزون)' },
     { k: 'no_sales', level: 'bad', section: 'ads', text: 'مابعش ولا قطعة في آخر 30 يوم وعليه 14 قطعة' },
     { k: 'why', level: 'why', section: 'rejection', text: 'السبب: المنتج مش Live، صلّحه الأول' },
     { k: 'losing', level: 'bad', section: 'price', text: 'بيخسر 4.20 ر.س في كل قطعة بسعر 39.95، أقل سعر مناسب 46.95' }],
    [{ k: 'ok', level: 'ok', section: null, text: 'تمام، والهامش 24%' },
     { k: 'selling', level: 'info', section: null, text: 'بيبيع كويس: باع 25 في آخر 30 يوم، والمخزون 17 يكفي 20 يوم' }],
    [{ k: 'very_slow', level: 'bad', section: 'liquidation', text: 'بطيء جدًا: باع 1 بس في آخر 30 يوم، والمخزون 11 يكفي 330 يوم' },
     { k: 'why', level: 'why', section: 'price', text: 'السبب: بيتشاف ومحدش بيشتري، 210 زائر واشترى 1 (0.5%)' },
     { k: 'suggest', level: 'action', section: 'price', price: 62.95, margin: 17, text: 'المقترح: الهامش 33% عالي على السرعة دي، نزّل لهامش 17% = سعر 62.95 بدل 79.95' }],
    [{ k: 'new_no_sale', level: 'warn', section: 'ads', text: 'وصل من 10 يوم ومابعش لسه (الـ 4 قطعة اللي في آخر 30 يوم اتباعوا قبل ما يوصل)' },
     { k: 'buy_box', level: 'warn', section: 'buybox', text: 'ماسكين الـ Buy Box 62% بس من الزوار' },
     { k: 'below_target', level: 'warn', section: 'price', text: 'الهامش 9% تحت الهدف 15%، السعر المناسب 52.95' }],
    [{ k: 'slow', level: 'warn', section: 'liquidation', text: 'بطيء: باع 4 في آخر 30 يوم، والمخزون 12 يكفي 90 يوم' },
     { k: 'why', level: 'why', section: 'ads', text: 'السبب: زوار قليلين، 12 زائر في آخر 30 يوم بدل 60؛ محتاج إعلان أو ظهور' },
     { k: 'with_team', level: 'info', section: null, text: 'عليه شغل مفتوح مع الفريق في: التسعير' },
     { k: 'no_cost', level: 'warn', section: 'price', text: 'من غير تكلفة: الربح مش معروف' }],
    [{ k: 'ok', level: 'ok', section: null, text: 'تمام، والهامش 18%' },
     { k: 'new_stock', level: 'info', section: null, text: 'بداية كويسة: باع 4 في آخر 30 يوم، منهم 3 من ساعة ما وصل من 10 يوم' }],
  ]
  for (const code of want) {
    const hits = products.filter((p) => p.sku.toUpperCase() === code || (p.partner_sku || '').toUpperCase() === code || (p.barcode || '') === code)
    if (!hits.length) { notFound.push(code); continue }
    for (const p of hits) {
      const checks = SAMPLE[p.id % SAMPLE.length]
      const level = checks.some((x) => x.level === 'bad') ? 'bad' : checks.some((x) => x.level === 'warn') ? 'warn' : 'ok'
      items.push({ code, matched_by: p.sku.toUpperCase() === code ? 'sku' : (p.partner_sku || '').toUpperCase() === code ? 'partner_sku' : 'barcode',
        product_id: p.id, sku: p.sku, partner_sku: p.partner_sku || null, name: p.product_name, barcode: p.barcode,
        price: 40 + (p.id % 7) * 11, cost: p.final_cost, margin: [-8, 24, 41, 18, 22, null][p.id % 6], profit: 3, display_price: 46.95,
        avg_price_90: 39, units_30: [0, 42, 0, 30, 11, 0][p.id % 6], units_prev_30: [0, 40, 1, 28, 20, 9][p.id % 6], stock: [14, 120, 60, 8, 35, 3][p.id % 6],
        buy_box_pct: 62, live: p.id % 6 !== 0, cover_days: [null, 20, 330, null, 90, null][p.id % 6], arrived_days: [null, 40, 70, 10, 50, 10][p.id % 6],
        sold_since_arrival: [0, 25, 1, 0, 4, 3][p.id % 6], quantity: p.quantity, quantity_source: p.quantity_source, level, checks })
    }
  }
  const rank = { bad: 0, warn: 1, ok: 2 }
  items.sort((a, b) => rank[a.level] - rank[b.level])
  return delay({ target_pct: 20, sales_day: '2026-12-08', stock_from: '2026-11-29', rules: checkRulesMock, items, not_found: notFound.sort() })
}
export const activityTimeline = (hours = 24) => {
  const t = Date.now(); const from = new Date(Math.floor(t / 36e5) * 36e5 - (hours - 1) * 36e5)
  const at = (h, m = 0) => new Date(t - h * 36e5 + m * 6e4).toISOString()
  const ev = [
    { lane: 'noon', at: at(10.5), end: at(10.5, -22), status: 'completed', title: 'مزامنة نون الكاملة', detail: '27 منتج جديد · 1240 محدّث · 8,218 سطر مبيعات' },
    { lane: 'noon', at: at(0.5), end: at(0.45), status: 'completed', title: 'قراية مبيعات نون', detail: '8,218 سطر مبيعات' },
    { lane: 'noon', at: at(4.2), end: at(4.1), status: 'completed', title: 'تحديث 3 منتجات من نون', detail: 'من صفحة المنتج' },
    { lane: 'noon', at: at(19.5), end: at(19.4), status: 'failed', title: 'قراية مبيعات نون', detail: 'تقرير المبيعات لسه ماجهزش من نون' },
    { lane: 'odoo', at: at(7.3), end: at(7.2), status: 'completed', title: 'تحديث التكلفة من Odoo', detail: '3 تكلفة جديدة · 5 تحتاج مراجعة' },
    { lane: 'odoo', at: at(2.6), end: null, status: 'running', title: 'تحديث التكلفة من Odoo (يدوي)', detail: 'شغال دلوقتي…' },
    { lane: 'import', at: at(5.1), end: at(5.05), status: 'warn', title: 'استيراد noon-catalog.xlsx', detail: '12 جديد · 40 محدّث · 2 أخطاء' },
    { lane: 'alerts', at: at(10.2), end: null, status: 'info', title: '6 تنبيهات جديدة', detail: 'منتج بيخسر (3)، فقدنا الـ Buy Box (2)، منتج مش Live' },
    { lane: 'alerts', at: at(1.8), end: null, status: 'info', title: 'تنبيه جديد', detail: 'شغلانة رجعت' },
  ]
  if (role === 'admin') ev.push({ lane: 'backup', at: at(13), end: at(12.9), status: 'completed', title: 'نسخة احتياطية', detail: '18.0 ميجا · على Google Drive' })
  const team = [3, 2.5, 1.5, 0.2, 6, 5, 4].map((h, i) => ({ at: new Date(Math.floor((t - h * 36e5) / 36e5) * 36e5).toISOString(), done: i % 3, acts: 2 + i * 2 }))
  return delay({ now: new Date(t).toISOString(), from: from.toISOString(), events: ev.filter((e) => Date.parse(e.at) >= from.getTime()), team })
}
export const systemHealth = () => delay({
  now: now(),
  noon_full: { id: 16, status: 'completed', trigger: 'scheduled', started_at: hoursAgo(9), finished_at: hoursAgo(8.5), error: null,
    catalog: { new: 27, products: { new: 27, updated: 1240 } } },
  noon_sales: { id: 17, status: 'completed', started_at: hoursAgo(0.3), finished_at: hoursAgo(0.25), sales: { rows: 8218 }, catch_up: true, last_day: '2026-12-08' },
  noon_running: noonJobs > 0,
  odoo: costRuns[0] || null,
  backup: backups[0] || null,
  notify: { at: hoursAgo(0.2), smtp: false, sent: 0, failed: 0, waiting: 4 },
  notify_waiting: 2,
  backfill: null,
})
export const runJob = (job) => {
  if (role !== 'admin') return fail('تشغيل المزامنات من هنا للمدير بس')
  if (!['noon_full', 'noon_sales', 'notify'].includes(job)) return fail('مزامنة مش معروفة')
  return delay({ ok: true, message: job === 'notify' ? 'بدأ فحص الإشعارات وإرسال الإيميلات — دقيقة' : 'بدأت قراية مبيعات نون — حوالي 5 دقايق' })
}

// صافي الربح: a stable made-up month (same shape as public.net_profit)
export const netProfit = (from, to) => {
  if (!(role === 'admin')) return fail('صافي الربح للمديرين بس')
  const last = '2026-12-12'; const cut = '2026-12-06'
  const add = (s, k) => { const d = new Date(`${s}T00:00:00Z`); d.setUTCDate(d.getUTCDate() + k); return d.toISOString().slice(0, 10) }
  const t2 = to || last; const f2 = from || add(t2, -29)
  const days = Math.round((Date.parse(t2) - Date.parse(f2)) / 864e5) + 1
  const rnd = (i) => { const x = Math.sin(i * 9301 + 49297) * 233280; return x - Math.floor(x) }
  const names = ['شامبو بالأرجان 400 مل', 'جهاز قياس ضغط', 'كريم مرطب للبشرة الجافة', 'مكواة شعر', 'مجفف شعر احترافي', 'فيتامين د 1000', 'ميزان حرارة رقمي',
    'جل غسول وجه', 'مشط حراري', 'كمامات طبية 50', 'رباط ضاغط للركبة', 'زيت أرجان نقي', 'فرشاة أسنان كهربائية', 'جهاز استنشاق', 'واقي شمس 50']
  const cats = ['العناية بالشعر', 'أجهزة طبية', 'العناية بالبشرة', 'مكملات', 'مستلزمات طبية']
  const products = []; let S = 0, F = 0, A = 0, C = 0, AD = 0, NC = 0, NCN = 0
  for (let i = 0; i < 48; i++) {
    const units = Math.round(4 + rnd(i) * 140 * days / 30); const price = Math.round(25 + rnd(i + 99) * 140)
    const sales = units * price; const noCost = i % 11 === 7
    const feeP = 0.255 + rnd(i + 7) * (i % 9 === 3 ? 0.12 : 0.04)
    const fees = -Math.round(sales * feeP); const adj = -Math.round(sales * 0.015 * rnd(i + 3))
    const cost = noCost ? null : Math.round(sales * (0.32 + rnd(i + 5) * (i % 6 === 1 ? 0.5 : 0.25)))
    const ads = Math.round(sales * 0.043)
    const net = cost === null ? null : sales + fees + adj - cost - ads
    if (cost === null) { NC += sales; NCN += 1 } else { S += sales; F += fees; A += adj; C += cost; AD += ads }
    products.push({ product_id: 9000 + i, sku: `N${(70000000 + i * 1373).toString()}A`, name: `${names[i % names.length]}${i >= names.length ? ` (${Math.floor(i / names.length) + 1})` : ''}`,
      category: cats[i % cats.length], units, sales, fees: fees + adj, cost, ads, net, fee_pct: Math.round(-1000 * (fees + adj) / sales) / 10, est: true, known: true })
  }
  products.sort((a, b) => b.sales - a.sales)
  const daily = []; const netAll = S + F + A - C - AD
  for (let k = 0; k < days; k++) {
    const d = add(f2, k); const w = 0.75 + rnd(k + 400) * 0.5
    daily.push({ d, sales: Math.round(S / days * w), net: Math.round(netAll / days * w * (k === 5 ? -0.3 : 1)), nc_sales: Math.round(NC / days), est: d > cut })
  }
  const estFrom = daily.find((x) => x.est)?.d || null
  return delay({ from: f2, to: t2, days, last_actual_day: cut, last_sales_day: last, ads_pct: 4.3, contract_pct: 25, ads_estimated: true,
    totals: { units: products.reduce((a, x) => a + x.units, 0), sales: S, fees: F, adj: A, cost: C, ads: AD, net: netAll, nc_sales: NC, nc_units: 40, nc_products: NCN, unmatched: 3,
      est_sales: estFrom ? Math.round(S * 0.2) : 0, est_from: estFrom },
    prev: { from: add(f2, -days), to: add(f2, -1), sales: Math.round(S * 0.93), net: Math.round(netAll * 0.9), has: true },
    daily, products })
}
export const noonBasePrice = (sku) => delay(sku === 'N40292817B' ? { price: 119, is_active: true, checked_at: '2026-12-14T10:03:00Z' } : null)
export const runningOffers = () => delay([
  { sku: 'N40292817B', product_name: 'شامبو بالأرجان', category: 'Hair Care', status: 'running', kind: 'campaign', own_price: 120, final_price: 99, discount_pct: 17.5,
    report_price: 99, sale_price: null, sale_start: null, sale_end: null, profit: -2.1, margin: -2.5, target_price: 104.95, cost: 60, units_7: 4, units_prev_7: 1, live: true, noon_stock: 12 },
  { sku: 'N60000002A', product_name: 'جهاز قياس ضغط', category: 'Health', status: 'running', kind: 'sale', own_price: 200, final_price: 180, discount_pct: 10,
    report_price: 180, sale_price: 180, sale_start: '2026-12-10', sale_end: '2026-12-15', profit: 22.5, margin: 15.6, target_price: 170.45, cost: 90, units_7: 0, units_prev_7: 3, live: true, noon_stock: 4 },
  { sku: 'Z832C7AA93E094C289AF5Z-1', product_name: 'ماتشا', category: 'Health', status: 'ended', kind: 'campaign', own_price: 109.9, final_price: 109.9, discount_pct: 12.6,
    report_price: 96.03, sale_price: null, sale_start: null, sale_end: null, profit: 20.6, margin: 25, target_price: 98.45, cost: 50, units_7: 0, units_prev_7: 0, live: true, noon_stock: 10 },
])
export const productSummary = (sku) => {
  const p = products.find((x) => x.sku === sku)
  if (!p) return delay(null)
  const daily = Array.from({ length: 30 }, (_, i) => (i % 4 === 0 ? 0 : (i * 7) % 5))
  return delay({ final_price: p.noon_price, price_basis: 'live', price_checked_at: '2026-12-15T07:03:00Z', own_price: p.noon_price ? Math.round(p.noon_price * 1.2) : null,
    sale_end: '2026-12-18', discount_pct: p.noon_price ? 16.7 : null, cost: p.final_cost, unit_price: p.unit_price, quantity: p.quantity,
    profit: p.final_cost ? 23.34 : null, margin: p.final_cost ? 27.1 : null, target_price: 80.17, target_pct: 15,
    units_30: daily.reduce((a, b) => a + b, 0), units_prev_30: 31, buy_box_pct: 90, daily, sales_to: '2026-12-14', live: true, noon_stock: 12 })
}
export const navCounts = () => delay({ catalog: products.length, noon_at: '2026-12-15T10:03:00Z', losing: 259, review: 12, offers_losing: 56, team: 5, monitor_alerts: mon.alerts.filter((a) => a.status === 'open').length })
const IMG = 'data:image/svg+xml;utf8,' + encodeURIComponent('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 40 40"><rect width="40" height="40" fill="#e8f0fe"/><circle cx="20" cy="17" r="8" fill="#3866df"/><rect x="10" y="28" width="20" height="5" rx="2" fill="#3866df"/></svg>')
export const productImages = (skus) => delay(Object.fromEntries((skus || []).filter((s, i) => i % 3 !== 2).map((s) => [s.toUpperCase(), IMG])))
export const productsCheckAll = () => productsCheck(products.map((p) => p.sku)).then((r) => ({ ...r, not_found: [], whole_catalog: true }))

// ------------------------------------------------------------------ «رقيب» متابعة الأجهزة
const mon = (() => {
  const today = new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo' }).format(new Date())
  const at = (d, hhmm) => new Date(`${d}T${hhmm}:00+02:00`).toISOString()
  // the departments are the team's sections; the employees are the team (database 0082)
  const groups = [{ id: 1, name: 'خدمة العملاء', active: true, supervisors: ['u-1'], members: 5 }, { id: 2, name: 'المخزن', active: true, supervisors: [], members: 2 }]
  const names = ['أحمد علي', 'منى حسن', 'كريم سامي', 'سارة يوسف', 'محمود فتحي', 'نهى عادل']
  const employees = names.map((n, i) => ({ id: i + 1, full_name: n, group_id: i < 4 ? 1 : 2, group: i < 4 ? 'خدمة العملاء' : 'المخزن', profile_id: `p-${i + 1}`, role: 'editor', user_active: true, active: true, consent_at: i === 5 ? null : '2026-12-01', notes: null, devices: i === 5 ? 0 : 1 }))
  employees.push({ id: 7, full_name: 'Osama', group_id: 1, group: 'خدمة العملاء', profile_id: 'u-1', role: 'admin', user_active: true, active: false, consent_at: null, notes: null, devices: 0 })
  const states = ['active', 'active', 'idle', 'suspicious', 'offline', 'no_device']
  const apps = [['chrome.exe', 'مطبخ - YouTube - Google Chrome'], ['chrome.exe', 'Noon Seller Center'], ['WhatsApp.exe', 'WhatsApp'], ['explorer.exe', ''], [null, null], [null, null]]
  const summary = (i) => (i >= 4 ? { first: null, last: null, work: 0, idle: 0, locked: 0, suspicious: 0, online: 0, activity: null }
    : { first: at(today, `09:${String(5 + i * 9).padStart(2, '0')}`), last: new Date().toISOString(), work: 260 - i * 40, idle: 20 + i * 9, locked: 12, suspicious: i === 3 ? 47 : 0, online: 300, activity: 78 - i * 11 })
  const live = employees.filter((e) => e.active).map((e, i) => ({
    id: e.id, name: e.full_name, group: e.group, group_id: e.group_id, device: i < 5 ? `PC-0${i + 1}` : null, device_id: `d-${i + 1}`, agent_version: '1.0.0',
    online: i < 4, last_seen: i < 4 ? new Date().toISOString() : at(today, '08:10'), state: states[i], app: apps[i][0], title: apps[i][1], today: summary(i), last_shot: null,
    on_break: null,
  }))
  // منى in a prayer break (database 0080)
  Object.assign(live[1], { state: 'break', app: null, title: null, on_break: { since: new Date(Date.now() - 12 * 60000).toISOString(), reason: 'prayer', label: 'صلاة' } })
  const minutes = []
  for (let m = 9 * 60 + 5; m < 15 * 60 + 40; m++) {
    const st = m >= 12 * 60 + 15 && m < 12 * 60 + 45 ? 'break' : m >= 14 * 60 && m < 14 * 60 + 20 ? 'away'
      : m >= 13 * 60 && m < 13 * 60 + 30 ? 'locked' : m >= 11 * 60 + 10 && m < 11 * 60 + 57 ? 'suspicious' : (m % 37) < 5 ? 'idle' : 'active'
    const a = st === 'locked' || (st === 'break' && m < 12 * 60 + 25) ? [null, null] : m % 90 < 50 ? ['EXCEL.EXE', 'تقرير المبيعات.xlsx'] : ['chrome.exe', 'Noon Seller Center — Orders']
    minutes.push([at(today, `${String(Math.floor(m / 60)).padStart(2, '0')}:${String(m % 60).padStart(2, '0')}`), st, ...a])
  }
  const periods = [
    { id: 1, kind: 'break', reason: 'lunch', label: 'غدا', source: 'button', from: at(today, '12:15'), to: at(today, '12:45'), auto_ended: false, minutes: 30, rejected: false, reviewed_by: null },
    { id: 2, kind: 'away', reason: 'meeting', label: 'اجتماع', source: 'asked', from: at(today, '14:00'), to: at(today, '14:20'), auto_ended: false, minutes: 20, rejected: false, reviewed_by: null },
  ]
  const shots = Array.from({ length: 9 }, (_, i) => ({
    id: `00000000-0000-0000-0000-0000000005${String(10 + i)}`, at: at(today, `${String(9 + i % 7).padStart(2, '0')}:${String(10 + i * 4).padStart(2, '0')}`),
    employee_id: 4, employee: 'سارة يوسف', w: 1280, h: 720, black: false, same_as_before: i === 4, app: i % 2 ? 'chrome.exe' : 'EXCEL.EXE', title: i === 3 ? 'مطبخ - YouTube' : 'Noon', state: i === 4 ? 'suspicious' : 'active',
  }))
  const devices = employees.slice(0, 5).map((e, i) => ({
    id: `d-${i + 1}`, hostname: `PC-0${i + 1}`, employee_id: e.id, employee: e.full_name, group: e.group, os: 'Windows 10 Pro 22H2 (x64)', agent_version: '1.0.0',
    status: 'active', ring: i === 0 ? 'pilot' : 'stable', enrolled_at: '2026-12-10T08:00:00Z', last_seen_at: live[i].last_seen, online: i < 4,
    clock_skew_ms: i === 2 ? 420000 : 800, config_ok: i !== 1, last_ip: '41.33.0.1',
    health: i === 4 ? null : { svc_mb: 6.1 + i, svc_cpu: 0.1, col_mb: i === 3 ? 71.5 : 11.2 + i, col_cpu: i === 3 ? 2.6 : 0.3, ram_mb: 4096, ram_free_mb: 820 - i * 100, disk_free_mb: 41000, queue_mb: 0.4, cores: 2 },
    health_at: i === 4 ? null : '2026-12-16T09:00:00Z',
    health_7d: i === 4 ? null : { mem_avg: 17.9 + i, mem_max: i === 3 ? 84 : 21 + i, cpu_avg: i === 3 ? 2.4 : 0.4, cpu_max: i === 3 ? 6.5 : 1.2 },
    users: [{ win_sid: `S-1-5-21-1000-${i}`, win_name: `PC-0${i + 1}\\user`, employee_id: null, last_seen: '2026-12-16T08:00:00Z' }],
    update: i === 0 ? { offered: '1.0.3', failures_today: 6, last_failed_at: new Date().toISOString(), why: 'download: HTTP 502: release download failed (403)' }
      : i === 2 ? { offered: '1.0.3', failures_today: 0, last_failed_at: null, why: null } : { offered: null, failures_today: 0, last_failed_at: null, why: null },
  }))
  const levels = [{ scope: 'company', employee_id: null, updated_at: '2026-12-10T08:00:00Z', settings: {
    screenshots_per_hour: 6, screenshot_max_width: 1280, screenshot_quality: 60, screenshot_blur: false, screenshots_outside_hours: false, idle_after_seconds: 180,
    track_titles: true, heartbeat_seconds: 60, upload_seconds: 300, work_days: [0, 1, 2, 3, 4, 6], work_start: '09:00', work_end: '17:00', timezone: 'Africa/Cairo', tray_icon: true, screenshot_keep_days: 90,
    break_button: true, break_max_minutes: 60, ask_away: true, ask_away_minutes: 10 } },
  { scope: 'employee', employee_id: 5, updated_at: '2026-12-11T08:00:00Z', settings: { screenshots_per_hour: 2 } }]
  const releases = [{ version: '1.0.1', ring: 'pilot', rollout_percent: 100, yanked: false, notes: 'تحسين استهلاك الذاكرة', created_at: '2026-12-15T10:00:00Z', size: 6291456, devices: 1 },
    { version: '1.0.0', ring: 'stable', rollout_percent: 100, yanked: false, notes: null, created_at: '2026-12-10T10:00:00Z', size: 6188000, devices: 4 }]
  const audit = [{ id: 3, at: '2026-12-16T09:40:00Z', actor: 'Osama', action: 'screenshot_viewed', target: shots[0].id, detail: { employee_id: 4, taken_at: shots[0].at } },
    { id: 2, at: '2026-12-15T09:00:00Z', actor: 'Osama', action: 'policy_set', target: 'employee:5', detail: { screenshots_per_hour: 2 } },
    { id: 1, at: '2026-12-10T08:00:00Z', actor: null, action: 'device_enrolled', target: 'd-1', detail: { hostname: 'PC-01' } }]
  const A = (id, kind, label, severity, employee_id, device, title, extra = {}) => ({ id, kind, label, severity, employee_id, employee: names[employee_id - 1],
    group: employees[employee_id - 1].group, device_id: `d-${employee_id}`, device, day: today, started_at: at(today, '11:10'), ended_at: at(today, '11:57'),
    title, detail: {}, status: 'open', handled_by: null, handled_at: null, note: null, created_at: at(today, '11:20'), updated_at: at(today, '11:58'), ...extra })
  const alerts = [
    A(1, 'injected_input', 'حركة ماوس أو كيبورد من برنامج', 'high', 4, 'PC-04', '47 دقيقة فيها حركة من برنامج مش من إيد (من 11:10 لـ 11:56)'),
    A(2, 'mouse_only', 'ماوس بيتحرك من غير كيبورد لفترة طويلة', 'medium', 3, 'PC-03', '52 دقيقة ورا بعض الماوس بيتحرك ومفيش ولا زرار اتداس، على نفس الشاشة (chrome.exe) من 13:02 لـ 13:53'),
    A(3, 'offline_in_hours', 'الجهاز وقف يبعت وقت الشغل', 'medium', 5, 'PC-05', 'PC-05 مبعتش أي حاجة من 08:10 (وقت الشغل)', { ended_at: null }),
    A(4, 'clock_changed', 'ساعة الجهاز متغيّرة', 'medium', 3, 'PC-03', 'ساعة PC-03 متقدمة بـ 7 دقيقة عن الوقت الحقيقي',
      { status: 'dismissed', handled_by: 'Osama', handled_at: at(today, '12:00'), note: 'اتظبطت' }),
  ]
  const rules = [['injected_input', 'حركة ماوس أو كيبورد من برنامج', true, 'high', { min_minutes: 5 }], ['mouse_only', 'ماوس بيتحرك من غير كيبورد لفترة طويلة', true, 'medium', { min_minutes: 45 }],
    ['frozen_screen', 'الشاشة نفس الصورة كذا مرة ورا بعض', true, 'medium', { min_repeats: 3 }], ['service_tamper', 'حد حاول يوقف برنامج المتابعة', true, 'high', {}],
    ['offline_in_hours', 'الجهاز وقف يبعت وقت الشغل', true, 'medium', { min_minutes: 20 }], ['clock_changed', 'ساعة الجهاز متغيّرة', true, 'medium', { min_minutes: 5 }],
    ['collector_unstable', 'جامع البيانات بيقف كتير', true, 'low', { min_count: 5 }], ['late_start', 'تأخير في بداية اليوم', false, 'low', { grace_minutes: 15 }], ['punch_no_pc', 'بصم ومفيش شغل على الجهاز', true, 'medium', { min_minutes: 60 }], ['pc_no_punch', 'شغّال على الجهاز ومابصمش', true, 'low', { min_minutes: 60 }], ['unproductive_long', 'وقت كتير على حاجات غير منتجة', false, 'low', { min_minutes: 60 }], ['update_stuck', 'الجهاز مش بيتحدّث', true, 'medium', { min_failures: 5, min_minutes: 30 }], ['attendance_repeat', 'غياب أو تأخير متكرر الأسبوع ده', true, 'medium', { absent_days: 2, late_days: 3 }],
    ['idle_long', 'خمول طويل وقت الشغل', false, 'low', { min_minutes: 45 }]]
    .map(([kind, label, enabled, severity, params]) => ({ kind, label, enabled, severity, params, open: alerts.filter((a) => a.kind === kind && a.status === 'open').length }))
  const notes = [{ id: 2, employee_id: 4, day: '2026-12-10', body: 'كان في مشوار للشركة', by: 'Osama', at: '2026-12-10T12:00:00Z', mine: true, can_delete: true }, { id: 1, employee_id: 4, day: today, body: 'اتكلمت معاه عن التأخير', by: 'Osama', at: new Date().toISOString(), mine: true, can_delete: true }]
  return { mutes: [], notes, today, groups, employees, live, minutes, periods, shots, devices, levels, releases, audit, alerts, rules, cats: [{ match: 'app', pattern: 'excel.exe', kind: 'productive' }, { match: 'title', pattern: 'noon seller', kind: 'productive' }, { match: 'title', pattern: 'youtube', kind: 'unproductive' }, { match: 'title', pattern: 'facebook', kind: 'unproductive' }] }
})()
const shotSvg = (id) => `data:image/svg+xml;utf8,${encodeURIComponent(`<svg xmlns="http://www.w3.org/2000/svg" width="1280" height="720"><rect width="1280" height="720" fill="#dfe6f1"/><rect width="1280" height="48" fill="#2b5797"/><rect x="40" y="90" width="760" height="560" fill="#fff"/><g fill="#c8d1de">${Array.from({ length: 14 }, (_, i) => `<rect x="60" y="${110 + i * 38}" width="${300 + ((i * 97 + id.length * 13) % 420)}" height="18"/>`).join('')}</g><rect x="840" y="90" width="400" height="300" fill="#fff"/><text x="860" y="140" font-size="28" fill="#2b5797">${id.slice(-3)}</text></svg>`)}`
export const monitor = {
  live: () => delay(mon.live),
  day: (id, d) => {
    const e = mon.employees.find((x) => x.id === Number(id))
    const has = Number(id) <= 4
    return delay({
      employee: { id: e.id, name: e.full_name, group: e.group, code: e.code }, day: d || mon.today,
      shift: { start: '09:00', end: '17:00', work_day: true, hr: Number(id) === 1, punch: Number(id) <= 3 ? { in: '08:56', out: '17:04' } : null },
      summary: has ? { first: mon.minutes[0][0], last: mon.minutes[mon.minutes.length - 1][0], work: mon.minutes.filter((m) => m[1] === 'active').length, idle: mon.minutes.filter((m) => m[1] === 'idle').length, locked: 30, suspicious: 47,
        break: mon.minutes.filter((m) => m[1] === 'break').length, away: mon.minutes.filter((m) => m[1] === 'away').length, online: mon.minutes.length - 10, activity: 71 } : { work: 0, idle: 0, locked: 0, suspicious: 0, break: 0, away: 0, online: 0 },
      minutes: has ? mon.minutes.map((m) => (mon.periods.find((p) => p.rejected && m[1] === (p.kind === 'away' ? 'away' : 'break') && m[0] >= p.from && m[0] < p.to) ? [m[0], 'idle', m[2], m[3]] : m)) : [],
      periods: has ? mon.periods : [],
      apps: has ? [{ app: 'EXCEL.EXE', minutes: 170 }, { app: 'chrome.exe', minutes: 120 }, { app: 'WhatsApp.exe', minutes: 14 }] : [],
      events: has ? [{ at: mon.minutes[0][0], kind: 'logon', data: {} }, { at: mon.minutes[130][0], kind: 'collector_hung', data: {} }, { at: mon.minutes[200][0], kind: 'guard_started_service', data: {} }] : [],
      screenshots: ls.getItem('mockNoShots') ? null : has ? mon.shots.slice(0, 6) : [],
    })
  },
  reviewPeriod: (id, rejected) => {
    Object.assign(mon.periods.find((p) => p.id === id), { rejected, reviewed_by: rejected ? 'Osama' : null })
    return delay(null)
  },
  screenshots: (e) => delay(mon.shots.filter((s) => !e || s.employee_id === Number(e))),
  /** «جهازي» (0099): Osama's own days, built from the attendance mock (employee 1) */
  me: async (from, to) => {
    if (ls.getItem('mockNotFollowed')) return delay({ followed: false })
    const rows = (await monitor.attendance(from, to)).filter((r) => r.employee_id === 1)
    return delay({ followed: true, consent_at: '2026-12-01', from, to,
      shift: { start: workHours.start, end: workHours.end, days: workHours.days, hr: false },
      collects: { screenshots_per_hour: 6, screenshots_outside_hours: false, screenshot_blur: false, track_titles: true, screenshot_keep_days: 90, break_button: true, ask_away: true },
      devices: [{ hostname: 'DESKTOP-OSAMA', version: '1.0.3', last_seen: new Date().toISOString() }],
      days: rows.map((r) => ({ day: r.day, work_day: r.work_day, off: r.off, punch: r.punch, first: r.first, last: r.last, work: r.work, idle: r.idle, break: r.break, away: r.away, locked: r.locked })),
      periods: mon.periods.map((p) => ({ kind: p.kind, label: p.label, source: p.source, from: p.from, to: p.to, auto_ended: false, minutes: p.minutes, rejected: !!p.rejected, reviewed: !!p.reviewed_by })) })
  },
  trend: (employeeId, weeks = 8) => {
    const sat = (() => { const d = new Date(`${mon.today}T12:00:00Z`); d.setUTCDate(d.getUTCDate() - ((d.getUTCDay() + 1) % 7)); return d })()
    return delay(Array.from({ length: weeks }, (_, i) => {
      const d = new Date(sat); d.setUTCDate(d.getUTCDate() - 7 * (weeks - 1 - i))
      const last = i === weeks - 1; const work = last ? 900 : 1900 + ((i * 137 + employeeId * 53) % 500)
      const pr = Math.round(work * (0.55 + (i % 4) * 0.06)); const un = Math.round(work * 0.1)
      return { week: d.toISOString().slice(0, 10), work_days: last ? 2 : 6, present: last ? 2 : 6 - (i % 3 === 0 ? 1 : 0), absent: i % 3 === 0 && !last ? 1 : 0,
        late_days: i % 2, work, activity: 70 + (i % 5) * 3, kinds: { productive: pr, unproductive: un, neutral: work - pr - un } }
    }))
  },
  teamTrend: async (groupId = null, weeks = 8) => (await monitor.trend(1, weeks)).map((w) => {
    const n = groupId ? 2 : 6; const m = (v) => v * n
    return { ...w, people: n, work_days: m(w.work_days), present: m(w.present), absent: m(w.absent), late_days: m(w.late_days), work: m(w.work),
      kinds: { productive: m(w.kinds.productive), unproductive: m(w.kinds.unproductive), neutral: m(w.kinds.neutral) } }
  }),
  overtime: async (from, to) => {
    const rows = await monitor.attendance(from, to)
    return rows.filter((r) => r.first && (r.employee_id === 1 || (r.employee_id === 3 && !r.work_day)))
      .map((r) => r.work_day ? { employee_id: r.employee_id, day: r.day, before: 20, after: 45, off_day: 0 } : { employee_id: r.employee_id, day: r.day, before: 0, after: 0, off_day: 90 })
  },
  hours: (from, to, groupId = null, employeeId = null) => {
    const out = []; const n = employeeId ? 1 : groupId ? 2 : 6
    for (const dow of [6, 0, 1, 2, 3, 4]) for (let h = 8; h <= 19; h++) {
      const busy = h >= 9 && h < 17 ? (h === 13 ? 25 : 48) : h === 17 ? 20 : 6
      out.push({ dow, hour: h, days: 2, active: Math.round(busy * n * 2 * (dow === 4 ? 0.8 : 1)), online: Math.round(58 * n * 2) })
    }
    return delay(out)
  },
  alertMutes: () => delay(mon.mutes.slice()),
  muteAlert: (employeeId, kind, days, note = null) => {
    mon.mutes = mon.mutes.filter((m) => !(m.employee_id === employeeId && m.kind === kind))
    if (!days) return delay(null)
    const d = new Date(`${mon.today}T12:00:00Z`); d.setUTCDate(d.getUTCDate() + days - 1); const until = d.toISOString().slice(0, 10)
    const rule = mon.rules.find((r) => r.kind === kind)
    mon.mutes.push({ employee_id: employeeId, employee: mon.employees.find((e) => e.id === employeeId)?.full_name, kind, label: rule?.label || kind, until, note, by: 'Osama' })
    return delay(until)
  },
  dayNotes: (employeeId, from, to) => delay(mon.notes.filter((x) => x.employee_id === Number(employeeId) && x.day >= from && x.day <= to)),
  addDayNote: (employeeId, day, body) => { const id = Date.now(); mon.notes.unshift({ id, employee_id: Number(employeeId), day, body, by: 'Osama', at: new Date().toISOString(), mine: true, can_delete: true }); return delay(id) },
  deleteDayNote: (id) => { mon.notes = mon.notes.filter((x) => x.id !== id); return delay(null) },
  daysOff: (from, to) => {
    const plus = (n) => { const d = new Date(`${mon.today}T12:00:00Z`); d.setUTCDate(d.getUTCDate() + n); return d.toISOString().slice(0, 10) }
    const leaves = [
      { employee_id: 5, name: 'محمود فتحي', kind: 'annual', label: 'إجازة سنوية', from: plus(0), to: plus(1), days: 2, status: 'approved' },
      { employee_id: 2, name: 'منى حسن', kind: 'casual', label: 'إجازة عارضة', from: plus(-3), to: plus(-3), days: 1, status: 'approved' },
      { employee_id: 1, name: 'أحمد علي', kind: 'annual', label: 'إجازة سنوية', from: plus(5), to: plus(7), days: 3, status: 'pending' },
    ].filter((l) => l.from <= to && l.to >= from)
    return delay({ holidays: holidays.filter((h) => h.day >= from && h.day <= (to > plus(60) ? to : plus(60))), leaves })
  },
  attendance: (from, to) => {
    const out = []
    for (let d = new Date(`${from}T12:00:00Z`); d <= new Date(`${to}T12:00:00Z`); d.setUTCDate(d.getUTCDate() + 1)) {
      const day = d.toISOString().slice(0, 10); const hol = holidays.find((h) => h.day === day)
      mon.employees.filter((e) => e.active).forEach((e, i) => {
        // a holiday for everyone; employee 5 is on leave every third day (0084)
        const off = hol ? `إجازة رسمية: ${hol.name}` : d.getUTCDay() !== 5 && i === 4 && d.getUTCDate() % 3 === 0 ? 'إجازة سنوية' : null
        const wd = d.getUTCDay() !== 5 && !off
        const absent = wd && i === 5
        const s = !wd || absent ? null : mon.live[Math.min(i, 3)].today
        out.push({ employee_id: e.id, name: e.full_name, group: e.group, day, work_day: wd, shift_start: '09:00', shift_end: '17:00',
          first: s?.first || null, last: s?.last || null, work: s?.work || 0, idle: s?.idle || 0, locked: s?.locked || 0, suspicious: s?.suspicious || 0,
          break: s ? 30 + (i % 3) * 10 : 0, away: s && i === 0 ? 20 : 0,
          activity: s?.activity ?? null, late: s ? (i === 2 ? 34 : 5) : null, absent, off,
          // HR fingerprint (0097): the first three punch; the third one punched but the PC came 1h20 later
          punch: wd && i < 3 ? { in: ['08:56', '09:02', '08:15'][i], out: ['17:04', '16:58', '17:30'][i] } : null })
      })
    }
    return delay(out.reverse())
  },
  /** same shape as public.monitor_report (0078), built from the attendance mock */
  report: async (from, to, groupId = null, employeeId = null) => {
    const rows = (await monitor.attendance(from, to)).reverse()
      .filter((r) => (!employeeId || r.employee_id === employeeId) && (!groupId || mon.employees.find((e) => e.id === r.employee_id).group_id === groupId))
    const sum = (rs, k) => rs.reduce((a, r) => a + (r[k] || 0), 0)
    const act = (rs) => { const w = sum(rs, 'work'); const i = sum(rs, 'idle'); return w + i ? Math.round((100 * w) / (w + i)) : null }
    const emps = mon.employees.filter((e) => rows.some((r) => r.employee_id === e.id)).map((e, i) => {
      const rs = rows.filter((r) => r.employee_id === e.id); const present = rs.filter((r) => r.first)
      const late = present.filter((r) => r.late > 15)
      return { id: e.id, name: e.full_name, group_id: e.group_id, group: e.group, work_days: rs.filter((r) => r.work_day).length, present: present.length,
        absent: rs.filter((r) => r.absent).length, off_days: rs.filter((r) => r.off).length, late_days: late.length, late_minutes: sum(late, 'late'), work: sum(rs, 'work'), idle: sum(rs, 'idle'),
        locked: sum(rs, 'locked'), suspicious: sum(rs, 'suspicious'), break: sum(rs, 'break'), away: sum(rs, 'away'), activity: act(rs), avg_day: present.length ? Math.round(sum(rs, 'work') / present.length) : null,
        avg_start: present.length ? ['08:58', '09:04', '09:34', '09:01'][i % 4] : null, avg_end: present.length ? ['17:05', '16:52', '17:40', '17:10'][i % 4] : null,
        apps: present.length ? [{ app: 'EXCEL.EXE', minutes: Math.round(sum(rs, 'work') * 0.45) }, { app: 'chrome.exe', minutes: Math.round(sum(rs, 'work') * 0.3) }, { app: 'WhatsApp.exe', minutes: Math.round(sum(rs, 'work') * 0.05) }] : [],
        kinds: (() => { const w = sum(rs, 'work'); const pr = Math.round(w * [0.78, 0.6, 0.45, 0.7][i % 4]); const un = Math.round(w * [0.05, 0.15, 0.3, 0.1][i % 4]); return { productive: pr, unproductive: un, neutral: w - pr - un } })(),
        alerts: { high: e.id === 4 ? 2 : 0, medium: e.id === 3 ? 3 : e.id === 5 ? 1 : 0, low: 0, dismissed: e.id === 3 ? 1 : 0 },
        output: { submitted: present.length * [6, 4, 2, 5, 0, 0, 1][i % 7], confirmed: present.length * [5, 3, 1, 4, 0, 0, 1][i % 7], returned: [0, 1, 2, 0, 0, 0, 0][i % 7], tasks_done: [3, 1, 0, 2, 0, 0, 0][i % 7] } }
    })
    const groups = [...new Set(emps.map((e) => e.group_id))].map((g) => {
      const es = emps.filter((e) => e.group_id === g)
      return { group_id: g, group: es[0].group, employees: es.length, work: sum(es, 'work'), absent: sum(es, 'absent'), late_days: sum(es, 'late_days'), suspicious: sum(es, 'suspicious'), activity: act(es) }
    })
    const days = [...new Set(rows.map((r) => r.day))].map((day) => {
      const rs = rows.filter((r) => r.day === day)
      return { day, work_day: rs[0].work_day, present: rs.filter((r) => r.first).length, absent: rs.filter((r) => r.absent).length, work: sum(rs, 'work'), idle: sum(rs, 'idle'), suspicious: sum(rs, 'suspicious'), break: sum(rs, 'break'), away: sum(rs, 'away') }
    })
    const detail = employeeId ? rows.map((r) => ({ day: r.day, work_day: r.work_day, off: r.off, shift_start: r.shift_start, first: r.first, last: r.last, work: r.work, idle: r.idle,
      locked: r.locked, suspicious: r.suspicious, break: r.break, away: r.away, activity: r.activity, late: r.late, absent: r.absent, alerts: r.suspicious ? 1 : 0 })) : null
    return delay({ from, to, employees: emps, groups, days, detail })
  },
  apps: () => delay([
    { app: 'EXCEL.EXE', minutes: 1260, employees: 4, titles: ['تقرير المبيعات.xlsx', 'المخزون.xlsx'], productive: mon.cats.some((c) => c.pattern === 'excel.exe' && c.kind === 'productive') ? 1260 : 0, unproductive: 0, app_kind: mon.cats.find((c) => c.match === 'app' && c.pattern === 'excel.exe')?.kind || null },
    { app: 'chrome.exe', minutes: 940, employees: 5, titles: ['Noon Seller Center — Orders', 'YouTube'], productive: 700, unproductive: 160, app_kind: null },
    { app: 'WhatsApp.exe', minutes: 210, employees: 5, titles: ['WhatsApp'], productive: 0, unproductive: 0, app_kind: mon.cats.find((c) => c.match === 'app' && c.pattern === 'whatsapp.exe')?.kind || null },
    { app: 'ODOO', minutes: 75, employees: 2, titles: [], productive: 75, unproductive: 0, app_kind: null },
  ].map((r) => ({ ...r, productive: r.app_kind === 'productive' && r.app !== 'chrome.exe' ? r.minutes : r.productive, unproductive: r.app_kind === 'unproductive' ? r.minutes : r.unproductive }))
    .map((r) => ({ ...r, neutral: r.minutes - r.productive - r.unproductive }))),
  productivity: () => delay([
    { employee_id: 1, full_name: 'أحمد علي', active: 1500, productive: 1180, unproductive: 90, neutral: 230, pct: 79 },
    { employee_id: 4, full_name: 'سارة يوسف', active: 1320, productive: 820, unproductive: 260, neutral: 240, pct: 62 },
  ]),
  appCategories: () => delay(mon.cats.map((c, i) => ({ id: i + 1, ...c }))),
  setAppCategory: (match, pattern, kind) => {
    const p = pattern.trim().toLowerCase()
    mon.cats = mon.cats.filter((c) => !(c.match === match && c.pattern === p))
    if (kind) mon.cats.push({ match, pattern: p, kind })
    return delay(null)
  },
  devices: () => delay(mon.devices),
  device: (id) => delay({ device: mon.devices.find((d) => d.id === id), events: [{ at: '2026-12-16T07:00:00Z', kind: 'update_ok', data: {} }, { at: '2026-12-15T07:00:00Z', kind: 'service_reenabled', data: {} }],
    commands: [{ id: 1, kind: 'screenshot_now', created_at: '2026-12-16T08:00:00Z', by: 'Osama', delivered_at: '2026-12-16T08:01:00Z', done_at: '2026-12-16T08:01:00Z', ok: true, result: null }],
    queue: { batches_7d: 1820, rejected_7d: 0 },
    health_days: [0, 1, 2].map((k) => ({ day: `2026-12-${16 - k}`, samples: 480, mem_avg: 17.6 + k, mem_max: 21.4 + k, cpu_avg: 0.4, cpu_max: 1.1 + k, ram_mb: 4096, ram_free_min: 700, disk_free_mb: 41000, queue_mb_max: 1.2 })),
    logs: [{ id: 3, at: '2026-12-16T09:10:00Z', files: { 'service.log': 2400, 'collector-1.log': 1800 } }] }),
  deviceLog: (id) => delay({ id, device_id: 'd-1', at: '2026-12-16T09:10:00Z', files: {
    'service.log': '2026-12-16 09:00:01 INFO  service 1.0.1 starting; server https://system.usamaselim.com/functions/v1/agent; enrolled: true\n2026-12-16 09:00:02 INFO  collector started in session 1 (pid 4120)\n',
    'collector-1.log': '2026-12-16 09:00:03 INFO  collector 1.0.1 started in session 1\n' } }),
  employees: () => delay(mon.employees),
  groups: () => delay(mon.groups),
  policies: () => delay({ levels: mon.levels.map((l) => (l.scope === 'company' ? { ...l, settings: { ...l.settings, work_days: workHours.days, work_start: workHours.start, work_end: workHours.end } } : l)), effective: null }),
  releases: () => delay(mon.releases),
  audit: () => delay(mon.audit),
  enrollCodes: () => delay([{ id: 1, employee: 'أحمد علي', created_at: '2026-12-10T08:00:00Z', expires_at: '2026-12-12T08:00:00Z', used_at: '2026-12-10T08:05:00Z', device: 'PC-01', ring: 'pilot' }]),
  setEmployee: (id, e) => { Object.assign(mon.employees.find((x) => x.id === id), e); return delay(null) },
  createEnrollCode: () => delay({ code: 'K7M2P-QX9RT', expires_at: new Date(Date.now() + 48 * 3600e3).toISOString() }),
  setDevice: (id, emp, ring, status) => { Object.assign(mon.devices.find((d) => d.id === id), { employee_id: emp, ring, status }); return delay(null) },
  setDeviceUser: () => delay(null),
  setPolicy: (scope, target, settings) => {
    const l = mon.levels.find((x) => x.scope === scope && (scope === 'company' || x.employee_id === target))
    if (l) l.settings = settings
    else mon.levels.push({ scope, employee_id: target, settings })
    if (scope === 'company') Object.assign(workHours, { days: settings.work_days, start: settings.work_start, end: settings.work_end })
    return delay(settings)
  },
  setRelease: (v, ring, rollout, yanked) => { Object.assign(mon.releases.find((r) => r.version === v), { ring, rollout_percent: rollout, yanked }); return delay(null) },
  command: () => delay(7),
  shotUrl: (id) => delay(shotSvg(id)),
  alerts: (status = 'open', e = null, from = null) => delay(mon.alerts.filter((a) => (status === 'all' || a.status === status)
    && (!e || a.employee_id === Number(e)) && (!from || a.day === from))),
  handleAlert: (id, status, note) => {
    Object.assign(mon.alerts.find((a) => a.id === id), { status, note, handled_by: status === 'open' ? null : 'Osama', handled_at: status === 'open' ? null : now() })
    return delay(null)
  },
  alertRules: () => delay(mon.rules),
  setAlertRule: (kind, enabled, severity, params) => { Object.assign(mon.rules.find((r) => r.kind === kind), { enabled, severity, params }); return delay(null) },
  scanNow: () => delay(0),
}
export const productNoonPrices = (sku) => { const p = products.find((x) => x.sku === sku); return delay(p ? { final: p.noon_price, basis: 'final', base: p.sku === 'N40292817B' ? 109 : p.noon_price, promo: p.sku === 'N40292817B' } : null) }
const PROB = {
  stock_issue: { k: 'stock_issue', group: 'مخزون', label: 'مشكلة مخزون في نون', why: 'نون شايف إن المنتج مالوش مخزون قابل للبيع في مستودعاتها.', fix: 'شوف المخزون القابل للبيع وغير القابل للبيع. لو عندك قطع قابلة للبيع كلّم مدير الحساب.', noon: 'Stock Issues — No sellable stock', src: 'offer' },
  content_brand: { k: 'content_brand', group: 'علامة تجارية', label: 'مشكلة في العلامة التجارية', why: 'نون شايفة إن البراند المكتوب مش مطابق للمنتج.', fix: 'راجع اسم البراند في المحتوى.', noon: 'QC مرفوض: BRAND_MISMATCH', src: 'content', at: '2026-12-17T02:10:00Z' },
  returns: { k: 'returns', group: 'مخزون غير قابل للبيع', label: 'مرتجعات عملاء', why: 'قطع رجّعها عملاء ولسه مش راجعة للبيع.', fix: 'شوف أسباب المرتجعات في لوحة نون واسحب القطع.', noon: 'Customer Returns', qty: 4, src: 'stock', at: '2026-12-17' },
  inbound_qc: { k: 'inbound_qc', group: 'مخزون غير قابل للبيع', label: 'فشل فحص الاستلام', why: 'قطع اترفضت في فحص الاستلام.', fix: 'اطلب سحبها وصلّح الليبل.', noon: 'ASN Inbound QC Fail', qty: 5, src: 'stock', at: '2026-12-17' },
}
export const productNoonProblems = (sku) => delay(sku === 'N40292817B' ? { problems: [PROB.stock_issue, PROB.content_brand, PROB.returns], saleable: 0 } : { problems: [], saleable: 12 })
export const noonProblems = () => delay(products.slice(0, 6).map((p, i) => ({ id: p.id, sku: p.sku, product_name: p.product_name, live: i % 2 === 1, stock: 9 - i,
  problems: [[PROB.stock_issue, PROB.returns], [PROB.content_brand], [PROB.inbound_qc, PROB.returns], [PROB.stock_issue], [PROB.returns], [PROB.content_brand, PROB.inbound_qc]][i] })))

// ------------------------------------------------------------------ Noon accounts (switcher)
const mockAccounts = [
  { code: 'shop', name_ar: 'شوب', schema_name: 'public', active: true, ready: true },
  { code: 'storeco', name_ar: 'ستوركو', schema_name: 'acct_storeco', active: true, ready: true },
  { code: 'mega', name_ar: 'ميجا', schema_name: 'acct_mega', active: true, ready: false },
]
const mockAccess = []
export function currentAccount() {
  let code = 'shop'
  try { code = JSON.parse(localStorage.getItem('noon.account.v1') || 'null')?.code || 'shop' } catch { /* */ }
  return mockAccounts.find((a) => a.code === code) || mockAccounts[0]
}
export const myAccounts = () => delay({ list: mockAccounts, current: currentAccount() })
export async function setAccount(a, to = '') {
  try { if (!a || a.code === 'shop') localStorage.removeItem('noon.account.v1'); else localStorage.setItem('noon.account.v1', JSON.stringify({ ...a, functions: [], tables: [] })) } catch { /* */ }
  window.location.hash = `#/${to}`
  window.location.reload()
}
export const accountAccess = () => delay(mockAccess)
export async function setAccountAccess(profileId, codes) {
  for (let i = mockAccess.length - 1; i >= 0; i--) if (mockAccess[i].profile_id === profileId) mockAccess.splice(i, 1)
  codes.forEach((c) => mockAccess.push({ profile_id: profileId, account_code: c }))
  return delay(null)
}
export const accountsOverview = () => delay(mockAccounts.filter((a) => a.ready).map((a, i) => ({
  code: a.code, name_ar: a.name_ar,
  overview: { sales: { day: '2026-12-27', revenue: 43736 / (i + 1), units: 1224 / (i + 1), revenue_30: 1026096 / (i + 1), units_30: 30541 / (i + 1) },
              stock: { value: 729832 / (i + 1), units: 51000 / (i + 1) }, restock: { out: 120 / (i + 1), soon: 56 },
              issues: { losing: 41 - i * 30, not_live: 12, buy_box_lost: 30, cost_up: 4, no_cost: 3 * i, stagnant_value: 54940 / (i + 1) } },
})))
// «متابعة الحساب» (0142)
function mockKpis(month, f = 1) {
  const from = new Date(`${month.slice(0, 7)}-01T00:00:00Z`)
  const last = new Date(Date.UTC(from.getUTCFullYear(), from.getUTCMonth() + 1, 0)).getUTCDate()
  const upto = month.slice(0, 7) === new Date().toISOString().slice(0, 7) ? new Date().getUTCDate() - 1 : last
  const days = Array.from({ length: last }, (_, i) => {
    const day = `${month.slice(0, 7)}-${String(i + 1).padStart(2, '0')}`
    if (i + 1 > upto) return { day, units: null, revenue: null, stored: null, storages: null, returns: null, new_sold: null, new_added: null }
    return { day, units: Math.round((900 + (i % 7) * 40) / f), revenue: Math.round((33000 + (i % 5) * 1500) / f),
             stored: i % 3 ? Math.round(600 / f) : null, storages: i % 3 ? 3 : null, returns: Math.round(12 / f), new_sold: i % 4, new_added: i % 2 ? 5 : null }
  })
  const sum = (k) => days.reduce((a, d) => a + (d[k] || 0), 0)
  const revenue = sum('revenue'), stock = Math.round(729832 / f)
  return {
    month: month.slice(0, 7), from: days[0].day, to: days[last - 1].day,
    data: { sales: days[Math.max(0, upto - 1)].day, ledger: days[Math.max(0, upto - 2)].day, stock: days[Math.max(0, upto - 1)].day },
    days,
    month_totals: { units: sum('units'), revenue, stored: sum('stored'), storages: sum('storages'), returns: sum('returns'),
                    selling: Math.round(2140 / f), over_1000: Math.round(310 / f), new_sold: sum('new_sold'), new_added: sum('new_added'),
                    purchases_value: Math.round(sum('stored') * 14.2), stock_value: stock, sales_30: Math.round(1008000 / f), stock_to_sales_pct: Math.round((1000 * stock) / Math.round(1008000 / f)) / 10 },
    now: { not_sellable: Math.round(95 / f), not_sellable_with_stock: 12, low_rated: null, not_stored_value: Math.round(48200 / f) },
  }
}
export const accountKpis = (month) => delay(mockKpis(month))
export const accountsKpis = (month) => delay(mockAccounts.filter((a) => a.ready).map((a, i) => {
  const k = mockKpis(month, i + 1); delete k.days
  return { code: a.code, name_ar: a.name_ar, kpis: k }
}))
// «مطابقة نون» (0143)
const un = (units, value) => ({ units, delivered: Math.round(units * 0.8), on_way: units - Math.round(units * 0.8), returning: 40, late: units > 1000 ? 6 : 0, value, no_estimate: 20 })
export const noonRecon = (month) => delay({
  start: '2027-01-01', month: month.slice(0, 7), from: '2027-01-01', end: '2027-01-31', to: '2027-01-14', shipped: 6400,
  stock: { opening: 52293, inbound: 6120, outbound: -12800, customer_return: 510, vendor_return: -420, liquidation: -35, transfer: 60, lost: -310, found: 280, other: 0,
           expected: 45698, actual: 45660, diff: -38, items: 2460, matched: 2190, short: 196, over: 158 },
  uninvoiced: { opening: un(1830, 38900), closing: un(2140, 45120.5) },
  money: { last_day: '2027-01-14', unpaid_opening: 135976.59, unpaid_closing: 118240.1, statements: 244310.4, paid: 262062.4, net_proceeds: 331200.5, referral_fee: -41200.2,
           fulfillment_fee: -46800.9, shipping_credits: 0, other_order_fees: -310, order_subsidies: 9800, non_order_fees: -14100, non_order_subsidies: 5721, balance_transfers: 0, others: 0 },
  statements: [
    { day: '2026-12-30', kind: 'statement', amount: 124253.09, state: 'paid', paid_on: '2027-01-07' },
    { day: '2026-12-31', kind: 'statement', amount: 11723.5, state: 'paid', paid_on: '2027-01-07' },
    { day: '2027-01-06', kind: 'statement', amount: 126070.3, state: 'paid', paid_on: '2027-01-14' },
    { day: '2027-01-07', kind: 'payment', amount: 135988.1, state: 'matched', covers_from: '2026-12-30', covers_to: '2026-12-31', diff: 11.51 },
    { day: '2027-01-07', kind: 'balance', amount: -5165.64, state: 'paid', paid_on: '2027-01-14' },
    { day: '2027-01-13', kind: 'statement', amount: 118240.1, state: 'open', paid_on: null },
    { day: '2027-01-14', kind: 'payment', amount: 126074.3, state: 'matched', covers_from: '2027-01-06', covers_to: '2027-01-06', diff: 4 }],
})
export const noonReconItems = () => delay(Array.from({ length: 130 }, (_, i) => {
  const diff = i < 60 ? (i % 3 ? -1 : 1) * (1 + Math.floor((60 - i) / 12)) : 0
  const p = products[i % products.length]
  return { barcode: `SHOPSTORE${String(i).padStart(5, '0')}`, sku: p.sku, title: p.product_name, in_catalog: i % 9 !== 0, cost: 10, opening: 40 + i, inbound: 10, outbound: -15,
           customer_return: 1, vendor_return: 0, liquidation: 0, transfer: i % 5 ? 0 : -2, lost: 0, found: 0, other: 0,
           expected: 36 + i - (i % 5 ? 0 : 2), actual: 36 + i - (i % 5 ? 0 : 2) + diff, diff, uninvoiced: i % 4 ? 0 : 3, uninvoiced_value: i % 4 ? null : 60 }
}))
export async function setPricingContract(on) { return delay(on ? 7 : 7) }
export async function catalogNeighbors(sku) {
  const all = products.map((p) => p.sku).sort()
  const i = all.indexOf(sku)
  return delay({ prev: i > 0 ? all[i - 1] : null, next: i >= 0 && i < all.length - 1 ? all[i + 1] : null })
}
