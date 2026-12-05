import { useMemo, useState } from 'react'
import { noonProduct } from '@api'
import {
  money, count, pct, day, change, noonValue, BUY_BOX, BUY_BOX_TONE, NOON_FIELD, NOON_FIELD_GROUPS,
} from '../lib/format.js'
import { NOON_CHANGES_COLUMNS, download } from '../lib/exporter.js'
import { useLoad, Loading, ErrorBox, Empty } from '../ui.jsx'

const SHOW = 60

/** Everything about one product on Noon: offer, last 30 days, Buy Box, FBN stock, 90 days chart, history. */
export default function NoonPanel({ sku, productName }) {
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
        {changes.length > 0 && <NoonHistory sku={sku} productName={productName} changes={changes} />}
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
            <dl className="kv">
              <dt>السعر</dt><dd>{money(offer.price)}</dd>
              <dt>سعر العرض</dt>
              <dd>{offer.sale_price ? <>{money(offer.sale_price)} <small className="muted">({day(offer.sale_start)} ← {day(offer.sale_end)})</small></> : '—'}</dd>
              <dt>السعر الفعلي دلوقتي</dt><dd><b>{money(offer.active_price)}</b></dd>
              <dt>حالة نون</dt><dd dir="ltr" className="mono">{offer.noon_status || '—'}</dd>
              <dt>الاسم على نون</dt><dd className="small">{offer.title || '—'}</dd>
              <dt>الماركة / الفئة</dt><dd>{offer.brand || '—'} / {offer.family || '—'}</dd>
              <dt>ظهر أول مرة في المزامنة</dt><dd>{day(offer.first_seen_at)}</dd>
            </dl>
          )}
          <dl className="kv">
            <dt>طلبات آخر 90 يوم</dt><dd>{count(orders?.items)} قطعة</dd>
            <dt>اتلغت / مرتجع</dt><dd>{count(orders?.cancelled)} / {count(orders?.returned)}</dd>
            <dt>صافي نون (90 يوم)</dt><dd>{money(fees?.net_proceeds)} <small className="muted">لـ {count(fees?.items)} قطعة</small></dd>
            <dt>متوسط الصافي للقطعة</dt><dd><b>{netPerItem === null ? '—' : money(netPerItem)}</b></dd>
            <dt>عمولة نون / رسوم FBN</dt><dd>{money(fees?.referral_fee)} / {money(fees?.fulfillment_fee)}</dd>
          </dl>
        </div>

        <DailyChart daily={daily} />
      </section>

      <NoonHistory sku={sku} productName={productName} changes={changes} />
    </>
  )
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

/** Last 90 days: units sold a day (bars), Buy Box that day (strip), FBN stock (line). */
function DailyChart({ daily }) {
  const [hover, setHover] = useState(null)
  if (!daily.length) return null
  const W = 900, H = 150, top = 8, bar = W / daily.length
  const maxU = Math.max(1, ...daily.map((d) => Number(d.units || 0)))
  const stocks = daily.map((d) => (d.stock === null || d.stock === undefined ? null : Number(d.stock)))
  const maxS = Math.max(1, ...stocks.filter((v) => v !== null))
  const y = (u) => top + (H - top) * (1 - u / maxU)
  const ys = (v) => top + (H - top) * (1 - v / maxS)
  let path = ''
  stocks.forEach((v, i) => { if (v !== null) path += `${path && stocks[i - 1] !== null ? 'L' : 'M'}${(i + 0.5) * bar},${ys(v)} ` })
  const bbColor = (p) => (p === null || p === undefined ? '#e4e7ec' : Number(p) >= 100 ? '#157f3b' : Number(p) > 0 ? '#e0a100' : '#b42318')
  const h = hover !== null ? daily[hover] : null
  return (
    <div className="noon-chart">
      <div className="chart-head">
        <b>آخر 90 يوم</b>
        <span className="legend"><i className="lg-bar" /> قطع اتباعت</span>
        <span className="legend"><i className="lg-line" /> مخزون FBN</span>
        <span className="legend"><i className="lg-bb" /> الـ Buy Box (أخضر = صاحبه، أصفر = متقاسم، رمادي = مفيش زيارات)</span>
      </div>
      <svg viewBox={`0 0 ${W} ${H + 16}`} role="img" aria-label="المبيعات اليومية ومخزون FBN والـ Buy Box آخر 90 يوم"
        onMouseLeave={() => setHover(null)}>
        {daily.map((d, i) => (
          <g key={d.day} onMouseEnter={() => setHover(i)}>
            <rect x={i * bar} y={0} width={bar} height={H + 16} fill="transparent" />
            {Number(d.units) > 0 && <rect x={i * bar + 1} y={y(Number(d.units))} width={Math.max(1, bar - 2)} height={H - y(Number(d.units))} fill={hover === i ? '#1b5fc1' : '#7aa7e8'} rx="1" />}
            <rect x={i * bar} y={H + 6} width={bar} height={8} fill={bbColor(d.buy_box_pct)} />
          </g>
        ))}
        {path && <path d={path} fill="none" stroke="#2a2f3a" strokeWidth="1.6" />}
      </svg>
      <div className="chart-axis small muted"><span>{day(daily[0].day)}</span><span>{day(daily[daily.length - 1].day)}</span></div>
      <div className="small chart-tip" aria-live="polite">
        {h ? <>
          <b>{day(h.day)}</b> — اتباع {count(h.units || 0)} · زوارك {count(h.visitors)} من {count(h.total_visitors)} ·
          Buy Box {pct(h.buy_box_pct)} · مخزون {h.stock === null || h.stock === undefined ? 'مش معروف' : count(h.stock)}
        </> : <span className="muted">مرّر على أي يوم عشان تشوف أرقامه. أعلى مبيعات في يوم: {count(maxU)} · أعلى مخزون: {count(maxS)}</span>}
      </div>
    </div>
  )
}

/** The product's history on Noon (like "سجل المنتج"): what changed, from → to, which day. */
function NoonHistory({ sku, productName, changes }) {
  const [group, setGroup] = useState('')
  const [show, setShow] = useState(SHOW)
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
