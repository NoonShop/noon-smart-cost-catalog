import { useMemo, useState } from 'react'
import { noonProduct, noonProductSales, noonProductMoney } from '@api'
import {
  money, count, pct, day, change, noonValue, BUY_BOX, BUY_BOX_TONE, NOON_FIELD, NOON_FIELD_GROUPS,
} from '../lib/format.js'
import { NOON_CHANGES_COLUMNS, download } from '../lib/exporter.js'
import { useLoad, Loading, ErrorBox, Empty } from '../ui.jsx'
import { useKept } from '../lib/kept.js'

const SHOW = 60

/** Everything about one product on Noon: offer, last 30 days, Buy Box, FBN stock, the sales chart for any period, history. */
export default function NoonPanel({ sku, productName, finalPrice = null, basePrice = null, withHistory = true }) {
  const { data, error, loading, reload } = useLoad(() => noonProduct(sku), [sku])
  if (loading && !data) return <section className="card"><h2>على نون</h2><Loading /></section>
  if (error) return <section className="card"><h2>على نون</h2><ErrorBox error={error} onRetry={reload} /></section>
  const { offer, stats, listing, daily = [], changes = [], orders_90: orders, fees_90: fees } = data || {}
  if (!offer && !stats) {
    return (
      <>
        <section className="card noon-panel" aria-label="على نون">
          <h2>على نون</h2>
          {listing ? <ListingStatus listing={listing} />
            : <Empty>المنتج ده لسه ما اتفحصش على نون (المزامنة اليومية بتفحص كل منتج ليه Partner SKU، وبتسحب الكتالوج والمبيعات والمخزون).</Empty>}
        </section>
        {withHistory && changes.length > 0 && <NoonHistory sku={sku} productName={productName} changes={changes} />}
      </>
    )
  }
  const s = stats || {}
  const ch = change(s.units_30, s.units_prev_30)
  const netPerItem = fees?.items ? Number(fees.net_proceeds || 0) / fees.items : null
  return (
    <>
      <section className="card noon-panel" aria-label="على نون">
        <div className="noon-head">
          <h2>على نون</h2>
          <div className="row-gap">
            {offer && (offer.listed
              ? <span className="badge badge-ok">موجود في الكتالوج</span>
              : <span className="badge badge-bad">اختفى من كتالوج نون</span>)}
            {offer && offer.is_active === false && <span className="badge badge-warn">مش مفعّل</span>}
            <span className={`badge badge-${BUY_BOX_TONE[s.buy_box_state || 'none']}`}>{BUY_BOX[s.buy_box_state || 'none']}</span>
            {s.stock_qty === 0 && <span className="badge badge-bad">مخزون FBN خلص</span>}
            {listing?.live === false && <span className="badge badge-bad">مش Live</span>}
          </div>
        </div>
        {listing && (listing.live === false || listing.error) && <ListingStatus listing={listing} />}

        <div className="noon-stats">
          <Metric label="مبيعات آخر 30 يوم" value={count(s.units_30)} sub={<span className={`trend-${ch.tone}`}>{ch.text} <span className="muted">(قبلها {count(s.units_prev_30)})</span></span>} />
          <Metric label="الإيراد (30 يوم)" value={money(s.revenue_30)} />
          <Metric label="زوارك (30 يوم)" value={count(s.visitors_30)} />
          <Metric label="الـ Buy Box" value={s.buy_box_state === 'none' || !s.buy_box_state ? '—' : pct(s.buy_box_pct)}
            sub={s.buy_box_day ? `يوم ${day(s.buy_box_day)}` : 'مفيش زيارات آخر 7 أيام'} tone={BUY_BOX_TONE[s.buy_box_state || 'none']} />
          <Metric label="مخزون FBN" value={count(s.stock_qty)} sub={s.stock_day ? `يوم ${day(s.stock_day)}` : null} tone={s.stock_qty === 0 ? 'bad' : null} />
          <Metric label="آخر بيع" value={s.last_sale_day ? day(s.last_sale_day) : 'ما باعش'} />
        </div>
        {s.sales_last_day && <div className="muted small">«30 يوم» = لحد {day(s.sales_last_day)} (آخر يوم وصل من نون).</div>}

        <div className="noon-grid">
          {offer && (
            <div className="noon-box"><h3 className="pp-sub">الأسعار والكتالوج</h3>
            <dl className="kv">
              {finalPrice !== null && <><dt>السعر النهائي (اللي العميل شايفه)</dt><dd><b>{money(finalPrice)}</b> <small className="muted">بعد أي عرض أو حملة أو خصم — الموقع بيحسب الربح عليه</small></dd></>}
              {basePrice !== null && <><dt>سعرك الأساسي على نون</dt><dd>{money(basePrice)}{finalPrice !== null && Number(basePrice) > Number(finalPrice) + 0.01 && <span className="promo-tag">أقل من سعرك −{Math.round((1 - Number(finalPrice) / Number(basePrice)) * 100)}%</span>}</dd></>}
              <dt>السعر في تقرير الكتالوج</dt><dd>{money(offer.price)}</dd>
              <dt>سعر العرض في التقرير</dt>
              <dd>{offer.sale_price ? <>{money(offer.sale_price)} <small className="muted">({day(offer.sale_start)} ← {day(offer.sale_end)})</small></> : '—'}</dd>
              <dt>السعر الفعّال في التقرير</dt>
              <dd>
                {money(offer.active_price)}
                {finalPrice !== null && offer.active_price !== null && Number(offer.active_price) !== Number(finalPrice) && (
                  <div className="small warn-note">مختلف عن السعر النهائي — التقرير بيتأخر في تحديث العروض والحملات اللي خلصت، والموقع بيحسب على السعر النهائي.</div>
                )}
              </dd>
              <dt>حالة نون</dt><dd dir="ltr" className="mono">{offer.noon_status || '—'}</dd>
              <dt>الاسم على نون</dt><dd className="small">{offer.title || '—'}</dd>
              <dt>الماركة / الفئة</dt><dd>{offer.brand || '—'} / {offer.family || '—'}</dd>
              <dt>ظهر أول مرة في المزامنة</dt><dd>{day(offer.first_seen_at)}</dd>
            </dl></div>
          )}
          <div className="noon-box"><h3 className="pp-sub">الطلبات والرسوم (90 يوم)</h3>
          <dl className="kv">
            <dt>طلبات آخر 90 يوم</dt><dd>{count(orders?.items)} قطعة</dd>
            <dt>اتلغت / مرتجع</dt><dd>{count(orders?.cancelled)} / {count(orders?.returned)}</dd>
            <dt>صافي نون (90 يوم)</dt><dd>{money(fees?.net_proceeds)} <small className="muted">لـ {count(fees?.items)} قطعة</small></dd>
            <dt>متوسط الصافي للقطعة</dt><dd><b>{netPerItem === null ? '—' : money(netPerItem)}</b></dd>
            <dt>عمولة نون / رسوم FBN</dt><dd>{money(fees?.referral_fee)} / {money(fees?.fulfillment_fee)}</dd>
          </dl></div>
        </div>

        <SalesChart sku={sku} daily={daily} lastDay={s.sales_last_day} />
      </section>

      {withHistory && <NoonHistory sku={sku} productName={productName} changes={changes} />}
    </>
  )
}

/** The product page's «السجل» tab: Noon's changes alone. */
export function NoonHistoryTab({ sku, productName }) {
  const { data, error, loading, reload } = useLoad(() => noonProduct(sku), [sku])
  if (loading && !data) return <section className="card"><h2>سجل المنتج على نون</h2><Loading /></section>
  if (error) return <section className="card"><h2>سجل المنتج على نون</h2><ErrorBox error={error} onRetry={reload} /></section>
  return <NoonHistory sku={sku} productName={productName} changes={data?.changes || []} />
}

/** Live on Noon or not, and Noon's reasons (offer issues + content / QC / brand problems). */
function ListingStatus({ listing: l }) {
  const problems = l.content?.problems || []
  return (
    <div className={`listing-status ${l.live ? 'listing-ok' : 'listing-bad'}`} aria-label="حالة المنتج على نون">
      <div className="listing-head">
        {l.error ? <span className="badge badge-warn">ما اتقراش من نون</span>
          : l.live ? <span className="badge badge-ok">Live على نون</span> : <span className="badge badge-bad">مش Live على نون</span>}
        {l.is_active === false && <span className="badge badge-warn">مش مفعّل</span>}
        {l.net_stock !== null && l.net_stock !== undefined && <span className="muted small">المخزون عند نون: {count(l.net_stock)}</span>}
        <span className="muted small">آخر فحص: {day(l.checked_at)}</span>
      </div>
      {l.error && <div className="small">{l.error}</div>}
      {(l.issues || []).length > 0 && (
        <>
          <div className="small"><b>السبب حسب نون:</b></div>
          <ul className="issue-list">
            {l.issues.map((i, k) => (
              <li key={k}><b>{i.reason || '—'}</b>{i.subreason ? ` — ${i.subreason}` : ''}{i.description ? <div className="muted small">{i.description}</div> : null}</li>
            ))}
          </ul>
        </>
      )}
      {problems.length > 0 && (
        <>
          <div className="small"><b>فحص المحتوى عند نون</b>
            {l.content?.qc && Object.keys(l.content.qc).length > 0 && <span className="muted"> — QC: {Object.entries(l.content.qc).map(([k, v]) => `${k.toUpperCase()} ${v}`).join('، ')}</span>}
            {l.content?.completeness && Object.keys(l.content.completeness).length > 0 && <span className="muted"> — اكتمال المحتوى: {Object.entries(l.content.completeness).map(([k, v]) => `${k.toUpperCase()} ${v}`).join('، ')}</span>}
          </div>
          <ul className="issue-list">{problems.map((x) => <li key={x}><bdi>{x}</bdi></li>)}</ul>
        </>
      )}
      {!l.live && !l.error && !(l.issues || []).length && !problems.length && <div className="small muted">نون ما ذكرش سبب.</div>}
    </div>
  )
}

function Metric({ label, value, sub, tone }) {
  return (
    <div className={`noon-metric ${tone ? `metric-${tone}` : ''}`}>
      <span className="stat-label">{label}</span>
      <span className="metric-value">{value}</span>
      {sub && <span className="small">{sub}</span>}
    </div>
  )
}

// the periods to pick; «days» counts back from the last day Noon reported
const RANGES = [['1', 'امبارح'], ['7', '7 أيام'], ['30', '30 يوم'], ['90', '90 يوم'], ['365', 'سنة'], ['custom', 'فترة تختارها']]
const iso = (d) => d.toISOString().slice(0, 10)
const back = (dayStr, n) => { const d = new Date(`${dayStr}T00:00:00Z`); d.setUTCDate(d.getUTCDate() - n); return iso(d) }

/** Sales for a period: units (bars), Buy Box (strip), FBN stock (line), with the period's totals against the one before. */
function SalesChart({ sku, daily, lastDay }) {
  const last = lastDay || daily[daily.length - 1]?.day || iso(new Date())
  const [range, setRange] = useKept('SalesChart.range', '90')
  const [from, setFrom] = useKept('SalesChart.from', back(last, 29))
  const [to, setTo] = useKept('SalesChart.to', last)
  const span = range === 'custom' ? [from, to] : [back(last, Number(range) - 1), last]
  const key = `${span[0]}|${span[1]}`
  const ok = span[0] && span[1] && span[1] >= span[0]
  const r = useLoad(() => (ok ? noonProductSales(sku, span[0], span[1]) : Promise.resolve(null)), [sku, key])
  const mo = useLoad(() => (ok ? noonProductMoney(sku, span[0], span[1]) : Promise.resolve(null)), [sku, key])
  const d = r.data
  const m = mo.data
  const ch = d ? change(d.total.units, d.prev.units) : null
  const label = range === 'custom' ? `${day(span[0])} ← ${day(span[1])}` : RANGES.find(([k]) => k === range)[1]
  return (
    <div className="noon-chart">
      <div className="range-bar">
        <div className="chips" role="tablist" aria-label="الفترة">
          {RANGES.map(([k, l]) => (
            <button key={k} type="button" role="tab" aria-selected={range === k} className={range === k ? 'chip active' : 'chip'} onClick={() => setRange(k)}>{l}</button>
          ))}
        </div>
        {range === 'custom' && (
          <div className="range-custom">
            <label>من <input type="date" value={from} max={to} onChange={(e) => setFrom(e.target.value)} /></label>
            <label>لـ <input type="date" value={to} min={from} max={last} onChange={(e) => setTo(e.target.value)} /></label>
          </div>
        )}
      </div>
      {r.error && <ErrorBox error={r.error} onRetry={r.reload} />}
      {!d && !r.error && <Loading />}
      {d && (
        <>
          <div className="range-sum">
            <div><span className="stat-label">اتباع</span><b>{count(d.total.units)}</b>
              <small className={`trend-${ch.tone}`}>{ch.text} <span className="muted">عن الفترة اللي قبلها ({count(d.prev.units)})</span></small>
              {m && <small className="muted">مرتجع {count(m.orders.returned)} · اتلغى {count(m.orders.cancelled)}</small>}</div>
            <div><span className="stat-label">الإيراد</span><b>{money(d.total.revenue)}</b></div>
            <MoneyTiles m={m} loading={mo.loading} error={mo.error} />
            <div><span className="stat-label">أيام فيها بيع</span><b>{count(d.total.days_sold)}</b><small className="muted">من {count(d.days)} يوم</small></div>
            <div><span className="stat-label">متوسط في اليوم</span><b>{(Number(d.total.units) / d.days).toFixed(1)}</b></div>
            <div><span className="stat-label">التحويل</span><b>{d.total.conversion === null || d.total.conversion === undefined ? '—' : `${d.total.conversion}%`}</b><small className="muted">{count(d.total.visitors)} زيارة</small></div>
            <div><span className="stat-label">الـ Buy Box</span><b>{d.total.buy_box_pct === null || d.total.buy_box_pct === undefined ? '—' : `${Number(d.total.buy_box_pct)}%`}</b><small className="muted">متوسط الفترة</small></div>
          </div>
          <Bars rows={d.rows} weekly={d.bucket === 'week'} label={label} best={d.total.best_day} />
          <div className="muted small">لحد {day(d.last_day)} (آخر يوم وصل من نون){d.bucket === 'week' ? '. الفترة أطول من 120 يوم، فكل عمود = أسبوع.' : ''}</div>
        </>
      )}
    </div>
  )
}

/** Noon's commission + fees and the net for the same period, read like «صافي الربح» (the net for managers only). */
function MoneyTiles({ m, loading, error }) {
  if (error) return <div><span className="stat-label">عمولة ورسوم نون</span><b>—</b><small className="muted">ماقدرناش نقرا الرسوم</small></div>
  if (!m) return loading ? <div><span className="stat-label">عمولة ورسوم نون</span><b>…</b></div> : null
  const est = m.estimated_from ? `من ${day(m.estimated_from)} تقديري` : null
  return (
    <>
      <div><span className="stat-label">عمولة ورسوم نون</span><b>{money(Number(m.fees) + Number(m.adjustments))}</b>
        {m.fee_pct !== null && m.fee_pct !== undefined && <small className="muted">{m.fee_pct}% من المبيعات</small>}
        <small className="muted">عمولة {money(m.referral_fee)}</small>
        <small className="muted">FBN {money(m.fulfillment_fee)}</small>
        {Number(m.adjustments) ? <small className="muted">مرتجعات وتسويات {money(m.adjustments)}</small> : null}</div>
      {m.manager && (
        <div><span className="stat-label">صافي الربح</span>
          <b className={m.net === null ? '' : Number(m.net) < 0 ? 'trend-bad' : 'trend-ok'}>{m.net === null ? '—' : money(m.net)}</b>
          <small className="muted">{m.no_cost ? 'مفيش تكلفة للمنتج' : `لـ ${count(m.settled_units)} قطعة اتحاسبت`}</small>
          <small className="muted">بعد الرسوم والتكلفة والإعلانات</small>
          {est && <small className="muted" title="تقرير رسوم نون لسه ماوصلش للأيام دي، فالرسوم محسوبة بنسبة العقد">{est}</small>}</div>
      )}
    </>
  )
}

function Bars({ rows, weekly, label, best }) {
  const [hover, setHover] = useState(null)
  if (!rows.length) return null
  const W = 900, H = 150, top = 8, bar = W / rows.length
  const maxU = Math.max(1, ...rows.map((x) => Number(x.units || 0)))
  const stocks = rows.map((x) => (x.stock === null || x.stock === undefined ? null : Number(x.stock)))
  const maxS = Math.max(1, ...stocks.filter((v) => v !== null))
  const y = (u) => top + (H - top) * (1 - u / maxU)
  const ys = (v) => top + (H - top) * (1 - v / maxS)
  let path = ''
  stocks.forEach((v, i) => { if (v !== null) path += `${path && stocks[i - 1] !== null ? 'L' : 'M'}${(i + 0.5) * bar},${ys(v)} ` })
  const bbColor = (p) => (p === null || p === undefined ? '#e4e7ec' : Number(p) >= 100 ? '#157f3b' : Number(p) > 0 ? '#e0a100' : '#b42318')
  const h = hover !== null ? rows[hover] : null
  return (
    <>
      <div className="chart-head">
        <b>{label}</b>
        <span className="legend"><i className="lg-bar" /> قطع اتباعت{weekly ? ' في الأسبوع' : ''}</span>
        <span className="legend"><i className="lg-line" /> مخزون FBN</span>
        <span className="legend"><i className="lg-bb" /> الـ Buy Box (أخضر = صاحبه، أصفر = متقاسم، رمادي = مفيش زيارات)</span>
      </div>
      <svg viewBox={`0 0 ${W} ${H + 16}`} role="img" aria-label={`المبيعات ومخزون FBN والـ Buy Box — ${label}`} onMouseLeave={() => setHover(null)}>
        {rows.map((x, i) => (
          <g key={x.day} onMouseEnter={() => setHover(i)}>
            <rect x={i * bar} y={0} width={bar} height={H + 16} fill="transparent" />
            {Number(x.units) > 0 && <rect x={i * bar + Math.min(1, bar * 0.1)} y={y(Number(x.units))} width={Math.max(1, bar - Math.min(2, bar * 0.2))} height={H - y(Number(x.units))} fill={hover === i ? '#1b5fc1' : '#7aa7e8'} rx="1" />}
            <rect x={i * bar} y={H + 6} width={bar} height={8} fill={bbColor(x.buy_box_pct)} />
          </g>
        ))}
        {path && <path d={path} fill="none" stroke="#2a2f3a" strokeWidth="1.6" />}
      </svg>
      <div className="chart-axis small muted"><span>{day(rows[0].day)}</span><span>{day(rows[rows.length - 1].day)}</span></div>
      <div className="small chart-tip" aria-live="polite">
        {h ? <>
          <b>{weekly ? `أسبوع ${day(h.day)}` : day(h.day)}</b> — اتباع {count(h.units || 0)} · زوارك {count(h.visitors)} من {count(h.total_visitors)} ·
          Buy Box {pct(h.buy_box_pct)} · مخزون {h.stock === null || h.stock === undefined ? 'مش معروف' : count(h.stock)}
        </> : <span className="muted">مرّر على أي {weekly ? 'أسبوع' : 'يوم'} عشان تشوف أرقامه.{best ? ` أعلى يوم: ${day(best.day)} (${count(best.units)} قطعة).` : ''}</span>}
      </div>
    </>
  )
}

/** The product's history on Noon (like "سجل المنتج"): what changed, from → to, which day. */
function NoonHistory({ sku, productName, changes }) {
  const [group, setGroup] = useKept('NoonHistory.group', '')
  const [show, setShow] = useKept('NoonHistory.show', SHOW)
  const [busy, setBusy] = useState('')
  const [error, setError] = useState(null)
  const fields = NOON_FIELD_GROUPS.find(([k]) => k === group)?.[2]
  const rows = useMemo(() => (fields ? changes.filter((c) => fields.includes(c.field)) : changes), [changes, group])

  async function exportAs(format) {
    setBusy(format); setError(null)
    try {
      await download(format, {
        fileName: `noon-history-${sku}`, title: `سجل نون — ${sku}`, columns: NOON_CHANGES_COLUMNS,
        rows: rows.map((c) => ({ ...c, sku, product_name: productName })),
        filters: [['SKU', sku], ['البنود', NOON_FIELD_GROUPS.find(([k]) => k === group)?.[1]], ['عدد السطور', rows.length]],
      })
    } catch (e) { setError(e) } finally { setBusy('') }
  }

  return (
    <section className="card" aria-label="سجل المنتج على نون">
      <div className="noon-head">
        <h2>سجل المنتج على نون</h2>
        <div className="row-gap">
          <button type="button" className="btn btn-sm" disabled={!!busy || !rows.length} onClick={() => exportAs('xlsx')}>{busy === 'xlsx' ? 'جاري التجهيز…' : '⇩ Excel'}</button>
          <button type="button" className="btn btn-sm" disabled={!!busy || !rows.length} onClick={() => exportAs('csv')}>{busy === 'csv' ? 'جاري التجهيز…' : '⇩ CSV'}</button>
        </div>
      </div>
      <p className="muted small">
        كل تغيير ظهر في تقارير نون: السعر والعروض، التفعيل والحالة، الظهور في الكتالوج، مخزون FBN، والـ Buy Box.
        التاريخ هو اليوم اللي التغيير ظهر فيه. نون مابيقولش مين اللي عمل التغيير.
      </p>
      <div className="chips" role="tablist">
        {NOON_FIELD_GROUPS.map(([k, label, fs]) => {
          const n = fs ? changes.filter((c) => fs.includes(c.field)).length : changes.length
          return (
            <button key={k} role="tab" aria-selected={group === k} className={group === k ? 'chip active' : 'chip'}
              onClick={() => { setGroup(k); setShow(SHOW) }}>{label} ({n})</button>
          )
        })}
      </div>
      <ErrorBox error={error} />
      {rows.length === 0 ? <Empty>مفيش تغييرات مسجلة{group ? ' في البنود دي' : ''} لحد دلوقتي. أول ما حاجة تتغير على نون هتظهر هنا.</Empty> : (
        <>
          <div className="table-wrap">
            <table className="table table-compact noon-history">
              <thead><tr><th>اليوم</th><th>البند</th><th>من</th><th>إلى</th></tr></thead>
              <tbody>
                {rows.slice(0, show).map((c) => (
                  <tr key={c.id}>
                    <td className="nowrap">{day(c.day)}</td>
                    <td>{NOON_FIELD[c.field] || c.field}</td>
                    <td className="muted">{noonValue(c.field, c.old_value)}</td>
                    <td><b>{noonValue(c.field, c.new_value)}</b></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          {rows.length > show && (
            <div className="row-gap"><button type="button" className="btn btn-sm" onClick={() => setShow(show + 200)}>عرض المزيد ({rows.length - show} باقي)</button></div>
          )}
        </>
      )}
    </section>
  )
}
