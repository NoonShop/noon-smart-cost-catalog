import { useMemo, useState } from 'react'
import { netProfit, runningOffers } from '@api'
import { useLoad, Loading, ErrorBox, Empty } from '../ui.jsx'
import { n, t } from '../lib/exporter.js'
import { ExportButtons, useExport, rowLink, ltr } from './toolkit.jsx'
import './NetProfit.css'
import { useKept } from '../lib/kept.js'
import { useBarcodeSkus, matches } from '../lib/codeSearch.js'

// صافي الربح: what Noon actually paid on what was sold, minus the goods, minus ads (database 0065/0066).
// The bar is the page's one loud element: of every 100 riyals sold, where each part went — the yellow part stays.

const int = new Intl.NumberFormat('en-US', { maximumFractionDigits: 0 })
const one = new Intl.NumberFormat('en-US', { minimumFractionDigits: 1, maximumFractionDigits: 1 })
const sar = (v) => (v === null || v === undefined ? '—' : int.format(Math.round(Number(v))))
const signed = (v) => (v === null || v === undefined ? '—' : `${Number(v) < 0 ? '−' : ''}${int.format(Math.abs(Math.round(Number(v))))}`)
const pct = (v) => (v === null || v === undefined || !Number.isFinite(v) ? '—' : `${one.format(v)}%`)
const iso = (d) => d.toISOString().slice(0, 10)
const addDays = (s, k) => { const d = new Date(`${s}T00:00:00Z`); d.setUTCDate(d.getUTCDate() + k); return iso(d) }
const dayFmt = new Intl.DateTimeFormat('ar-EG-u-nu-latn', { day: 'numeric', month: 'short', timeZone: 'UTC' })
const dayTxt = (s) => dayFmt.format(new Date(`${s}T00:00:00Z`))

const PERIODS = [['7', '7 أيام'], ['30', '30 يوم'], ['90', '90 يوم'], ['month', 'الشهر ده'], ['last_month', 'الشهر اللي فات'], ['custom', 'فترة…']]

function rangeOf(key, last, custom) {
  if (!last) return { from: null, to: null }
  if (key === 'custom') return custom
  if (key === 'month') return { from: `${last.slice(0, 7)}-01`, to: last }
  if (key === 'last_month') {
    const first = `${last.slice(0, 7)}-01`; const end = addDays(first, -1)
    return { from: `${end.slice(0, 7)}-01`, to: end }
  }
  return { from: addDays(last, 1 - Number(key)), to: last }
}

export default function NetProfit() {
  const [key, setKey] = useKept('NetProfit.key', '30')
  const [custom, setCustom] = useKept('NetProfit.custom', { from: '', to: '' })
  const [last, setLast] = useState(null)       // the last day with sales, learned from the first answer
  const range = rangeOf(key, last, custom)
  const ready = key !== 'custom' || (custom.from && custom.to)
  const res = useLoad(async () => {
    if (!ready) return null
    const r = await netProfit(range.from, range.to)
    if (!last && r?.last_sales_day) setLast(r.last_sales_day)
    return r
  }, [range.from, range.to, ready])
  const d = res.data

  const label = PERIODS.find(([k]) => k === key)?.[1]
  return (
    <div className="np">
      <div className="np-top">
        <div>
          <h2 className="np-title">صافي الربح</h2>
          <p className="muted np-tsub">الفلوس رايحة فين — {key === 'custom' ? 'فترة مخصصة' : key === 'month' || key === 'last_month' ? label : `آخر ${label}`}</p>
        </div>
      <div className="np-periods" role="group" aria-label="الفترة">
        {PERIODS.map(([k, l]) => (
          <button key={k} type="button" className={key === k ? 'on' : ''} aria-pressed={key === k}
            onClick={() => { setKey(k); if (k === 'custom' && !custom.from && d) setCustom({ from: d.from, to: d.to }) }}>{l}</button>
        ))}
      </div>
      </div>
      {key === 'custom' && (
        <span className="np-custom">
          <label>من <input type="date" value={custom.from} max={custom.to || undefined} onChange={(e) => setCustom({ ...custom, from: e.target.value })} /></label>
          <label>لـ <input type="date" value={custom.to} min={custom.from || undefined} onChange={(e) => setCustom({ ...custom, to: e.target.value })} /></label>
        </span>
      )}
      {res.error && <ErrorBox error={res.error} onRetry={res.reload} />}
      {res.loading && !d && <Loading text="بيحسب صافي الربح…" />}
      {d && <Report d={d} dim={res.loading} />}
    </div>
  )
}

function Report({ d, dim }) {
  const T = d.totals
  const sales = Number(T.sales)
  const per = (v) => (sales > 0 ? (Math.abs(Number(v)) / sales) * 100 : 0)
  const margin = sales > 0 ? (Number(T.net) / sales) * 100 : null
  const feePct = sales > 0 ? (-Number(T.fees) / sales) * 100 : null
  const prevMargin = d.prev.has && Number(d.prev.sales) > 0 ? (Number(d.prev.net) / Number(d.prev.sales)) * 100 : null
  const change = d.prev.has && Number(d.prev.net) !== 0 ? ((Number(T.net) - Number(d.prev.net)) / Math.abs(Number(d.prev.net))) * 100 : null

  if (!sales && !Number(T.nc_sales)) return <Empty>مفيش مبيعات في الفترة دي.</Empty>

  const parts = [
    { k: 'fees', label: 'نون', v: -T.fees, note: `رسوم نون الفعلية${feePct !== null ? ` (${pct(feePct)}، والعقد ${int.format(d.contract_pct)}%)` : ''}` },
    { k: 'adj', label: 'بعد البيع', v: -T.adj, note: 'مرتجعات وتعديلات بعد البيع' },
    { k: 'cost', label: 'البضاعة', v: T.cost, note: 'تكلفة البضاعة' },
    { k: 'ads', label: 'الإعلانات', v: T.ads, note: `الإعلانات (تقديري ${one.format(d.ads_pct)}% لحد ما نربط تقرير نون)`, est: d.ads_estimated },
  ]
  const net = Number(T.net)
  const loss = net < 0

  return (
    <div className={dim ? 'np-body dim' : 'np-body'}>
      <section className="np-hero" aria-label="الخلاصة">
        <Waterfall sales={sales} parts={parts} net={net} />
        <div className="np-side">
          <div className="np-card-net">
            <small>صافي الربح · {dayTxt(d.from)} – {dayTxt(d.to)}</small>
            <div className={loss ? 'np-net bad' : 'np-net'}>{ltr(signed(net))} <span className="np-cur">ر.س</span></div>
            <p className="np-sub">
              {margin !== null && <><b className={loss ? 'np-neg' : 'np-pos'}>{pct(margin)}</b> من المبيعات</>}
              {change !== null && (
                <span className={change >= 0 ? 'np-delta up' : 'np-delta down'}>
                  {' · '}{change >= 0 ? '▲' : '▼'} {pct(Math.abs(change))}{prevMargin !== null && <> (كان {pct(prevMargin)})</>}
                </span>
              )}
            </p>
          </div>
          <Insights d={d} sales={sales} feePct={feePct} />
        </div>
      </section>

      <details className="np-ledger-wrap">
        <summary>الكشف بالأرقام</summary>
        <table className="np-ledger no-sort">
          <caption className="sr-only">كشف صافي الربح</caption>
          <tbody>
            <tr><th scope="row">المبيعات</th><td>{ltr(sar(sales))}</td><td className="np-per" /></tr>
            {parts.map((p) => (
              <tr key={p.k} className={p.est ? 'est' : ''}>
                <th scope="row"><span className={`dot np-s-${p.k}${p.est ? ' est' : ''}`} aria-hidden="true" />{p.note}</th>
                <td>{ltr(signed(-p.v))}</td><td className="np-per">{pct(per(p.v))}</td>
              </tr>
            ))}
            <tr className="np-total"><th scope="row">صافي الربح</th><td className={loss ? 'bad-text' : ''}>{ltr(signed(net))}</td><td className="np-per">{pct(margin)}</td></tr>
          </tbody>
        </table>
      </details>

      <Quality d={d} />
      <Daily d={d} />
      <Products d={d} />
    </div>
  )
}

// from sales to net: each cost hangs from where the money stood after the one before it
const kfmt = (v) => {
  const a = Math.abs(v)
  const txt = a >= 1e6 ? `${(a / 1e6).toFixed(2)}M` : a >= 1000 ? `${int.format(Math.round(a / 1000))}K` : int.format(Math.round(a))
  return `${v < 0 ? '−' : ''}${txt}`
}
function Waterfall({ sales, parts, net }) {
  const order = ['fees', 'cost', 'ads', 'adj']
  const steps = order.map((k) => parts.find((p) => p.k === k)).filter(Boolean)
  let level = sales
  const bars = [{ k: 'sales', label: 'المبيعات', top: sales, bottom: 0, v: sales, cls: 'sales' }]
  for (const p of steps) {
    const c = Number(p.v) || 0                  // a cost (negative = money that came back)
    const next = level - c
    bars.push({ k: p.k, label: p.label === 'نون' ? 'رسوم نون' : p.label === 'بعد البيع' ? 'تسويات' : p.label, top: Math.max(level, next), bottom: Math.min(level, next),
      v: -c, cls: c >= 0 ? `cost ${p.k}${p.est ? ' est' : ''}` : 'gain', title: p.note })
    level = next
  }
  bars.push({ k: 'net', label: 'الصافي', top: Math.max(net, 0), bottom: Math.min(net, 0), v: net, cls: net < 0 ? 'net neg' : 'net' })
  const lo = Math.min(0, ...bars.map((b) => b.bottom))
  const span = Math.max(1, sales - lo)
  const H = 230
  const y = (v) => ((v - lo) / span) * H
  return (
    <figure className="np-wf" aria-label="من المبيعات للصافي">
      <figcaption>من المبيعات للصافي</figcaption>
      <div className="np-wf-plot" style={{ height: H + 26 }}>
        {bars.map((b) => (
          <div key={b.k} className="np-wf-col" title={b.title ? `${b.title}: ${signed(b.v)} ر.س` : `${b.label}: ${signed(b.v)} ر.س`}>
            <div className={`np-wf-bar ${b.cls}`} style={{ bottom: y(b.bottom), height: Math.max(3, y(b.top) - y(b.bottom)) }}>
              <b>{kfmt(b.k === 'sales' || b.k === 'net' ? b.v : b.v)}</b>
            </div>
          </div>
        ))}
      </div>
      <div className="np-wf-labels">{bars.map((b) => <span key={b.k}>{b.label}</span>)}</div>
    </figure>
  )
}

// the few things worth acting on, beside the net
function Insights({ d, sales, feePct }) {
  const offers = useLoad(() => runningOffers().catch(() => null), [])
  const losing = (offers.data || []).filter((o) => o.status === 'running' && o.profit !== null && Number(o.profit) < 0)
  const save = losing.reduce((a, o) => a + Math.max(0, -Number(o.profit)) * Number(o.units_7 || 0) * (30 / 7), 0)
  const items = []
  if (feePct !== null && feePct > Number(d.contract_pct) + 0.3) {
    items.push({ tone: 'warn', t: 'رسوم نون أعلى من العقد', s: `${pct(feePct)} مقابل ${int.format(d.contract_pct)}% — فرق ${sar(((feePct - Number(d.contract_pct)) / 100) * sales)} ر.س. كلّم مدير الحساب.` })
  }
  if (d.ads_estimated) items.push({ tone: 'info', t: 'الإعلانات تقدير', s: `محسوبة ${one.format(d.ads_pct)}% من المبيعات — ابعت تقرير Noon Ads عشان الرقم يبقى حقيقي.` })
  if (losing.length) {
    items.push({ tone: 'bad', t: `${int.format(losing.length)} عرض شغال بخسارة`, s: save > 0 ? `إيقافهم يوفر ~${sar(save)} ر.س في الشهر.` : 'افتح «العروض الشغالة» وشوفهم.', to: '#/profit/offers' })
  }
  if (Number(d.totals.nc_sales) > 0) items.push({ tone: 'info', t: 'مبيعات من غير تكلفة', s: `${sar(d.totals.nc_sales)} ر.س مش داخلة في الصافي — كمّل التكاليف.`, to: '#/catalog?cost=without' })
  if (!items.length) return null
  return (
    <ul className="np-ins">
      {items.map((x) => {
        const body = <><span className={`np-ins-ico ${x.tone}`} aria-hidden="true">!</span><span><b>{x.t}</b><span className="muted">{x.s}</span></span></>
        return <li key={x.t}>{x.to ? <a href={x.to}>{body}</a> : <div>{body}</div>}</li>
      })}
    </ul>
  )
}

function Quality({ d }) {
  const T = d.totals
  const items = []
  if (T.est_from) items.push(`من ${dayTxt(T.est_from)} الأرقام تقديرية (عقد ${int.format(d.contract_pct)}%) لحد ما كشف نون يكمّل — بيكمّل في حوالي أسبوع.`)
  if (Number(T.nc_sales) > 0) items.push(`${sar(T.nc_sales)} ر.س مبيعات من ${int.format(T.nc_products)} منتج مالهمش تكلفة — مش داخلين في الصافي.`)
  if (T.unmatched > 0) items.push(`${int.format(T.unmatched)} كود في كشف نون مش لاقيينه في الكتالوج.`)
  items.push('التكلفة بسعر المنتج النهارده (الموقع مش بيحفظ تكلفة كل يوم).')
  return (
    <ul className="np-notes" aria-label="عن دقة الأرقام">
      {items.map((x) => <li key={x}>{x}</li>)}
    </ul>
  )
}

// ---------------------------------------------------------------- day by day (weeks when the period is long)
function Daily({ d }) {
  const [hover, setHover] = useState(null)
  const pts = useMemo(() => {
    const days = d.daily || []
    if (days.length <= 100) return days.map((x) => ({ ...x, label: dayTxt(x.d) }))
    const weeks = []
    for (let i = 0; i < days.length; i += 7) {
      const w = days.slice(i, i + 7)
      weeks.push({ d: w[0].d, label: `أسبوع ${dayTxt(w[0].d)}`, sales: w.reduce((a, x) => a + Number(x.sales), 0),
        net: w.reduce((a, x) => a + Number(x.net), 0), est: w.some((x) => x.est) })
    }
    return weeks
  }, [d.daily])
  if (pts.length < 2) return null
  const W = 760; const H = 150; const gap = 2
  const max = Math.max(1, ...pts.map((x) => Number(x.net)))
  const min = Math.min(0, ...pts.map((x) => Number(x.net)))
  const span = max - min
  const zero = (max / span) * (H - 4) + 2
  const bw = (W - gap * (pts.length - 1)) / pts.length
  const shown = hover ?? pts.length - 1
  const cur = pts[shown]
  return (
    <section className="np-daily" aria-label="صافي الربح يوم بيوم">
      <div className="np-daily-head">
        <h2>{pts.length === (d.daily || []).length ? 'يوم بيوم' : 'أسبوع بأسبوع'}</h2>
        <p className="np-readout" aria-live="polite">
          <span>{cur.label}</span> صافي <b className={Number(cur.net) < 0 ? 'bad-text' : ''}>{ltr(signed(cur.net))}</b> من مبيعات {ltr(sar(cur.sales))}
          {cur.est && <span className="np-est-tag">تقديري</span>}
        </p>
      </div>
      <svg viewBox={`0 0 ${W} ${H}`} preserveAspectRatio="none" className="np-chart" role="img" aria-label="أعمدة صافي الربح، والأعمدة المخططة تقديرية" onMouseLeave={() => setHover(null)}>
        <defs>
          <pattern id="np-hatch" width="5" height="5" patternUnits="userSpaceOnUse" patternTransform="rotate(45)">
            <rect width="5" height="5" fill="#fffad1" /><line x1="0" y1="0" x2="0" y2="5" stroke="#c9b800" strokeWidth="2" />
          </pattern>
        </defs>
        <line x1="0" x2={W} y1={zero} y2={zero} className="np-zero" />
        {pts.map((x, i) => {
          const v = Number(x.net); const h = Math.max(1.5, (Math.abs(v) / span) * (H - 4))
          const xx = W - (i + 1) * bw - i * gap     // right-to-left: the first day on the right
          return (
            <g key={x.d} onMouseEnter={() => setHover(i)} onFocus={() => setHover(i)} tabIndex={0} role="img"
              aria-label={`${x.label}: صافي ${signed(v)}${x.est ? '، تقديري' : ''}`}>
              <rect x={xx - gap / 2} y="0" width={bw + gap} height={H} fill="transparent" />
              <rect x={xx} y={v >= 0 ? zero - h : zero} width={bw} height={h}
                className={`np-b${v < 0 ? ' neg' : ''}${x.est ? ' est' : ''}${i === shown ? ' on' : ''}`} />
            </g>
          )
        })}
      </svg>
      <div className="np-axis"><span>{pts[0].label}</span><span>{pts[pts.length - 1].label}</span></div>
    </section>
  )
}

// ---------------------------------------------------------------- per product / per category
const FILTERS = [['all', 'الكل'], ['loss', 'بيخسر'], ['fees', 'رسوم نون أعلى من العقد'], ['nocost', 'مالوش تكلفة']]

function Products({ d }) {
  const [f, setF] = useKept('Products.f', 'all')
  const [by, setBy] = useKept('Products.by', 'product')
  const [q, setQ] = useKept('Products.q', '')
  const [all, setAll] = useKept('Products.all', false)
  const codes = useBarcodeSkus(q)
  const ex = useExport()
  const list = d.products || []
  const over = Number(d.contract_pct) + 3
  const counts = {
    all: list.length, loss: list.filter((x) => x.net !== null && x.net < 0).length,
    fees: list.filter((x) => x.fee_pct !== null && x.fee_pct > over && x.units >= 3).length, nocost: list.filter((x) => x.net === null).length,
  }
  const rows = useMemo(() => {
    const s = q.trim().toLowerCase()
    let r = list.filter((x) => (f === 'all' || (f === 'loss' && x.net !== null && x.net < 0) || (f === 'nocost' && x.net === null)
        || (f === 'fees' && x.fee_pct !== null && x.fee_pct > over && x.units >= 3))
      && matches(s, codes, x.sku, x.name, x.category))
    if (by === 'category') {
      const m = new Map()
      for (const x of r) {
        const k = x.category || 'من غير تصنيف'
        const g = m.get(k) || { sku: k, name: k, units: 0, sales: 0, fees: 0, cost: 0, ads: 0, net: 0, nc: 0, n: 0 }
        g.units += x.units; g.n += 1
        if (x.net === null) g.nc += Number(x.sales)
        else { g.sales += Number(x.sales); g.fees += Number(x.fees); g.cost += Number(x.cost); g.ads += Number(x.ads); g.net += Number(x.net) }
        m.set(k, g)
      }
      r = [...m.values()].map((g) => ({ ...g, fee_pct: g.sales ? (-g.fees / g.sales) * 100 : null })).sort((a, b) => b.net - a.net)
    }
    return r
  }, [list, f, q, by, over, codes])
  const shown = all ? rows : rows.slice(0, 150)
  const marginOf = (x) => (x.net === null || !Number(x.sales) ? null : (Number(x.net) / Number(x.sales)) * 100)

  function exportAs(format) {
    ex.run(format, { fileName: 'net-profit', title: 'صافي الربح', rows,
      filters: [['الفترة', `${d.from} → ${d.to}`], ['الإعلانات', `تقديري ${d.ads_pct}%`], ...(d.totals.est_from ? [['تقديري من', d.totals.est_from]] : [])],
      columns: by === 'category'
        ? [['التصنيف', (x) => t(x.name)], ['منتجات', (x) => n(x.n)], ['قطع', (x) => n(x.units)], ['المبيعات', (x) => n(x.sales)], ['نون', (x) => n(x.fees)],
            ['البضاعة', (x) => n(x.cost)], ['الإعلانات', (x) => n(x.ads)], ['الصافي', (x) => n(x.net)], ['الهامش %', (x) => n(marginOf(x))], ['مبيعات من غير تكلفة', (x) => n(x.nc)]]
        : [['SKU', (x) => t(x.sku)], ['المنتج', (x) => t(x.name)], ['التصنيف', (x) => t(x.category)], ['قطع', (x) => n(x.units)], ['المبيعات', (x) => n(x.sales)],
            ['نون', (x) => n(x.fees)], ['نون %', (x) => n(x.fee_pct)], ['البضاعة', (x) => n(x.cost)], ['الإعلانات', (x) => n(x.ads)], ['الصافي', (x) => n(x.net)],
            ['الهامش %', (x) => n(marginOf(x))], ['تقديري', (x) => t(x.est ? 'جزء تقديري' : '')]] })
  }

  return (
    <section className="np-products" aria-label="صافي الربح لكل منتج">
      <div className="np-products-head">
        <h2>{by === 'category' ? 'لكل تصنيف' : 'لكل منتج'}</h2>
        <div className="chips" role="group" aria-label="العرض">
          <button type="button" className={by === 'product' ? 'chip active' : 'chip'} onClick={() => setBy('product')}>منتجات</button>
          <button type="button" className={by === 'category' ? 'chip active' : 'chip'} onClick={() => setBy('category')}>تصنيفات</button>
        </div>
      </div>
      <div className="toolbar">
        <div className="chips" role="group" aria-label="فلتر">
          {FILTERS.map(([k, l]) => (
            <button key={k} type="button" className={f === k ? 'chip active' : 'chip'} onClick={() => setF(k)}>{l} <span className="chip-n">{int.format(counts[k])}</span></button>
          ))}
        </div>
        <input className="search" type="search" placeholder="SKU أو باركود أو اسم أو تصنيف…" value={q} onChange={(e) => setQ(e.target.value)} aria-label="بحث" />
        <ExportButtons onExport={exportAs} busy={ex.busy} disabled={!rows.length} />
      </div>
      <ErrorBox error={ex.error} />
      {rows.length === 0 ? <Empty>مفيش حاجة بالفلتر ده.</Empty> : (
        <div className="table-wrap">
          <table className={`table np-table${by === 'product' ? ' table-click' : ''}`}>
            <thead>
              <tr>
                <th>{by === 'category' ? 'التصنيف' : 'المنتج'}</th><th>قطع</th><th>المبيعات</th><th>نون</th><th>البضاعة</th><th title="تقديري لحد ما نربط تقرير إعلانات نون">الإعلانات*</th><th>الصافي</th><th>الهامش</th><th>نون %</th>
              </tr>
            </thead>
            <tbody>
              {shown.map((x) => {
                const m = marginOf(x)
                return (
                  <tr key={x.sku} {...(by === 'product' && x.known ? rowLink(x.sku) : {})}>
                    <td className="np-name">
                      {by === 'category' ? <>{x.name}<div className="muted small">{int.format(x.n)} منتج</div></>
                        : <>{x.name || <span className="muted">مش في الكتالوج</span>}<div className="muted small" dir="ltr">{x.sku}</div></>}
                    </td>
                    <td className="num">{int.format(x.units)}</td>
                    <td className="num">{ltr(sar(x.sales))}</td>
                    <td className="num">{ltr(signed(x.fees))}</td>
                    <td className="num">{x.net === null && by === 'product' ? '—' : ltr(signed(-x.cost))}</td>
                    <td className="num">{ltr(signed(-x.ads))}</td>
                    <td className={`num strong ${x.net !== null && x.net < 0 ? 'bad-text' : ''}`} data-sort={x.net ?? ''}>
                      {x.net === null ? <span className="tag">مالوش تكلفة</span> : ltr(signed(x.net))}
                    </td>
                    <td className="num" data-sort={m ?? ''}><Margin m={m} /></td>
                    <td className={`num ${x.fee_pct !== null && x.fee_pct > over ? 'warn-text' : ''}`} data-sort={x.fee_pct ?? ''}>{pct(x.fee_pct)}</td>
                  </tr>
                )
              })}
            </tbody>
          </table>
        </div>
      )}
      {rows.length > shown.length && (
        <button type="button" className="btn btn-sm np-more" onClick={() => setAll(true)}>اعرض الـ {int.format(rows.length)} كلهم</button>
      )}
    </section>
  )
}

function Margin({ m }) {
  if (m === null) return '—'
  const w = Math.max(0, Math.min(40, m)) / 40 * 100
  return (
    <span className="np-m">
      <span className="np-m-track" aria-hidden="true"><span className={m < 0 ? 'np-m-fill neg' : 'np-m-fill'} style={{ width: `${m < 0 ? 100 : w}%` }} /></span>
      {ltr(pct(m))}
    </span>
  )
}
