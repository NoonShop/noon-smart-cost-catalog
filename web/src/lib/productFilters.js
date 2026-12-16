// Product filters shared by the catalog, the reports and the exports (keys = database search_products).
import { STATUS, PROBLEM } from './format.js'
import { GROWTH_FILTER, STAG_FILTER } from './movement.js'

// Noon filters (database search_products, 0022). "30 days" = the last 30 days Noon has given us.
export const NOON_LISTING = {
  not_live: 'فيه مشكلة على نون (مش Live)', listed: 'موجود في كتالوج نون', unlisted: 'اختفى من كتالوج نون',
  not_on_noon: 'مش موجود على نون', not_checked: 'لسه ما اتفحصش على نون',
}
export const NOON_SALES = { none: 'ما باعش ولا قطعة (30 يوم)', selling: 'باع (30 يوم)', up: 'مبيعاته زادت عن الـ 30 يوم اللي قبلها', down: 'مبيعاته قلّت عن الـ 30 يوم اللي قبلها' }
export const BUY_BOX_FILTER = { winning: 'صاحب الـ Buy Box (100%)', not_winning: 'مش صاحب الـ Buy Box (متقاسم أو مفيش)', partial: 'متقاسم الـ Buy Box', none: 'مفيش Buy Box آخر 7 أيام' }
export const FBN_STOCK = { out: 'مخزون FBN خلص', in: 'ليه مخزون FBN' }
// pricing (database 0025): margin at Noon's current price against the target in the pricing settings
export const PRICING = { below_target: 'سعره الحالي أقل من الهدف', loss: 'بيخسر بسعره الحالي', at_target: 'سعره الحالي يحقق الهدف', no_price: 'مافيش تكلفة أو سعر على نون' }

export const daysAgo = (n) => new Date(Date.now() - n * 864e5).toISOString().slice(0, 10)

// quick chips (also reachable by link: #/catalog?no_cost …)
export const QUICK = [
  { key: '', label: 'كل المنتجات', filters: {} },
  { key: 'no_cost', label: 'بدون تكلفة', filters: { cost: 'without' } },
  { key: 'review', label: 'تحتاج مراجعة', filters: { problems: ['review'] } },
  { key: 'problems', label: 'بها مشكلات', filters: { has_problem: true } },
  { key: 'losing', label: 'بيخسر', filters: { pricing: 'loss' } },
  { key: 'pinned', label: '📌 تكلفة مثبتة', filters: { cost_source: 'manual' } },
  { key: 'qty_pinned', label: '📌 عدد قطع مثبت', filters: { qty_source: 'manual' } },
  { key: 'qty_name', label: 'عدد القطع من الاسم', filters: { qty_source: 'name' } },
  { key: 'recent', label: 'تكلفتها اتغيرت آخر 30 يوم', filters: { cost_updated_from: daysAgo(30) } },
  { key: 'noon_problem', label: 'مش Live', filters: { noon_listing: 'not_live' } },
  { key: 'not_buy_box', label: 'مش صاحب الـ Buy Box', filters: { buy_box: 'not_winning' } },
  { key: 'no_sales', label: 'ما بيبعش (30 يوم)', filters: { noon_sales: 'none' } },
  { key: 'out_of_stock', label: 'مخزون FBN خلص', filters: { fbn_stock: 'out' } },
  { key: 'below_target', label: 'سعره أقل من الهدف', filters: { pricing: 'below_target' } },
  { key: 'stagnant', label: 'راكد', filters: { stagnation: 'stagnant' } },
  { key: 'declining', label: 'مبيعاته بتتراجع', filters: { growth: 'declining' } },
  { key: 'growing', label: 'مبيعاته بتنمو', filters: { growth: 'growing' } },
]

export const QTY_SOURCE = { manual: 'مثبت يدوي', name: 'من اسم المنتج', default: '1 (تلقائي)' }
export const COST_SOURCE = { team: 'طلب شراء من الفريق', outside: 'من خارج الفريق', manual: 'يدوية مثبتة', none: 'بدون سعر وحدة' }
export const SORTS = {
  sku: 'SKU', cost_updated: 'آخر تحديث تكلفة', added: 'الأحدث إضافة', final_cost: 'الأعلى تكلفة',
  units_30: 'الأكثر مبيعًا (30 يوم)', units_change: 'الأكثر زيادة في المبيعات', buy_box: 'الأقل في الـ Buy Box', stock: 'الأقل مخزون FBN',
  margin: 'الأقل ربحًا بالسعر الحالي', growth: 'الأكثر نموًا', decline: 'الأكثر تراجعًا', stagnation: 'الأكثر ركودًا',
}

/** Remove empty values so the database gets only real filters. */
export function clean(f) {
  const out = {}
  for (const [k, v] of Object.entries(f || {})) {
    if (v === '' || v === null || v === undefined || v === false) continue
    if (Array.isArray(v) && !v.length) continue
    out[k] = v
  }
  return out
}

/** Filters as label/value lines (screen summary + the Excel "Filters" sheet). */
export function describeFilters(f) {
  const lines = []
  if (f.q) lines.push(['بحث', f.q])
  if (f.categories?.length) lines.push(['التصنيف', f.categories.join('، ')])
  if (f.statuses?.length) lines.push(['الحالة', f.statuses.map((s) => STATUS[s]?.label || s).join('، ')])
  if (f.has_problem) lines.push(['بها مشكلات', 'نعم'])
  if (f.problems?.length) lines.push(['نوع المشكلة', f.problems.map((p) => PROBLEM[p] || p).join('، ')])
  if (f.cost) lines.push(['التكلفة', f.cost === 'with' ? 'بتكلفة' : 'بدون تكلفة'])
  if (f.cost_source) lines.push(['مصدر التكلفة', COST_SOURCE[f.cost_source]])
  if (f.qty_source) lines.push(['عدد القطع', QTY_SOURCE[f.qty_source]])
  if (f.added_from || f.added_to) lines.push(['تاريخ الإضافة', `${f.added_from || '…'} → ${f.added_to || '…'}`])
  if (f.cost_updated_from || f.cost_updated_to) lines.push(['تاريخ تحديث التكلفة', `${f.cost_updated_from || '…'} → ${f.cost_updated_to || '…'}`])
  if (f.noon_listing) lines.push(['على نون', NOON_LISTING[f.noon_listing]])
  if (f.noon_sales) lines.push(['المبيعات', NOON_SALES[f.noon_sales]])
  if (f.buy_box) lines.push(['الـ Buy Box', BUY_BOX_FILTER[f.buy_box]])
  if (f.fbn_stock) lines.push(['مخزون FBN', FBN_STOCK[f.fbn_stock]])
  if (f.pricing) lines.push(['التسعير', PRICING[f.pricing]])
  if (f.growth) lines.push(['النمو', GROWTH_FILTER[f.growth]])
  if (f.stagnation) lines.push(['الركود', STAG_FILTER[f.stagnation]])
  if (f.below_usual) lines.push(['أقل من معدله المعتاد', 'نعم'])
  return lines
}
