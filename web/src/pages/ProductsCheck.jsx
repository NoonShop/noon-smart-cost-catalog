import { useEffect, useMemo, useRef, useState } from 'react'
import { isLosing } from '../lib/pricing.js'
import PasteBox from '../lib/PasteBox.jsx'
import { productsCheck, productsCheckAll, restockList } from '@api'
import { scrollBack } from '../lib/scrollBack.js'
import { ErrorBox, Loading, go } from '../ui.jsx'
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
// one decision per product (the cards on top): the first that applies, in this order
const DECISIONS = [
  ['raise', 'ارفع السعر', 'هامشه أقل من 1% بالسعر الحالي', (k) => k.has('losing')],
  ['clear', 'صفّي المخزون', 'راكد أو صلاحية قربت', (k) => k.has('very_slow') || k.has('slow') || k.has('expired') || k.has('expiring')],
  ['live', 'مش Live', 'عليه مخزون ومش ظاهر', (k) => k.has('not_live') || k.has('not_on_noon')],
  ['nocost', 'كمّل التكلفة', 'الربح مش معروف', (k) => k.has('no_cost')],
]
const DEC = Object.fromEntries(DECISIONS.map(([k, l]) => [k, l]))
const decisionOf = (it) => {
  if (it.level === 'ok') return 'ok'
  const ks = new Set(it.checks.map((x) => x.k))
  return DECISIONS.find((d) => d[3](ks))?.[0] || 'follow'
}
const COMMISSION = 0.25   // the store's flat Noon contract (all fees)
// the price to move to, and what it does to a month (from the check's own numbers)
function suggestion(it, d) {
  const sug = it.checks.find((x) => x.k === 'suggest' && x.price)
  if ((d === 'raise' || d === 'below') && it.display_price && it.price && Number(it.display_price) > Number(it.price)) {
    const gain = (Number(it.display_price) - Number(it.price)) * (1 - COMMISSION) * Number(it.units_30 || 0)
    return { text: <>{fmt(it.price, 0)} ← <b>{fmt(it.display_price)}</b></>, impact: gain, impactText: gain > 0 ? `+${fmt(gain, 0)} ر.س` : '—', price: it.display_price }
  }
  if (sug) return { text: <>{fmt(it.price, 0)} ← <b>{fmt(sug.price)}</b></>, impact: 0, impactText: 'يسرّع البيع', price: sug.price }
  if (d === 'clear' || d === 'live') {
    const v = Number(it.stock || 0) * Number(it.cost || 0)
    return { text: d === 'clear' ? 'عرض أو تصفية' : 'صلّح الظهور', impact: v, impactText: v > 0 ? `${d === 'clear' ? 'يحرّر' : 'واقف'} ${fmt(v, 0)} ر.س` : '—' }
  }
  if (d === 'nocost') return { text: 'كمّل التكلفة', impact: 0, impactText: '—' }
  return { text: '—', impact: 0, impactText: '—' }
}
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

// the verdict and its reason show; the rest opens on a click (the table stays one or two lines a product)
// the same numbers as «قرارات المخزون ← التوريد» (0125) for what ran out or runs out soon
function useRestockBySku(res) {
  const want = (res?.items || []).some((it) => it.checks.some((x) => x.k === 'stock_low' || x.k === 'out_of_stock' || x.k === 'no_stock'))
    || (res?.items || []).some((it) => it.stock === 0)
  const [map, setMap] = useState(null)
  useEffect(() => {
    if (!want || map) return undefined
    let alive = true
    restockList(true).then((rows) => alive && setMap(new Map((rows || []).map((x) => [String(x.sku).toUpperCase(), x])))).catch(() => {})
    return () => { alive = false }
  }, [want, map])
  return map
}
const restockOf = (map, it) => {
  const x = map && it.sku ? map.get(String(it.sku).toUpperCase()) : null
  return x && ['out', 'soon'].includes(x.status) ? x : null
}
function RestockHint({ r }) {
  if (!r || !(r.buy_qty > 0 || r.transfer_qty > 0)) return null
  return (
    <div className="pc-since pc-restock" title="نفس حساب «قرارات المخزون ← التوريد»: يكفي 60 يوم بالقطعة">
      {r.transfer_qty > 0 && <>حوّل {r.transfer_qty} من المعرض<br /></>}
      {r.buy_qty > 0 && <b>اطلب {r.buy_qty} قطعة</b>}
    </div>
  )
}

function CheckList({ checks }) {
  const head = checks.slice(0, 2); const rest = checks.slice(2)
  return (
    <ul>
      {head.map((x, i) => <li key={i} className={`c-${x.level}`}>{x.text}</li>)}
      {rest.length > 0 && (
        <li className="pc-rest">
          <details><summary>+{rest.length} كمان</summary>
            <ul>{rest.map((x, i) => <li key={i} className={`c-${x.level}`}>{x.text}</li>)}</ul>
          </details>
        </li>
      )}
    </ul>
  )
}

// What the page showed (codes, result, filter, ticks, scroll) — kept while the site is open, so «back» from a
// product returns to the same list instead of starting over
let kept = null

export default function ProductsCheck() {
  const back = useRef(kept).current
  const [text, setText] = useState(back?.text ?? '')
  const [sheet, setSheet] = useState(back?.sheet ?? null)        // {name, headers, rows, col}
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState(null)
  const [res, setRes] = useState(back?.res ?? null)
  const [filter, setFilter] = useState(back?.filter ?? '')        // '' | bad | warn | ok | a problem key
  const [picked, setPicked] = useState(() => new Set(back?.picked || []))
  const fileRef = useRef(null)
  const team = useSendToTeam()
  const [period, setPeriod] = useState(back?.period ?? DEFAULT_PERIOD)
  const [whole, setWhole] = useState(back?.whole ?? true)       // showing the whole catalog (until codes are checked)

  // keep everything for the way back; put the scroll back where it was
  const keep = useRef({})
  keep.current = { text, sheet, res, filter, picked: [...picked], period, whole }
  useEffect(() => {
    let y = back?.scrollY || 0
    const cancel = scrollBack(y)
    const onScroll = () => { if (window.location.hash.startsWith('#/check')) y = window.scrollY }
    window.addEventListener('scroll', onScroll, { passive: true })
    return () => { cancel(); window.removeEventListener('scroll', onScroll); kept = { ...keep.current, scrollY: y } }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  useEffect(() => {   // the page opens on the whole catalog (or on what it showed before, coming back)
    if (back?.res) return
    let live = true
    setBusy(true)
    productsCheckAll().then((r) => { if (live) { setRes(annotate(r)); setWhole(true) } }).catch((e) => { if (live) setError(e) }).finally(() => { if (live) setBusy(false) })
    return () => { live = false }
  }, [])

  const codes = useMemo(() => {
    const all = splitCodes(text)
    if (sheet) for (const r of sheet.rows) { const v = (r.cells[sheet.col] || '').trim(); if (v) all.push(v) }
    return [...new Set(all.map((c) => c.toUpperCase()))]
  }, [text, sheet])

  function annotate(r) { return r ? { ...r, items: r.items.map((it) => { const dec = decisionOf(it); return { ...it, dec, sug: suggestion(it, dec) } }) } : r }

  async function onFile(e) {
    const f = e.target.files?.[0]; e.target.value = ''
    if (!f) return
    setError(null)
    try { const tb = await readTable(f); setSheet({ name: f.name, ...tb, col: guessColumn(tb) }) } catch (err) { setError(err) }
  }

  async function run() {
    setBusy(true); setError(null)
    try { const r = await productsCheck(codes); setRes(annotate(r)); setWhole(false); setFilter(''); setPicked(new Set()) } catch (err) { setError(err) } finally { setBusy(false) }
  }

  const counts = useMemo(() => {
    const c = { bad: 0, warn: 0, ok: 0 }
    for (const it of res?.items || []) {
      c[it.level]++; c[`d:${it.dec}`] = (c[`d:${it.dec}`] || 0) + 1
      for (const k of new Set(it.checks.map((x) => x.k))) c[`p:${k}`] = (c[`p:${k}`] || 0) + 1
    }
    return c
  }, [res])
  const rows = useMemo(() => (res?.items || []).filter((it) => !filter || it.level === filter || `d:${it.dec}` === filter || it.checks.some((x) => x.k === filter)), [res, filter])
  const keyOf = (it) => `${it.code}|${it.product_id}`
  const skus = useMemo(() => [...new Set((res?.items || []).map((it) => it.sku))], [res])
  const range = useSalesForPeriod(skus, period)
  const restock = useRestockBySku(res)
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
        ['النتيجة', (r) => LEVEL[r.level]], ['القرار', (r) => t(DEC[r.dec] || (r.dec === 'ok' ? 'تمام' : r.dec ? 'متابعة' : ''))], ['المشاكل', (r) => t(problems(r) || 'تمام')], ['السعر', (r) => n(r.price)], ['التكلفة', (r) => n(r.cost)],
        ['الهامش %', (r) => n(r.margin)], ['السعر المناسب', (r) => n(r.display_price)], ['متوسط سعر البيع 90 يوم', (r) => n(r.avg_price_90)],
        ['مبيعات 30 يوم', (r) => n(r.units_30)], ['الـ 30 اللي قبلها', (r) => n(r.units_prev_30)],
        ...(range.data ? [[`مبيعات ${periodLabel(period)}`, (r) => n(unitsOf(range.data, r.sku))]] : []),
        ['من ساعة ما المخزون وصل', (r) => n(r.sold_since_arrival)], ['وصل من (يوم)', (r) => n(r.arrived_days)],
        ['مخزون نون', (r) => n(r.stock)], ['يكفي (يوم)', (r) => n(r.cover_days)], ['Buy Box %', (r) => n(r.buy_box_pct)],
        ['السعر المقترح', (r) => n(r.new_price)], ['الهامش المقترح %', (r) => n(r.new_margin)], ['عدد القطع', (r) => n(r.quantity)],
        ['يتحوّل من صالة العرض (قطعة)', (r) => n(restockOf(restock, r)?.transfer_qty)], ['اطلب من المورد (قطعة)', (r) => n(restockOf(restock, r)?.buy_qty)],
      ],
      rows: [...rows, ...(filter ? [] : res.not_found.map((c) => ({ code: c, level: 'bad', checks: [{ level: 'bad', text: 'مش موجود في الكتالوج' }] })))],
      filters: filter ? [['الفلتر', LEVEL[filter] || DEC[filter.replace('d:', '')] || PROBLEMS.find(([k]) => k === filter)?.[1]]] : [],
    })
  }

  const tryPrice = (it) => {
    try { sessionStorage.setItem(`try-price:${it.sku}`, String(it.sug.price)) } catch { /* the product page just opens */ }
    go(`product/${encodeURIComponent(it.sku)}`)
  }
  const sendOne = (it) => {
    const main = it.checks.find((x) => x.level === 'bad' && x.section) || it.checks.find((x) => x.level === 'warn' && x.section)
    team.open([{ product_id: it.product_id, sku: it.sku, name: it.name, section: main?.section || undefined,
      reason: it.checks.filter((x) => x.level !== 'ok' && x.level !== 'info').map((x) => x.text).join(' · ').slice(0, 1000) }], 'check')
  }

  return (
    <>
      <header className="page-head pc-head">
        <div>
          <h1>فحص المنتجات</h1>
          <span className="muted">كل منتج متقيّم: نعمل فيه إيه دلوقتي{res?.sales_day ? ` · المبيعات لحد ${res.sales_day}` : ''}</span>
        </div>
        <div className="row-gap">
          <a className="btn" href="#/settings/pricing">القواعد</a>
          <button className="btn pc-send" disabled={!chosen.length} onClick={sendToTeam}>ابعت المحدد للفريق{chosen.length ? ` (${chosen.length})` : ''}</button>
        </div>
      </header>

      <details className="card pc-box" open={!whole || undefined}>
        <summary>{whole ? 'افحص أكواد معيّنة بس (لصق أو شيت)' : 'الأكواد اللي اتفحصت'}</summary>
        <div className="pc-input">
          <label className="pc-paste">
            <span>الصق الأكواد</span>
            <PasteBox value={text} onChange={setText} placeholder={'Z1A2B3C4D5E6F7G8H9Z\nPSKU-123\n6291234567890'} />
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
            {!whole && <button type="button" className="btn btn-ghost" onClick={() => { setBusy(true); productsCheckAll().then((r) => { setRes(annotate(r)); setWhole(true); setFilter(''); setPicked(new Set()) }).catch(setError).finally(() => setBusy(false)) }}>رجّع الكتالوج كله</button>}
          </div>
        </div>
      </details>

      {error && <ErrorBox error={error} />}
      {range.error && <ErrorBox error={range.error} />}
      {busy && !res && <Loading text="بيفحص الكتالوج كله…" />}

      {res && (
        <>
          <div className="pc-decs" role="group" aria-label="القرارات">
            {DECISIONS.map(([k, label, sub]) => (
              <button key={k} type="button" className={`pc-dec d-${k}`} aria-pressed={filter === `d:${k}`} onClick={() => setFilter(filter === `d:${k}` ? '' : `d:${k}`)}>
                <small>{label}</small><b>{(counts[`d:${k}`] || 0).toLocaleString('en-US')}</b><span>{filter === `d:${k}` ? 'اضغط تاني للكل' : sub}</span>
              </button>
            ))}
          </div>

          <div className="chips pc-chips">
            <button className={filter === '' ? 'chip active' : 'chip'} onClick={() => setFilter('')}>الكل {res.items.length}</button>
            {['bad', 'warn', 'ok'].map((l) => (
              <button key={l} className={`chip pc-lvl l-${l}${filter === l ? ' active' : ''}`} onClick={() => setFilter(filter === l ? '' : l)}>{LEVEL[l]} <b>{counts[l]}</b></button>
            ))}
            {PROBLEMS.filter(([k]) => counts[`p:${k}`]).map(([k, label]) => (
              <button key={k} className={filter === k ? 'chip active' : 'chip'} onClick={() => setFilter(filter === k ? '' : k)}>{label} {counts[`p:${k}`]}</button>
            ))}
            {res.not_found.length > 0 && <span className="pc-nf muted small">{res.not_found.length} مش في الكتالوج</span>}
          </div>

          <div className="pc-bar">
            <span className="muted">{chosen.length ? `اخترت ${chosen.length}` : `${rows.length} منتج`}{whole ? ' · الكتالوج كله' : ''}
              {res.stock_from && res.sales_day && (Date.parse(res.sales_day) - Date.parse(res.stock_from)) / 864e5 < 30 && ` · رصيد نون اليومي متسجل من ${res.stock_from} بس، والأيام اللي قبله اعتبرناها فيها رصيد`}</span>
            <div className="row-gap">
              <SalesPeriodPicker value={period} onChange={setPeriod} />
              <button className="btn btn-sm" onClick={exportResult}>نزّل النتيجة Excel</button>
            </div>
          </div>

          {rows.length > 0 ? (
            <div className="table-wrap pc-wrap">
              <table className="table pc-table">
                <thead><tr>
                  <th className="no-sort"><input type="checkbox" aria-label="اختار الكل" checked={allOn}
                    onChange={() => setPicked(allOn ? new Set() : new Set(rows.map(keyOf)))} /></th>
                  <th>المنتج</th><th>القرار</th><th>ليه</th><th>المقترح</th><th>الأثر الشهري</th>
                  <th>{isDefault(period) ? 'مبيعات 30 يوم' : `مبيعات ${periodLabel(period)}`}{range.loading ? '…' : ''}</th><th>مخزون نون</th><th className="no-sort" />
                </tr></thead>
                <tbody>
                  {rows.slice(0, 500).map((it) => (
                    <tr key={keyOf(it)} data-sku={it.sku} className={`l-${it.level}`}>
                      <td><input type="checkbox" aria-label={`اختار ${it.sku}`} checked={picked.has(keyOf(it))} onChange={() => toggle(keyOf(it))} /></td>
                      <td className="pc-prod">
                        <button type="button" className="btn-link" onClick={() => go(`product/${encodeURIComponent(it.sku)}`)}>{it.name || it.sku}</button>
                        <small dir="ltr">{it.sku}{it.matched_by !== 'sku' && <> · {it.matched_by === 'barcode' ? 'باركود' : 'Partner'} {it.code}</>}</small>
                        {it.quantity > 1 || it.quantity_source === 'manual' ? (
                          <small className="pc-qty">{it.quantity_source === 'manual' ? '📌 ' : ''}{it.quantity} قطعة في الـ SKU{it.quantity_source === 'name' ? ' (من الاسم)' : ''}</small>
                        ) : null}
                      </td>
                      <td><span className={`pc-pill d-${it.dec}`}>{DEC[it.dec] || (it.dec === 'ok' ? 'تمام' : 'متابعة')}</span></td>
                      <td className="pc-checks">
                        <CheckList checks={sortChecks(it.checks)} />
                      </td>
                      <td className="pc-num pc-sug">
                        {it.sug.text}
                        {it.margin != null && <div className={isLosing(it.margin / 100) ? 'neg' : ''}>هامش {fmt(it.margin, 0)}%</div>}
                      </td>
                      <td className={`pc-num ${it.sug.impact > 0 && (it.dec === 'raise' || it.dec === 'below') ? 'pc-gain' : ''}`}>{it.sug.impactText}</td>
                      <td className="pc-num">
                        {isDefault(period) ? (it.units_30 ?? '—') : (range.data ? unitsOf(range.data, it.sku) : '…')}
                        {isDefault(period) && it.units_prev_30 != null && <small> من {it.units_prev_30}</small>}
                        {it.arrived_days != null && it.arrived_days < (res.rules?.new_days ?? 14) && <div className="pc-since">{it.sold_since_arrival} من ساعة ما وصل</div>}
                      </td>
                      <td className="pc-num">{it.stock ?? '—'}{it.cover_days != null && <div className="pc-since">يكفي {it.cover_days > 365 ? '+365' : it.cover_days} يوم</div>}
                        <RestockHint r={restockOf(restock, it)} /></td>
                      <td className="pc-acts">
                        {it.sug.price ? <button type="button" className="btn btn-sm pc-try" onClick={() => tryPrice(it)} title="يفتح المنتج والسعر المقترح في «جرّب»">جرّب السعر</button> : null}
                        <button type="button" className="btn btn-sm" onClick={() => sendOne(it)}>مهمة</button>
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
              {rows.length > 500 && <p className="muted small pc-more">ظاهر أول 500 من {rows.length} — استخدم الكروت أو الفلاتر عشان تضيّق، أو نزّل النتيجة Excel.</p>}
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
