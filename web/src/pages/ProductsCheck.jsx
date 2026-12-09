import { useMemo, useRef, useState } from 'react'
import { productsCheck } from '@api'
import { ErrorBox, go } from '../ui.jsx'
import { readTable } from '../lib/importer.js'
import { downloadExcel, n, t } from '../lib/exporter.js'
import { useSendToTeam } from './SendToTeam.jsx'
import { SalesPeriodPicker, useSalesForPeriod, periodLabel, isDefault, unitsOf, DEFAULT_PERIOD } from './SalesPeriod.jsx'
import './ProductsCheck.css'

// «فحص المنتجات»: paste codes or upload a sheet → what's wrong with each product, from what the site already knows.
const PROBLEMS = [
  ['not_live', 'مش Live'], ['not_on_noon', 'مش على نون'], ['no_sales', 'مابيبيعش'], ['very_slow', 'بطيء جدًا'], ['slow', 'بطيء'],
  ['dropped', 'وقف بعد ما المخزون وصل'], ['new_no_sale', 'وصل ومابعش'], ['new_stock', 'وارد حديث'], ['suggest', 'فيه سعر مقترح'],
  ['losing', 'بيخسر'], ['below_target', 'تحت الهامش'], ['price_above_usual', 'أغلى من العادي'], ['cost_up', 'التكلفة زادت'],
  ['no_cost', 'من غير تكلفة'], ['buy_box', 'الـ Buy Box'], ['out_of_stock', 'خلص المخزون'], ['stock_low', 'المخزون قرب يخلص'],
  ['expired', 'صلاحية خلصت'], ['expiring', 'صلاحية قربت'], ['with_team', 'مع الفريق'],
]
// sort inside a product: the verdict, then the reason, then the action, then the rest
const ORDER = { bad: 0, warn: 1, ok: 0, info: 3, why: 4, action: 5 }
const sortChecks = (cs) => [...cs].sort((a, b) => {
  const lead = (x) => (['ok', 'selling', 'new_stock', 'new_no_sale', 'no_sales', 'slow', 'very_slow', 'dropped'].includes(x.k) ? 0 : x.k === 'why' ? 1 : x.k === 'suggest' ? 2 : 3)
  return lead(a) - lead(b) || (ORDER[a.level] ?? 9) - (ORDER[b.level] ?? 9)
})
const LEVEL = { bad: 'محتاج تدخل', warn: 'محتاج متابعة', ok: 'تمام' }
const CODE_HEAD = /sku|partner|barcode|ean|باركود|سكيو|اسكيو|كود|code/i
const splitCodes = (s) => s.split(/[\s,،;|]+/).map((x) => x.trim()).filter(Boolean)
const looksLikeCode = (v) => /^[A-Za-z0-9_\-.]{4,40}$/.test(v)
const fmt = (v, d = 2) => (v == null ? '—' : Number(v).toLocaleString('en-US', { minimumFractionDigits: d, maximumFractionDigits: d }))

function guessColumn({ headers, rows }) {
  const byName = headers.findIndex((h) => CODE_HEAD.test(h))
  if (byName >= 0) return byName
  let best = 0; let score = -1
  headers.forEach((_, i) => {
    const vals = rows.slice(0, 200).map((r) => r.cells[i] || '').filter(Boolean)
    const s = vals.length ? vals.filter(looksLikeCode).length / vals.length : 0
    if (s > score) { score = s; best = i }
  })
  return best
}

export default function ProductsCheck() {
  const [text, setText] = useState('')
  const [sheet, setSheet] = useState(null)        // {name, headers, rows, col}
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState(null)
  const [res, setRes] = useState(null)
  const [filter, setFilter] = useState('')        // '' | bad | warn | ok | a problem key
  const [picked, setPicked] = useState(() => new Set())
  const fileRef = useRef(null)
  const team = useSendToTeam()
  const [period, setPeriod] = useState(DEFAULT_PERIOD)

  const codes = useMemo(() => {
    const all = splitCodes(text)
    if (sheet) for (const r of sheet.rows) { const v = (r.cells[sheet.col] || '').trim(); if (v) all.push(v) }
    return [...new Set(all.map((c) => c.toUpperCase()))]
  }, [text, sheet])

  async function onFile(e) {
    const f = e.target.files?.[0]; e.target.value = ''
    if (!f) return
    setError(null)
    try { const tb = await readTable(f); setSheet({ name: f.name, ...tb, col: guessColumn(tb) }) } catch (err) { setError(err) }
  }

  async function run() {
    setBusy(true); setError(null)
    try { const r = await productsCheck(codes); setRes(r); setFilter(''); setPicked(new Set()) } catch (err) { setError(err) } finally { setBusy(false) }
  }

  const counts = useMemo(() => {
    const c = { bad: 0, warn: 0, ok: 0 }
    for (const it of res?.items || []) { c[it.level]++; for (const k of new Set(it.checks.map((x) => x.k))) c[`p:${k}`] = (c[`p:${k}`] || 0) + 1 }
    return c
  }, [res])
  const rows = useMemo(() => (res?.items || []).filter((it) => !filter || it.level === filter || it.checks.some((x) => x.k === filter)), [res, filter])
  const keyOf = (it) => `${it.code}|${it.product_id}`
  const skus = useMemo(() => [...new Set((res?.items || []).map((it) => it.sku))], [res])
  const range = useSalesForPeriod(skus, period)
  const chosen = rows.filter((it) => picked.has(keyOf(it)))
  const toggle = (k) => setPicked((s) => { const x = new Set(s); x.has(k) ? x.delete(k) : x.add(k); return x })
  const allOn = rows.length > 0 && rows.every((it) => picked.has(keyOf(it)))

  function sendToTeam() {
    const seen = new Set()
    team.open(chosen.filter((it) => !seen.has(it.product_id) && seen.add(it.product_id)).map((it) => {
      const main = it.checks.find((x) => x.level === 'bad' && x.section) || it.checks.find((x) => x.level === 'warn' && x.section)
      return { product_id: it.product_id, sku: it.sku, name: it.name, section: main?.section || undefined,
               reason: it.checks.filter((x) => x.level !== 'ok' && x.level !== 'info').map((x) => x.text).join(' · ').slice(0, 1000) }
    }), 'check')
  }

  function exportResult() {
    const problems = (it) => it.checks.filter((x) => x.level !== 'ok').map((x) => x.text).join(' | ')
    downloadExcel({
      fileName: 'products-check', title: 'فحص المنتجات',
      columns: [
        ['الكود المرسل', (r) => t(r.code)], ['SKU', (r) => t(r.sku)], ['Partner SKU', (r) => t(r.partner_sku)], ['اسم المنتج', (r) => t(r.name)],
        ['النتيجة', (r) => LEVEL[r.level]], ['المشاكل', (r) => t(problems(r) || 'تمام')], ['السعر', (r) => n(r.price)], ['التكلفة', (r) => n(r.cost)],
        ['الهامش %', (r) => n(r.margin)], ['السعر المناسب', (r) => n(r.display_price)], ['متوسط سعر البيع 90 يوم', (r) => n(r.avg_price_90)],
        ['مبيعات 30 يوم', (r) => n(r.units_30)], ['الـ 30 اللي قبلها', (r) => n(r.units_prev_30)],
        ...(range.data ? [[`مبيعات ${periodLabel(period)}`, (r) => n(unitsOf(range.data, r.sku))]] : []),
        ['من ساعة ما المخزون وصل', (r) => n(r.sold_since_arrival)], ['وصل من (يوم)', (r) => n(r.arrived_days)],
        ['مخزون نون', (r) => n(r.stock)], ['يكفي (يوم)', (r) => n(r.cover_days)], ['Buy Box %', (r) => n(r.buy_box_pct)],
        ['السعر المقترح', (r) => n(r.new_price)], ['الهامش المقترح %', (r) => n(r.new_margin)], ['عدد القطع', (r) => n(r.quantity)],
      ],
      rows: [...rows, ...(filter ? [] : res.not_found.map((c) => ({ code: c, level: 'bad', checks: [{ level: 'bad', text: 'مش موجود في الكتالوج' }] })))],
      filters: filter ? [['الفلتر', LEVEL[filter] || PROBLEMS.find(([k]) => k === filter)?.[1]]] : [],
    })
  }

  return (
    <>
      <header className="page-head">
        <h1>فحص المنتجات</h1>
        <span className="muted">ابعت أكواد منتجات وشوف مين فيه مشكلة ومشكلته إيه</span>
      </header>

      <section className="card pc-input">
        <label className="pc-paste">
          <span>الصق الأكواد</span>
          <textarea value={text} onChange={(e) => setText(e.target.value)} rows={5} dir="ltr"
            placeholder={'Z1A2B3C4D5E6F7G8H9Z\nPSKU-123\n6291234567890'} />
          <small>SKU نون أو Partner SKU أو باركود. كل كود في سطر، أو بينهم مسافة أو فاصلة.</small>
        </label>
        <div className="pc-or" aria-hidden="true">أو</div>
        <div className="pc-file">
          <span>ارفع شيت</span>
          {!sheet ? (
            <button type="button" className="pc-drop" onClick={() => fileRef.current?.click()}>
              <b>اختار ملف Excel أو CSV</b><small>هنلاقي عمود الأكواد لوحدنا</small>
            </button>
          ) : (
            <div className="pc-sheet">
              <div className="pc-sheet-name"><b>{sheet.name}</b><button type="button" className="btn-link" onClick={() => setSheet(null)}>شيل الملف</button></div>
              <label>عمود الأكواد
                <select value={sheet.col} onChange={(e) => setSheet({ ...sheet, col: Number(e.target.value) })}>
                  {sheet.headers.map((h, i) => <option key={i} value={i}>{h}</option>)}
                </select>
              </label>
              <small>{sheet.rows.filter((r) => (r.cells[sheet.col] || '').trim()).length} صف، أولهم: <span dir="ltr">{sheet.rows.slice(0, 3).map((r) => r.cells[sheet.col]).filter(Boolean).join('، ')}</span></small>
            </div>
          )}
          <input ref={fileRef} type="file" hidden accept=".xlsx,.csv,text/csv,application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" onChange={onFile} />
        </div>
        <div className="pc-go">
          <button className="btn btn-primary" disabled={busy || codes.length === 0 || codes.length > 3000} onClick={run}>
            {busy ? 'بيفحص…' : codes.length ? `افحص ${codes.length} كود` : 'افحص'}
          </button>
          {codes.length > 3000 && <small className="pc-err">أقصى عدد 3000 كود في المرة</small>}
        </div>
      </section>

      {error && <ErrorBox error={error} />}
      {range.error && <ErrorBox error={range.error} />}

      {res && (
        <>
          <div className="pc-summary" role="group" aria-label="النتيجة">
            {['bad', 'warn', 'ok'].map((l) => (
              <button key={l} type="button" className={`pc-tile l-${l}`} aria-pressed={filter === l} onClick={() => setFilter(filter === l ? '' : l)}>
                <b>{counts[l]}</b><span>{LEVEL[l]}</span>
              </button>
            ))}
            <div className={`pc-tile l-none${res.not_found.length ? '' : ' is-zero'}`}>
              <b>{res.not_found.length}</b><span>مش في الكتالوج</span>
            </div>
          </div>

          <div className="chips pc-chips">
            <button className={filter === '' ? 'chip active' : 'chip'} onClick={() => setFilter('')}>الكل {res.items.length}</button>
            {PROBLEMS.filter(([k]) => counts[`p:${k}`]).map(([k, label]) => (
              <button key={k} className={filter === k ? 'chip active' : 'chip'} onClick={() => setFilter(filter === k ? '' : k)}>{label} {counts[`p:${k}`]}</button>
            ))}
          </div>

          <div className="pc-bar">
            <span className="muted">{chosen.length ? `اخترت ${chosen.length}` : `${rows.length} منتج`}{res.sales_day ? ` · بيانات المبيعات لحد ${res.sales_day}` : ''}
              {res.stock_from && res.sales_day && (Date.parse(res.sales_day) - Date.parse(res.stock_from)) / 864e5 < 30 && ` · رصيد نون اليومي متسجل من ${res.stock_from} بس، والأيام اللي قبله اعتبرناها فيها رصيد`}</span>
            <div className="row-gap">
              <SalesPeriodPicker value={period} onChange={setPeriod} />
              <button className="btn btn-sm" disabled={!chosen.length} onClick={sendToTeam}>ابعت المختار للفريق</button>
              <button className="btn btn-sm" onClick={exportResult}>نزّل النتيجة Excel</button>
            </div>
          </div>

          {rows.length > 0 ? (
            <div className="table-wrap">
              <table className="table pc-table">
                <thead><tr>
                  <th><input type="checkbox" aria-label="اختار الكل" checked={allOn}
                    onChange={() => setPicked(allOn ? new Set() : new Set(rows.map(keyOf)))} /></th>
                  <th>المنتج</th><th>النتيجة</th><th>السعر والهامش</th>
                  <th>{isDefault(period) ? 'مبيعات 30 يوم' : `مبيعات ${periodLabel(period)}`}{range.loading ? '…' : ''}</th><th>مخزون نون</th>
                </tr></thead>
                <tbody>
                  {rows.map((it) => (
                    <tr key={keyOf(it)} className={`l-${it.level}`}>
                      <td><input type="checkbox" aria-label={`اختار ${it.sku}`} checked={picked.has(keyOf(it))} onChange={() => toggle(keyOf(it))} /></td>
                      <td className="pc-prod">
                        <button type="button" className="btn-link" onClick={() => go(`#/product/${encodeURIComponent(it.sku)}`)}>{it.name || it.sku}</button>
                        <small dir="ltr">{it.sku}{it.matched_by !== 'sku' && <> · {it.matched_by === 'barcode' ? 'باركود' : 'Partner'} {it.code}</>}</small>
                        {it.quantity > 1 || it.quantity_source === 'manual' ? (
                          <small className="pc-qty">{it.quantity_source === 'manual' ? '📌 ' : ''}{it.quantity} قطعة في الـ SKU{it.quantity_source === 'name' ? ' (من الاسم)' : ''}</small>
                        ) : null}
                      </td>
                      <td className="pc-checks">
                        <ul>{sortChecks(it.checks).map((x, i) => <li key={i} className={`c-${x.level}`}>{x.text}</li>)}</ul>
                      </td>
                      <td className="pc-num">
                        {fmt(it.price)} <small>ر.س</small>
                        {it.margin != null && <div className={it.margin < 0 ? 'neg' : res.target_pct != null && it.margin < res.target_pct ? 'low' : ''}>{fmt(it.margin, 0)}%</div>}
                      </td>
                      <td className="pc-num">
                        {isDefault(period) ? (it.units_30 ?? '—') : (range.data ? unitsOf(range.data, it.sku) : '…')}
                        {isDefault(period) && it.units_prev_30 != null && <small> من {it.units_prev_30}</small>}
                        {it.arrived_days != null && it.arrived_days < (res.rules?.new_days ?? 14) && <div className="pc-since">{it.sold_since_arrival} من ساعة ما وصل</div>}
                      </td>
                      <td className="pc-num">{it.stock ?? '—'}{it.cover_days != null && <div className="pc-since">يكفي {it.cover_days > 365 ? '+365' : it.cover_days} يوم</div>}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          ) : <p className="muted">مفيش منتجات بالفلتر ده.</p>}

          {res.not_found.length > 0 && (
            <details className="card pc-missing" open={res.items.length === 0}>
              <summary>{res.not_found.length} كود مش لاقيينه في الكتالوج</summary>
              <p className="muted">ممكن يكون المنتج مش متضاف للموقع، أو الكود مكتوب غلط. جرب الـ SKU بتاع نون أو الباركود.</p>
              <div className="pc-codes" dir="ltr">{res.not_found.map((c) => <code key={c}>{c}</code>)}</div>
            </details>
          )}
        </>
      )}
      {team.element}
    </>
  )
}
