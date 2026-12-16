import { useEffect, useState } from 'react'
import { exportSearchProducts, exportCostHistory, exportNoonChanges, searchProducts } from '@api'
import { PRODUCT_COLUMNS, COST_HISTORY_COLUMNS, NOON_CHANGES_COLUMNS, download } from '../lib/exporter.js'
import { describeFilters, daysAgo } from '../lib/productFilters.js'
import { ErrorBox, Notice, can } from '../ui.jsx'
import { count as fmtCount } from '../lib/format.js'
import './Exports.css'

// Every report uses the same filters as the catalog (database function search_products).
const product = (group, label, sub, file, filters, note) => ({
  group, key: file, label, sub, file, note, columns: PRODUCT_COLUMNS, filters, counted: true,
  load: () => exportSearchProducts(filters),
})

const REPORTS = [
  product('المنتجات', 'الكتالوج كامل', 'كل المنتجات بكل الأعمدة', 'noon-catalog-full', {}),
  product('المنتجات', 'منتجات بدون تكلفة', 'الربح عليها مش معروف', 'noon-catalog-without-cost', { cost: 'without' }),
  product('المنتجات', 'منتجات تحتاج مراجعة', 'تكلفة محتاجة قرار', 'noon-catalog-needs-review', { problems: ['review'] }),
  product('المنتجات', 'المنتجات التي بها مشكلات', 'على نون أو في البيانات', 'noon-catalog-problems', { has_problem: true },
    'تحتاج مراجعة، بدون تكلفة، بدون باركود، بدون سعر Noon، أو التكلفة ≥ سعر البيع — مع عمود يوضح المشكلة.'),
  noonHistory('سجل نون — السعر والعروض', 'كل تغيير في السعر', 'noon-history-prices', { fields: ['price', 'sale_price', 'sale_start', 'sale_end'] }),
  product('نون', 'مش صاحب الـ Buy Box', 'آخر 7 أيام', 'noon-not-buy-box', { buy_box: 'not_winning' },
    'منتجات على نون الـ Buy Box فيها متقاسم أو مفيش زيارات آخر 7 أيام — مع نسبة الـ Buy Box والمبيعات والمخزون.'),
  product('نون', 'مخزون FBN خلص', 'محتاج توريد', 'noon-fbn-out-of-stock', { fbn_stock: 'out' }, 'منتجات موجودة في كتالوج نون ومخزونها في FBN صفر.'),
  noonHistory('سجل نون — آخر 30 يوم', 'كل التغييرات', 'noon-history-30-days', { day_from: daysAgo(30) }),
  noonHistory('سجل نون — الـ Buy Box بس', 'تغييرات الـ Buy Box', 'noon-history-buy-box', { fields: ['buy_box'] }),
  noonHistory('سجل نون كامل', 'من أول يوم', 'noon-history-full', {}),
  product('المبيعات والربح', 'المبيعات قلّت', '30 يوم مقابل اللي قبلها', 'noon-sales-down', { noon_sales: 'down' }, 'مبيعات آخر 30 يوم أقل من الـ 30 يوم اللي قبلها.'),
  product('المبيعات والربح', 'ما بيبعش (30 يوم)', 'موجود وما اتباعش', 'noon-no-sales-30-days', { noon_sales: 'none' }, 'منتجات موجودة في كتالوج نون وما باعتش ولا قطعة آخر 30 يوم.'),
  { group: 'التكلفة', key: 'history', label: 'سجل التكلفة', sub: 'كل تغيير في التكلفة', file: 'noon-cost-history', columns: COST_HISTORY_COLUMNS, filters: null,
    load: () => exportCostHistory() },
]
const GROUPS = [...new Set(REPORTS.map((r) => r.group))]

function noonHistory(label, sub, file, filters) {
  const lines = []
  if (filters.day_from) lines.push(['من يوم', filters.day_from])
  if (filters.fields) lines.push(['البنود', filters.fields.join('، ')])
  return {
    group: 'نون', key: file, label, sub, file, columns: NOON_CHANGES_COLUMNS, filters: null, lines,
    note: 'كل تغيير ظهر في تقارير نون لكل المنتجات: من ← إلى، واليوم.', load: () => exportNoonChanges(filters),
  }
}

export default function Exports({ profile }) {
  const [busy, setBusy] = useState('')
  const [error, setError] = useState(null)
  const [done, setDone] = useState('')
  const [rows, setRows] = useState({})   // key → row count (product reports only), filled as each answers

  useEffect(() => {   // three at a time, so the page stays quick on live data
    let live = true
    const todo = REPORTS.filter((r) => r.counted)
    const next = async () => {
      const r = todo.shift()
      if (!r || !live) return
      try {
        const { count } = await searchProducts(r.filters, { pageSize: 1 })
        if (live) setRows((m) => ({ ...m, [r.key]: count }))
      } catch { /* the count is a hint only */ }
      return next()
    }
    next(); next(); next()
    return () => { live = false }
  }, [])

  async function run(r, format) {
    setBusy(`${r.key}:${format}`); setError(null); setDone('')
    try {
      const data = await r.load()
      await download(format, {
        fileName: r.file, title: r.label, columns: r.columns, rows: data,
        filters: r.filters ? describeFilters(r.filters) : r.lines || [],
      })
      setDone(`تم تنزيل «${r.label}» — ${data.length} صف (${format === 'csv' ? 'CSV' : 'Excel'})`)
    } catch (e) {
      setError(e)
    } finally {
      setBusy('')
    }
  }

  return (
    <div className="xp">
      <header className="page-head">
        <div>
          <h1>التقارير</h1>
          <p className="muted xp-sub">اختار تقرير ونزّله Excel أو CSV. عمود SKU دايمًا أول عمود، فتقدر تعدّل الملف وترجع تستورده.</p>
        </div>
        {can(profile, 'import') && <a className="btn xp-import" href="#/import">⇪ استيراد كتالوج</a>}
      </header>
      <ErrorBox error={error} />
      {done && <Notice>{done}</Notice>}
      {GROUPS.map((g) => (
        <section key={g} className="xp-group">
          <h2>{g}</h2>
          <div className="xp-grid">
            {REPORTS.filter((r) => r.group === g).map((r) => (
              <div key={r.key} className="xp-card" aria-label={r.label} title={r.note || ''}>
                <span className="xp-icon" aria-hidden="true">⇩</span>
                <b className="xp-label">{r.label}</b>
                <span className="muted xp-desc">{r.sub}</span>
                <span className="xp-count">
                  {r.counted
                    ? <>{rows[r.key] === undefined ? <span className="muted">…</span> : fmtCount(rows[r.key])}<small className="muted"> صف</small></>
                    : <small className="muted">سجل تغييرات</small>}
                </span>
                <div className="xp-btns">
                  <button className="btn btn-sm xp-x" disabled={!!busy} onClick={() => run(r, 'xlsx')}>
                    {busy === `${r.key}:xlsx` ? 'جاري التجهيز…' : 'Excel'}
                  </button>
                  <button className="btn btn-sm xp-c" disabled={!!busy} onClick={() => run(r, 'csv')}>
                    {busy === `${r.key}:csv` ? 'جاري التجهيز…' : 'CSV'}
                  </button>
                </div>
              </div>
            ))}
          </div>
        </section>
      ))}
      <p className="muted small">لتقرير بفلاتر مخصصة (حالة، مشكلة، مصدر التكلفة، تاريخ الإضافة…): استخدم الفلاتر في <a href="#/catalog">الكتالوج</a> وصدّر من هناك — بيطلع نفس اللي ظاهر.</p>
    </div>
  )
}
