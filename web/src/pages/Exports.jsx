import { useState } from 'react'
import { exportSearchProducts, exportCostHistory, exportNoonChanges } from '@api'
import { PRODUCT_COLUMNS, COST_HISTORY_COLUMNS, NOON_CHANGES_COLUMNS, download } from '../lib/exporter.js'
import { describeFilters, daysAgo } from '../lib/productFilters.js'
import { ErrorBox, Notice } from '../ui.jsx'

// Every report uses the same filters as the catalog (database function search_products).
const product = (label, file, filters, note) => ({
  key: file, label, file, note, columns: PRODUCT_COLUMNS, filters,
  load: () => exportSearchProducts(filters),
})

const REPORTS = [
  product('الكتالوج كامل', 'noon-catalog-full', {}),
  product('منتجات بدون تكلفة', 'noon-catalog-without-cost', { cost: 'without' }),
  product('منتجات تحتاج مراجعة', 'noon-catalog-needs-review', { problems: ['review'] }),
  product('المنتجات التي بها مشكلات', 'noon-catalog-problems', { has_problem: true },
    'تحتاج مراجعة، بدون تكلفة، بدون باركود، بدون سعر Noon، أو التكلفة ≥ سعر البيع — مع عمود يوضح المشكلة.'),
  { key: 'history', label: 'سجل التكلفة', file: 'noon-cost-history', columns: COST_HISTORY_COLUMNS, filters: null,
    load: () => exportCostHistory() },
  product('مش صاحب الـ Buy Box', 'noon-not-buy-box', { buy_box: 'not_winning' },
    'منتجات على نون الـ Buy Box فيها متقاسم أو مفيش زيارات آخر 7 أيام — مع نسبة الـ Buy Box والمبيعات والمخزون.'),
  product('ما بيبعش (30 يوم)', 'noon-no-sales-30-days', { noon_sales: 'none' }, 'منتجات موجودة في كتالوج نون وما باعتش ولا قطعة آخر 30 يوم.'),
  product('مخزون FBN خلص', 'noon-fbn-out-of-stock', { fbn_stock: 'out' }, 'منتجات موجودة في كتالوج نون ومخزونها في FBN صفر.'),
  product('المبيعات قلّت', 'noon-sales-down', { noon_sales: 'down' }, 'مبيعات آخر 30 يوم أقل من الـ 30 يوم اللي قبلها.'),
  noonHistory('سجل نون — آخر 30 يوم', 'noon-history-30-days', { day_from: daysAgo(30) }),
  noonHistory('سجل نون — الـ Buy Box بس', 'noon-history-buy-box', { fields: ['buy_box'] }),
  noonHistory('سجل نون — السعر والعروض', 'noon-history-prices', { fields: ['price', 'sale_price', 'sale_start', 'sale_end'] }),
  noonHistory('سجل نون كامل', 'noon-history-full', {}),
]

function noonHistory(label, file, filters) {
  const lines = []
  if (filters.day_from) lines.push(['من يوم', filters.day_from])
  if (filters.fields) lines.push(['البنود', filters.fields.join('، ')])
  return {
    key: file, label, file, columns: NOON_CHANGES_COLUMNS, filters: null, lines,
    note: 'كل تغيير ظهر في تقارير نون لكل المنتجات: من ← إلى، واليوم.', load: () => exportNoonChanges(filters),
  }
}

export default function Exports() {
  const [busy, setBusy] = useState('')
  const [error, setError] = useState(null)
  const [done, setDone] = useState('')

  async function run(r, format) {
    setBusy(`${r.key}:${format}`); setError(null); setDone('')
    try {
      const rows = await r.load()
      await download(format, {
        fileName: r.file, title: r.label, columns: r.columns, rows,
        filters: r.filters ? describeFilters(r.filters) : r.lines || [],
      })
      setDone(`تم تنزيل «${r.label}» — ${rows.length} صف (${format === 'csv' ? 'CSV' : 'Excel'})`)
    } catch (e) {
      setError(e)
    } finally {
      setBusy('')
    }
  }

  return (
    <>
      <header className="page-head"><h1>التقارير والتصدير</h1></header>
      <p className="muted">كل تقرير ينزل Excel أو CSV. عمود SKU دايمًا أول عمود بنفس الاسم، فتقدر تعدّل الملف وترجع تستورده. ملف Excel فيه كمان صفحة «Filters» بالفلاتر المستخدمة ووقت التصدير.</p>
      <p className="muted small">لتقرير بفلاتر مخصصة (حالة، مشكلة، مصدر التكلفة، تاريخ الإضافة، تاريخ تحديث التكلفة…): استخدم الفلاتر في <a href="#/catalog">الكتالوج</a> وصدّر من هناك — بيطلع نفس اللي ظاهر.</p>
      <ErrorBox error={error} />
      {done && <Notice>{done}</Notice>}
      <div className="export-grid">
        {REPORTS.map((r) => (
          <div key={r.key} className="card export-card" aria-label={r.label}>
            <span className="export-icon" aria-hidden="true">⇩</span>
            <span className="export-label">{r.label}</span>
            {r.note && <span className="muted small">{r.note}</span>}
            <div className="row-gap">
              <button className="btn btn-sm" disabled={!!busy} onClick={() => run(r, 'xlsx')}>
                {busy === `${r.key}:xlsx` ? 'جاري التجهيز…' : 'Excel'}
              </button>
              <button className="btn btn-sm" disabled={!!busy} onClick={() => run(r, 'csv')}>
                {busy === `${r.key}:csv` ? 'جاري التجهيز…' : 'CSV'}
              </button>
            </div>
          </div>
        ))}
      </div>
    </>
  )
}
