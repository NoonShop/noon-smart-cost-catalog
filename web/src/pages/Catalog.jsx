import { useEffect, useMemo, useState } from 'react'
import { searchProducts, exportSearchProducts, categories } from '@api'
import { plain, dateTime, DISCOUNT_TYPE, STATUS, PROBLEM, BUY_BOX, BUY_BOX_TONE, count, pct, change } from '../lib/format.js'
import {
  QUICK, COST_SOURCE, SORTS, NOON_LISTING, NOON_SALES, BUY_BOX_FILTER, FBN_STOCK, PRICING, clean, describeFilters,
} from '../lib/productFilters.js'
import { PRODUCT_COLUMNS, download } from '../lib/exporter.js'
import { GROWTH, STAG, GROWTH_FILTER, STAG_FILTER, growthText } from '../lib/movement.js'
import { useLoad, Loading, ErrorBox, StatusBadge, Empty, go } from '../ui.jsx'
import './Catalog.css'

const PAGE = 50
const BLANK = {
  categories: [], statuses: [], problems: [], cost: '', cost_source: '', added_from: '', added_to: '',
  cost_updated_from: '', cost_updated_to: '', noon_listing: '', noon_sales: '', buy_box: '', fbn_stock: '', pricing: '',
  growth: '', stagnation: '', below_usual: false,
}
const QUICK_SORT = { recent: 'cost_updated', no_sales: 'stock', not_buy_box: 'buy_box', out_of_stock: 'units_30', noon_problem: 'units_30', below_target: 'margin', stagnant: 'stagnation', declining: 'decline', growing: 'growth' }

export default function Catalog({ initialFilter = '' }) {
  const quick0 = QUICK.find((q) => q.key === initialFilter) || QUICK[0]
  // a link like #/catalog?growth=strong_growth or ?stagnation=high (from the dashboard) opens that filter
  const [k0, v0] = String(initialFilter || '').split('=')
  const linked = v0 && ['growth', 'stagnation'].includes(k0) ? { [k0]: decodeURIComponent(v0) } : null
  const [searchInput, setSearchInput] = useState('')
  const [search, setSearch] = useState('')
  const [quick, setQuick] = useState(quick0.key)
  const [adv, setAdv] = useState(linked ? { ...BLANK, ...linked } : BLANK)
  const [showAdv, setShowAdv] = useState(false)
  const [sort, setSort] = useState(QUICK_SORT[quick0.key] || (linked?.stagnation ? 'stagnation' : linked?.growth ? 'growth' : 'sku'))
  const [page, setPage] = useState(0)
  const [exporting, setExporting] = useState('')
  const [exportError, setExportError] = useState(null)

  useEffect(() => {
    const t = setTimeout(() => { setSearch(searchInput); setPage(0) }, 300)
    return () => clearTimeout(t)
  }, [searchInput])

  const cats = useLoad(() => categories(), [])

  // quick chip + advanced filters + search = one set of filters (all combinable)
  const filters = useMemo(() => {
    const q = QUICK.find((x) => x.key === quick)?.filters || {}
    const merged = { ...clean(adv), ...q, q: search.trim() }
    if (q.problems && adv.problems?.length) merged.problems = [...new Set([...q.problems, ...adv.problems])]
    return clean(merged)
  }, [quick, adv, search])
  const key = JSON.stringify(filters)

  const list = useLoad(() => searchProducts(filters, { page, pageSize: PAGE, sort }), [key, page, sort])
  const pages = list.data ? Math.max(1, Math.ceil(list.data.count / PAGE)) : 1
  const summary = describeFilters(filters)
  const advCount = Object.keys(clean(adv)).length

  const set = (patch) => { setAdv({ ...adv, ...patch }); setPage(0) }
  const toggle = (k, v) => set({ [k]: adv[k].includes(v) ? adv[k].filter((x) => x !== v) : [...adv[k], v] })

  async function exportAs(format) {
    setExporting(format); setExportError(null)
    try {
      const rows = await exportSearchProducts(filters, sort)
      await download(format, {
        fileName: 'noon-catalog', title: 'الكتالوج (حسب الفلاتر)', columns: PRODUCT_COLUMNS, rows,
        filters: [...summary, ['الترتيب', SORTS[sort]], ['عدد المنتجات', rows.length]],
      })
    } catch (e) { setExportError(e) } finally { setExporting('') }
  }

  return (
    <>
      <header className="page-head">
        <h1>الكتالوج</h1>
        {list.data && <span className="muted">{list.data.count} منتج — الأسعار بالريال السعودي</span>}
      </header>

      <div className="toolbar">
        <input className="search" type="search" placeholder="ابحث بالـ SKU أو اسم المنتج أو الباركود…"
          value={searchInput} onChange={(e) => setSearchInput(e.target.value)} aria-label="بحث" />
        <select value={adv.categories[0] || ''} onChange={(e) => set({ categories: e.target.value ? [e.target.value] : [] })} aria-label="التصنيف">
          <option value="">كل التصنيفات</option>
          {(cats.data || []).map((c) => <option key={c.category} value={c.category}>{c.category} ({c.products})</option>)}
        </select>
        <select value={sort} onChange={(e) => { setSort(e.target.value); setPage(0) }} aria-label="الترتيب">
          {Object.entries(SORTS).map(([k, v]) => <option key={k} value={k}>ترتيب: {v}</option>)}
        </select>
        <button type="button" className={`btn ${showAdv || advCount ? 'btn-primary' : ''}`} onClick={() => setShowAdv(!showAdv)}
          aria-expanded={showAdv}>فلاتر متقدمة{advCount ? ` (${advCount})` : ''}</button>
        <div className="export-btns">
          <button type="button" className="btn" disabled={!!exporting} onClick={() => exportAs('xlsx')}>{exporting === 'xlsx' ? 'جاري التجهيز…' : '⇩ Excel'}</button>
          <button type="button" className="btn" disabled={!!exporting} onClick={() => exportAs('csv')}>{exporting === 'csv' ? 'جاري التجهيز…' : '⇩ CSV'}</button>
        </div>
      </div>
      <div className="chips" role="tablist">
        {QUICK.map((f) => (
          <button key={f.key} role="tab" aria-selected={quick === f.key}
            className={quick === f.key ? 'chip active' : 'chip'}
            onClick={() => { setQuick(f.key); setPage(0); if (QUICK_SORT[f.key]) setSort(QUICK_SORT[f.key]) }}>
            {f.label}
          </button>
        ))}
      </div>

      {showAdv && (
        <section className="card filters-panel" aria-label="فلاتر متقدمة">
          <div className="filters-grid">
            <fieldset>
              <legend>الحالة</legend>
              <div className="check-list">
                {Object.entries(STATUS).map(([k, v]) => (
                  <label key={k}><input type="checkbox" checked={adv.statuses.includes(k)} onChange={() => toggle('statuses', k)} /> {v.label}</label>
                ))}
              </div>
            </fieldset>
            <fieldset>
              <legend>المشكلات</legend>
              <div className="check-list">
                {Object.entries(PROBLEM).map(([k, v]) => (
                  <label key={k}><input type="checkbox" checked={adv.problems.includes(k)} onChange={() => toggle('problems', k)} /> {v}</label>
                ))}
              </div>
            </fieldset>
            <fieldset>
              <legend>التكلفة</legend>
              <label className="field">وجود التكلفة
                <select value={adv.cost} onChange={(e) => set({ cost: e.target.value })}>
                  <option value="">الكل</option><option value="with">بتكلفة</option><option value="without">بدون تكلفة</option>
                </select>
              </label>
              <label className="field">مصدر التكلفة
                <select value={adv.cost_source} onChange={(e) => set({ cost_source: e.target.value })}>
                  <option value="">الكل</option>
                  {Object.entries(COST_SOURCE).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
                </select>
              </label>
              <div className="field-row">
                <label className="field">أُضيف من<input type="date" value={adv.added_from} onChange={(e) => set({ added_from: e.target.value })} /></label>
                <label className="field">إلى<input type="date" value={adv.added_to} onChange={(e) => set({ added_to: e.target.value })} /></label>
              </div>
              <div className="field-row">
                <label className="field">التكلفة اتحدّثت من<input type="date" value={adv.cost_updated_from} onChange={(e) => set({ cost_updated_from: e.target.value })} aria-label="التكلفة اتحدثت من" /></label>
                <label className="field">إلى<input type="date" value={adv.cost_updated_to} onChange={(e) => set({ cost_updated_to: e.target.value })} aria-label="التكلفة اتحدثت إلى" /></label>
              </div>
            </fieldset>
            <fieldset>
              <legend>نون</legend>
              <NoonSelect label="على نون" value={adv.noon_listing} options={NOON_LISTING} onChange={(v) => set({ noon_listing: v })} />
              <NoonSelect label="المبيعات" value={adv.noon_sales} options={NOON_SALES} onChange={(v) => set({ noon_sales: v })} />
              <NoonSelect label="الـ Buy Box" value={adv.buy_box} options={BUY_BOX_FILTER} onChange={(v) => set({ buy_box: v })} />
              <NoonSelect label="مخزون FBN" value={adv.fbn_stock} options={FBN_STOCK} onChange={(v) => set({ fbn_stock: v })} />
              <div className="muted small">«30 يوم» = آخر 30 يوم وصلت من نون. الـ Buy Box = آخر يوم فيه زيارات خلال 7 أيام.</div>
            </fieldset>
            <fieldset>
              <legend>التسعير</legend>
              <NoonSelect label="الربح بسعر نون الحالي" value={adv.pricing} options={PRICING} onChange={(v) => set({ pricing: v })} />
              <div className="muted small">بحاسبة نون شوب: أقل سعر يحقق نسبة الربح المحددة في إعدادات التسعير.</div>
            </fieldset>
            <fieldset>
              <legend>حركة المنتج</legend>
              <NoonSelect label="النمو (آخر 30 يوم قدام اللي قبلها)" value={adv.growth} options={GROWTH_FILTER} onChange={(v) => set({ growth: v })} />
              <NoonSelect label="الركود" value={adv.stagnation} options={STAG_FILTER} onChange={(v) => set({ stagnation: v })} />
              <label><input type="checkbox" checked={adv.below_usual} onChange={(e) => set({ below_usual: e.target.checked })} /> أقل من معدله المعتاد</label>
              <div className="muted small">الركود بس للي ليه مخزون على نون وتحويل وارد من صالة العرض في Odoo.</div>
            </fieldset>
          </div>
          <div className="row-gap">
            <button type="button" className="btn btn-sm" onClick={() => { setAdv(BLANK); setPage(0) }} disabled={!advCount}>مسح الفلاتر</button>
            <span className="muted small">كل الفلاتر بتشتغل مع بعض، والتصدير بيطلع نفس المنتجات اللي ظاهرة.</span>
          </div>
        </section>
      )}

      {summary.length > 0 && (
        <div className="filter-summary small" aria-label="الفلاتر المستخدمة">
          {summary.map(([k, v]) => <span key={k} className="tag"><b>{k}:</b> {v}</span>)}
        </div>
      )}

      <ErrorBox error={exportError} />
      {list.error && <ErrorBox error={list.error} onRetry={list.reload} />}
      {list.loading && !list.data && <Loading />}
      {list.data && list.data.rows.length === 0 && (
        <Empty>{summary.length ? 'لا توجد منتجات مطابقة.' : 'الكتالوج فاضي — ابدأ من صفحة «استيراد كتالوج Noon».'}</Empty>
      )}
      {list.data && list.data.rows.length > 0 && (
        <div className={`table-wrap ${list.loading ? 'dim' : ''}`}>
          <table className="table table-click">
            <thead>
              <tr>
                <th>SKU</th><th>اسم المنتج</th><th>الحالة</th><th>الباركود</th><th>سعر الوحدة (Odoo)</th><th>عدد القطع</th>
                <th>الخصم</th><th>نوع الخصم</th><th>التكلفة النهائية</th><th>سعر Noon</th><th>أقل سعر للهدف</th><th>الربح الحالي</th>
                <th>مبيعات 30 يوم</th><th>Buy Box</th><th>مخزون FBN</th><th>النمو</th><th>الركود</th><th>التصنيف</th><th>آخر تحديث تكلفة</th><th>الرابط</th>
              </tr>
            </thead>
            <tbody>
              {list.data.rows.map((p) => (
                <tr key={p.id} onClick={() => go(`product/${encodeURIComponent(p.sku)}`)} tabIndex={0}
                  onKeyDown={(e) => e.key === 'Enter' && go(`product/${encodeURIComponent(p.sku)}`)}>
                  <td className="mono" dir="ltr">{p.sku}</td>
                  <td className="name-cell">{p.product_name || '—'}
                    {p.problems?.length > 0 && <div className="problem-tags">{p.problems.map((k) => <span key={k} className="tag tag-warn">{PROBLEM[k] || k}</span>)}</div>}
                    {p.noon_live === false && <div className="noon-problem small" title={p.noon_issues || ''}><b>مش Live على نون:</b> {p.noon_issues || 'نون ما ذكرش سبب'}</div>}
                  </td>
                  <td><StatusBadge status={p.match_status} /></td>
                  <td className="mono" dir="ltr">{p.barcode || '—'}</td>
                  <td className="num">{plain(p.unit_price)}{p.uom_name && p.uom_name !== 'Units' ? <small className="muted"> / {p.uom_name}</small> : null}</td>
                  <td className="num">{p.quantity}</td>
                  <td className="num">{p.discount_value === null ? '—' : p.discount_type === 'percent' ? `${Number(p.discount_value)}%` : plain(p.discount_value)}</td>
                  <td>{p.discount_type ? DISCOUNT_TYPE[p.discount_type] : '—'}</td>
                  <td className="num strong">{plain(p.final_cost)}</td>
                  <td className="num">{plain(p.price_current ?? p.noon_price)}</td>
                  <PriceCells p={p} />
                  <NoonCells p={p} />
                  <MovementCells p={p} />
                  <td>{p.category || '—'}</td>
                  <td className="small">{dateTime(p.cost_updated_at)}</td>
                  <td>{p.noon_url ? <a href={p.noon_url} target="_blank" rel="noreferrer" onClick={(e) => e.stopPropagation()}>فتح ↗</a> : '—'}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      {list.data && pages > 1 && (
        <div className="pager">
          <button className="btn btn-sm" disabled={page === 0} onClick={() => setPage(page - 1)}>السابق</button>
          <span>صفحة {page + 1} من {pages}</span>
          <button className="btn btn-sm" disabled={page + 1 >= pages} onClick={() => setPage(page + 1)}>التالي</button>
        </div>
      )}
    </>
  )
}

function NoonSelect({ label, value, options, onChange }) {
  return (
    <label className="field">{label}
      <select value={value} onChange={(e) => onChange(e.target.value)}>
        <option value="">الكل</option>
        {Object.entries(options).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
      </select>
    </label>
  )
}

/** Lowest price for the target profit, and the profit at Noon's current price (database 0025). */
function PriceCells({ p }) {
  const m = p.price_margin_now === null || p.price_margin_now === undefined ? null : Number(p.price_margin_now)
  const below = p.price_current !== null && p.price_base !== null && Number(p.price_current) < Number(p.price_base)
  return (
    <>
      <td className="num" title={p.price_display ? `للعرض: ${plain(p.price_display)}` : ''}>{plain(p.price_base)}</td>
      <td className={`num ${m === null ? '' : Number(p.price_profit_now) < 0 ? 'bad-text' : below ? 'margin-low' : 'ok-text'}`}>
        {m === null ? '—' : <>{(m * 100).toFixed(1)}%<div className="small">{plain(p.price_profit_now)}</div></>}
      </td>
    </>
  )
}

/** Growth and stagnation of one catalog row (database 0028). */
function MovementCells({ p }) {
  const g = GROWTH[p.growth_status]
  const st = STAG[p.stag_status]
  return (
    <>
      <td className="small">{g ? <span className={`badge badge-${g.tone}`} title={g.rule}>{g.label} {growthText(p)}</span> : '—'}
        {p.below_usual && <div className="small muted">أقل من معدله</div>}</td>
      <td className="small" title={p.movement_action || ''}>{st ? <span className={`badge badge-${st.tone}`} title={st.why || p.movement_action || ''}>{st.label}</span> : '—'}
        {p.cover_days !== null && p.cover_days !== undefined && ['good', 'mild', 'medium', 'high', 'resumed'].includes(p.stag_status) &&
          <div className="small muted">يكفي {Math.round(Number(p.cover_days))} يوم</div>}</td>
    </>
  )
}

/** Sales (30 days, vs the 30 before), Buy Box and FBN stock of one catalog row. */
function NoonCells({ p }) {
  if (p.noon_listed === null || p.noon_listed === undefined) {
    if (p.noon_live === false) return <td colSpan={3} className="small noon-none"><span className="badge badge-bad">مش Live</span></td>
    return <td colSpan={3} className="muted small noon-none">{p.noon_live ? 'Live' : 'مش على نون'}</td>
  }
  const ch = change(p.units_30, p.units_prev_30)
  return (
    <>
      <td className="num noon-sales">
        <b>{count(p.units_30)}</b>
        <small className={`trend trend-${ch.tone}`} title={`الـ 30 يوم اللي قبلها: ${count(p.units_prev_30)}`}>{ch.text}</small>
      </td>
      <td>
        <span className={`badge bb badge-${BUY_BOX_TONE[p.buy_box_state]}`} title={BUY_BOX[p.buy_box_state]}>
          {p.buy_box_state === 'none' ? '—' : pct(p.buy_box_pct)}
        </span>
      </td>
      <td className={`num ${p.stock_qty === 0 ? 'bad-text' : ''}`}>{count(p.stock_qty)}{!p.noon_listed && <div className="small muted">اختفى</div>}
        {p.noon_live === false && <div><span className="badge badge-bad">مش Live</span></div>}</td>
    </>
  )
}
