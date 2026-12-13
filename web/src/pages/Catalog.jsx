import { useEffect, useMemo, useRef, useState } from 'react'
import { searchProducts, exportSearchProducts, categories } from '@api'
import { plain, dateTime, DISCOUNT_TYPE, STATUS, PROBLEM, BUY_BOX, BUY_BOX_TONE, count, pct, change } from '../lib/format.js'
import {
  QUICK, COST_SOURCE, QTY_SOURCE, SORTS, NOON_LISTING, NOON_SALES, BUY_BOX_FILTER, FBN_STOCK, PRICING, clean, describeFilters,
} from '../lib/productFilters.js'
import { PRODUCT_COLUMNS, download } from '../lib/exporter.js'
import { GROWTH, STAG, GROWTH_FILTER, STAG_FILTER, growthText } from '../lib/movement.js'
import { useLoad, Loading, ErrorBox, StatusBadge, Empty, go } from '../ui.jsx'
import { SalesPeriodPicker, useSalesForPeriod, periodLabel, isDefault, unitsOf, DEFAULT_PERIOD } from './SalesPeriod.jsx'
import './Catalog.css'

const PAGE = 50
const BLANK = {
  categories: [], statuses: [], problems: [], cost: '', cost_source: '', qty_source: '', added_from: '', added_to: '',
  cost_updated_from: '', cost_updated_to: '', noon_listing: '', noon_sales: '', buy_box: '', fbn_stock: '', pricing: '',
  growth: '', stagnation: '', below_usual: false,
}
// a click on a column header sorts by it: '<column>:asc' / '<column>:desc' (0064); 'link' can't be sorted
const SORTABLE = new Set(['sku', 'name', 'status', 'barcode', 'unit_price', 'quantity', 'discount', 'discount_type', 'final_cost', 'noon_price',
  'price_base', 'profit', 'units_30', 'buy_box', 'stock', 'growth', 'stagnation', 'category', 'cost_updated'])
const colSort = (s) => { const [key, dir] = String(s).split(':'); return dir === 'asc' || dir === 'desc' ? { key, dir } : null }
const sortLabel = (s) => {
  const cs = colSort(s); if (!cs) return SORTS[s]
  const c = COLUMNS.find((x) => x.key === cs.key)
  return `${c ? c.label : cs.key} (${cs.dir === 'asc' ? 'تصاعدي' : 'تنازلي'})`
}
const QUICK_SORT = { recent: 'cost_updated', no_sales: 'stock', not_buy_box: 'buy_box', out_of_stock: 'units_30', noon_problem: 'units_30', below_target: 'margin', stagnant: 'stagnation', declining: 'decline', growing: 'growth' }

export default function Catalog({ initialFilter = '' }) {
  const quick0 = QUICK.find((q) => q.key === initialFilter) || QUICK[0]
  // a link like #/catalog?growth=strong_growth or ?stagnation=high (from the dashboard) opens that filter
  const [k0, v0] = String(initialFilter || '').split('=')
  // …and ?status=no_barcode / ?cost=with (from the dashboard's catalog panel)
  const linked = !v0 ? null : ['growth', 'stagnation', 'cost'].includes(k0) ? { [k0]: decodeURIComponent(v0) }
    : k0 === 'status' ? { statuses: [decodeURIComponent(v0)] } : null
  const [searchInput, setSearchInput] = useState('')
  const [search, setSearch] = useState('')
  const [quick, setQuick] = useState(quick0.key)
  const [adv, setAdv] = useState(linked ? { ...BLANK, ...linked } : BLANK)
  const [showAdv, setShowAdv] = useState(false)
  const [sort, setSort] = useState(QUICK_SORT[quick0.key] || (linked?.stagnation ? 'stagnation' : linked?.growth ? 'growth' : 'sku'))
  const [page, setPage] = useState(0)
  const [exporting, setExporting] = useState('')
  const [exportError, setExportError] = useState(null)
  const [cols, setCols] = useState(loadColumns)
  const shown = COLUMNS.filter((c) => c.always || cols.includes(c.key))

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
  const [period, setPeriod] = useState(DEFAULT_PERIOD)
  const pageSkus = useMemo(() => (list.data?.rows || []).map((p) => p.sku), [list.data])
  const range = useSalesForPeriod(cols.includes('units_30') ? pageSkus : [], period)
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
        filters: [...summary, ['الترتيب', sortLabel(sort)], ['عدد المنتجات', rows.length]],
      })
    } catch (e) { setExportError(e) } finally { setExporting('') }
  }

  return (
    <>
      <header className="page-head">
        <h1>الكتالوج</h1>
        {list.data && <span className="muted">{list.data.count} منتج — الأسعار بالريال السعودي</span>}
        <ColumnPicker cols={cols} onChange={(next) => { setCols(next); saveColumns(next) }} />
      </header>

      <div className="toolbar">
        <input className="search" type="search" placeholder="ابحث بالـ SKU أو اسم المنتج أو الباركود…"
          value={searchInput} onChange={(e) => setSearchInput(e.target.value)} aria-label="بحث" />
        <select value={adv.categories[0] || ''} onChange={(e) => set({ categories: e.target.value ? [e.target.value] : [] })} aria-label="التصنيف">
          <option value="">كل التصنيفات</option>
          {(cats.data || []).map((c) => <option key={c.category} value={c.category}>{c.category} ({c.products})</option>)}
        </select>
        <select value={sort} onChange={(e) => { setSort(e.target.value); setPage(0) }} aria-label="الترتيب">
          {colSort(sort) && <option value={sort}>ترتيب: {sortLabel(sort)}</option>}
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
              <label className="field">عدد القطع
                <select value={adv.qty_source} onChange={(e) => set({ qty_source: e.target.value })}>
                  <option value="">الكل</option>
                  {Object.entries(QTY_SOURCE).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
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
      {list.data && list.data.rows.length > 0 && cols.includes('units_30') && (
        <div className="period-bar">
          <SalesPeriodPicker value={period} onChange={setPeriod} />
          {!isDefault(period) && <span className="muted small">{range.loading ? 'بيجيب المبيعات…' : range.data ? `من ${range.data.from} لـ ${range.data.to}` : ''}</span>}
          {range.error && <ErrorBox error={range.error} />}
        </div>
      )}
      {list.data && list.data.rows.length > 0 && (
        <div className={`table-wrap ${list.loading ? 'dim' : ''}`}>
          <table className="table table-click">
            <thead>
              <tr>{shown.map((c) => {
                const label = c.key === 'units_30' && !isDefault(period) ? `مبيعات ${periodLabel(period)}` : c.label
                if (!SORTABLE.has(c.key)) return <th key={c.key}>{label}</th>
                const cs = colSort(sort); const dir = cs && cs.key === c.key ? cs.dir : null
                return (
                  <th key={c.key} className={`th-sort ${dir ? 'on' : ''}`} aria-sort={dir === 'asc' ? 'ascending' : dir === 'desc' ? 'descending' : 'none'}
                    title={c.key === 'units_30' && !isDefault(period) ? 'الترتيب بمبيعات آخر 30 يوم' : 'اضغط للترتيب'}>
                    <button type="button" onClick={() => { setSort(`${c.key}:${dir === 'asc' ? 'desc' : 'asc'}`); setPage(0) }}>
                      {label}<span className="sort-arrow" aria-hidden="true">{dir === 'asc' ? '▲' : dir === 'desc' ? '▼' : '↕'}</span>
                    </button>
                  </th>
                )
              })}</tr>
            </thead>
            <tbody>
              {list.data.rows.map((p) => (
                <tr key={p.id} onClick={() => go(`product/${encodeURIComponent(p.sku)}`)} tabIndex={0}
                  onKeyDown={(e) => e.key === 'Enter' && go(`product/${encodeURIComponent(p.sku)}`)}>
                  {shown.map((c) => <c.Cell key={c.key} p={isDefault(period) ? p : { ...p, range_units: range.data ? unitsOf(range.data, p.sku) : undefined }} />)}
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

// ---------------------------------------------------------------- columns (each one can be shown or hidden)
const discountTag = (p) => (p.discount_value !== null && p.discount_value !== undefined && Number(p.discount_value) > 0
  ? <div><span className="tag tag-discount" title="فيه خصم على التكلفة">خصم {p.discount_type === 'percent' ? `${Number(p.discount_value)}%` : plain(p.discount_value)}</span></div>
  : null)
const pinTag = (p) => (p.cost_locked
  ? <div><span className="tag tag-pin" title={`التكلفة يدوية ومثبتة${p.cost_updated_at ? ` من ${new Date(p.cost_updated_at).toLocaleDateString('ar-EG')}` : ''} — Odoo مش بيغيّرها`}>📌 مثبتة</span></div>
  : null)
const qtyTag = (p) => (p.quantity_source === 'manual'
  ? <div><span className="tag tag-pin tag-qty-pin" title="عدد القطع اتكتب يدوي ومش بيتغير لوحده">📌 {p.quantity} قطع</span></div>
  : p.quantity_source === 'name' ? <div><span className="tag tag-qty" title={p.quantity_note || 'من اسم المنتج'}>{p.quantity} قطع من الاسم</span></div> : null)
const onNoon = (p) => p.noon_listed !== null && p.noon_listed !== undefined

function ProfitCell({ p }) {
  const m = p.price_margin_now === null || p.price_margin_now === undefined ? null : Number(p.price_margin_now)
  const below = p.price_current !== null && p.price_base !== null && Number(p.price_current) < Number(p.price_base)
  return (
    <td className={`num ${m === null ? '' : Number(p.price_profit_now) < 0 ? 'bad-text' : below ? 'margin-low' : 'ok-text'}`}
      title={p.price_base ? `أقل سعر للهدف: ${plain(p.price_base)}` : ''}>
      {m === null ? '—' : <>{(m * 100).toFixed(1)}%<div className="small">{plain(p.price_profit_now)}</div></>}
    </td>
  )
}
function SalesCell({ p }) {
  if (!onNoon(p)) {
    return <td className="small noon-none">{p.noon_live === false ? <span className="badge badge-bad">مش Live</span>
      : <span className="muted">{p.noon_live ? 'Live' : 'مش على نون'}</span>}</td>
  }
  if (p.range_units !== undefined && p.range_units !== null) return <td className="num noon-sales"><b>{count(p.range_units)}</b></td>
  if (p.range_units === undefined && Object.prototype.hasOwnProperty.call(p, 'range_units')) return <td className="num muted">…</td>
  const ch = change(p.units_30, p.units_prev_30)
  return (
    <td className="num noon-sales">
      <b>{count(p.units_30)}</b>
      <small className={`trend trend-${ch.tone}`} title={`الـ 30 يوم اللي قبلها: ${count(p.units_prev_30)}`}>{ch.text}</small>
    </td>
  )
}
function BuyBoxCell({ p }) {
  if (!onNoon(p)) return <td className="muted">—</td>
  return (
    <td>
      <span className={`badge bb badge-${BUY_BOX_TONE[p.buy_box_state]}`} title={BUY_BOX[p.buy_box_state]}>
        {p.buy_box_state === 'none' ? '—' : pct(p.buy_box_pct)}
      </span>
    </td>
  )
}
function StockCell({ p }) {
  if (!onNoon(p)) return <td className="muted">—</td>
  return (
    <td className={`num ${p.stock_qty === 0 ? 'bad-text' : ''}`}>{count(p.stock_qty)}{!p.noon_listed && <div className="small muted">اختفى</div>}
      {p.noon_live === false && <div><span className="badge badge-bad">مش Live</span></div>}</td>
  )
}
function GrowthCell({ p }) {
  const g = GROWTH[p.growth_status]
  return (
    <td className="small">{g ? <span className={`badge badge-${g.tone}`} title={g.rule}>{g.label} {growthText(p)}</span> : '—'}
      {p.below_usual && <div className="small muted">أقل من معدله</div>}</td>
  )
}
function StagCell({ p }) {
  const st = STAG[p.stag_status]
  return (
    <td className="small" title={p.movement_action || ''}>{st ? <span className={`badge badge-${st.tone}`} title={st.why || p.movement_action || ''}>{st.label}</span> : '—'}
      {p.cover_days !== null && p.cover_days !== undefined && ['good', 'mild', 'medium', 'high', 'resumed'].includes(p.stag_status) &&
        <div className="small muted">يكفي {Math.round(Number(p.cover_days))} يوم</div>}</td>
  )
}

/** Every column of the catalog table. `on: false` = hidden until the user picks it; `always` = can't be hidden. */
export const COLUMNS = [
  { key: 'sku', label: 'SKU', always: true, Cell: ({ p }) => <td className="mono" dir="ltr">{p.sku}</td> },
  { key: 'name', label: 'اسم المنتج', always: true, Cell: ({ p }) => (
    <td className="name-cell">{p.product_name || '—'}
      {p.problems?.length > 0 && <div className="problem-tags">{p.problems.map((k) => <span key={k} className="tag tag-warn">{PROBLEM[k] || k}</span>)}</div>}
      {p.noon_live === false && <div className="noon-problem small" title={p.noon_issues || ''}><b>مش Live على نون:</b> {p.noon_issues || 'نون ما ذكرش سبب'}</div>}
    </td>) },
  { key: 'status', label: 'الحالة', on: true, Cell: ({ p }) => <td><StatusBadge status={p.match_status} /></td> },
  { key: 'barcode', label: 'الباركود', on: true, Cell: ({ p }) => <td className="mono" dir="ltr">{p.barcode || '—'}</td> },
  { key: 'unit_price', label: 'سعر الوحدة (Odoo)', on: false, Cell: ({ p }) => (
    <td className="num">{plain(p.unit_price)}{p.uom_name && p.uom_name !== 'Units' ? <small className="muted"> / {p.uom_name}</small> : null}</td>) },
  { key: 'quantity', label: 'عدد القطع', on: true, Cell: ({ p }) => <td className="num">{p.quantity}</td> },
  { key: 'discount', label: 'الخصم', on: false, Cell: ({ p }) => (
    <td className="num">{p.discount_value === null ? '—' : p.discount_type === 'percent' ? `${Number(p.discount_value)}%` : plain(p.discount_value)}</td>) },
  { key: 'discount_type', label: 'نوع الخصم', on: false, Cell: ({ p }) => <td>{p.discount_type ? DISCOUNT_TYPE[p.discount_type] : '—'}</td> },
  { key: 'final_cost', label: 'التكلفة النهائية', on: true, Cell: ({ p }) => <td className="num strong">{plain(p.final_cost)}{pinTag(p)}{qtyTag(p)}{discountTag(p)}</td> },
  { key: 'noon_price', label: 'سعر Noon', on: true, Cell: ({ p }) => <td className="num">{plain(p.price_current ?? p.noon_price)}</td> },
  { key: 'price_base', label: 'أقل سعر للهدف', on: false, Cell: ({ p }) => (
    <td className="num" title={p.price_display ? `للعرض: ${plain(p.price_display)}` : ''}>{plain(p.price_base)}</td>) },
  { key: 'profit', label: 'الربح الحالي', on: true, Cell: ProfitCell },
  { key: 'units_30', label: 'مبيعات 30 يوم', on: true, Cell: SalesCell },
  { key: 'buy_box', label: 'Buy Box', on: true, Cell: BuyBoxCell },
  { key: 'stock', label: 'مخزون FBN', on: true, Cell: StockCell },
  { key: 'growth', label: 'النمو', on: true, Cell: GrowthCell },
  { key: 'stagnation', label: 'الركود', on: true, Cell: StagCell },
  { key: 'category', label: 'التصنيف', on: true, Cell: ({ p }) => <td>{p.category || '—'}</td> },
  { key: 'cost_updated', label: 'آخر تحديث تكلفة', on: false, Cell: ({ p }) => <td className="small">{dateTime(p.cost_updated_at)}</td> },
  { key: 'link', label: 'الرابط', on: true, Cell: ({ p }) => (
    <td>{p.noon_url ? <a href={p.noon_url} target="_blank" rel="noreferrer" onClick={(e) => e.stopPropagation()}>فتح ↗</a> : '—'}</td>) },
]
const DEFAULT_COLUMNS = COLUMNS.filter((c) => c.on).map((c) => c.key)
const STORE_KEY = 'catalogColumns.v1'

// the choice is kept in this browser (per user's device); browsers that refuse storage just use the default
function loadColumns() {
  try {
    const saved = JSON.parse(window.localStorage.getItem(STORE_KEY) || 'null')
    if (Array.isArray(saved)) return saved.filter((k) => COLUMNS.some((c) => c.key === k))
  } catch { /* storage not available */ }
  return DEFAULT_COLUMNS
}
function saveColumns(keys) {
  try { window.localStorage.setItem(STORE_KEY, JSON.stringify(keys)) } catch { /* storage not available */ }
}

/** Small "الأعمدة" button: tick the columns to show. */
function ColumnPicker({ cols, onChange }) {
  const [open, setOpen] = useState(false)
  const box = useRef(null)
  useEffect(() => {
    if (!open) return undefined
    const close = (e) => { if (box.current && !box.current.contains(e.target)) setOpen(false) }
    const esc = (e) => { if (e.key === 'Escape') setOpen(false) }
    document.addEventListener('mousedown', close); document.addEventListener('keydown', esc)
    return () => { document.removeEventListener('mousedown', close); document.removeEventListener('keydown', esc) }
  }, [open])
  const toggle = (k) => onChange(cols.includes(k) ? cols.filter((x) => x !== k) : COLUMNS.filter((c) => c.key === k || cols.includes(c.key)).map((c) => c.key))
  const hidden = COLUMNS.filter((c) => !c.always && !cols.includes(c.key)).length
  return (
    <div className="col-picker" ref={box}>
      <button type="button" className="btn btn-sm" aria-expanded={open} onClick={() => setOpen(!open)}>
        ▦ الأعمدة{hidden ? ` (${hidden} مخفي)` : ''}
      </button>
      {open && (
        <div className="col-picker-menu card" role="dialog" aria-label="اختار الأعمدة">
          <div className="small muted">علّم على الأعمدة اللي عايزها تظهر</div>
          <div className="col-picker-list">
            {COLUMNS.map((c) => (
              <label key={c.key} className={c.always ? 'muted' : ''}>
                <input type="checkbox" checked={c.always || cols.includes(c.key)} disabled={c.always} onChange={() => toggle(c.key)} /> {c.label}
              </label>
            ))}
          </div>
          <div className="col-picker-actions">
            <button type="button" className="btn btn-sm btn-ghost" onClick={() => onChange(COLUMNS.map((c) => c.key))}>إظهار الكل</button>
            <button type="button" className="btn btn-sm btn-ghost" onClick={() => onChange(DEFAULT_COLUMNS)}>الافتراضي</button>
          </div>
        </div>
      )}
    </div>
  )
}
