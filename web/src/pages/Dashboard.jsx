import { dashboardStats, statusCounts, movementSummary } from '@api'
import { STATUS } from '../lib/format.js'
import { useLoad, Loading, ErrorBox, Empty, go } from '../ui.jsx'
import Overview from './Overview.jsx'
import ActivityTimeline from './ActivityTimeline.jsx'
import { GROWTH, STAG } from '../lib/movement.js'
import './Movement.css'
import './Overview.css'

export default function Dashboard({ profile }) {
  const { data, error, loading, reload } = useLoad(async () => {
    const [stats, counts, movement] = await Promise.all([dashboardStats(), statusCounts(), movementSummary().catch(() => null)])
    return { stats, counts, movement }
  }, [])

  if (loading) return <Loading />
  if (error) return <ErrorBox error={error} onRetry={reload} />
  const { stats, counts, movement } = data

  return (
    <>
      <header className="page-head">
        <h1>لوحة المتابعة</h1>
      </header>

      <Overview profile={profile} />

      <div className="dash-row">
        <CatalogHealth stats={stats} counts={counts} />
        {movement && <MovementSummary m={movement} />}
      </div>

      <div className="dash-full">
        <ActivityTimeline profile={profile} />
      </div>
    </>
  )
}

const TONE_COLOR = { ok: '#2f9e5a', warn: '#e0a100', bad: '#d92d20', info: '#3866df', muted: '#b4b8be' }
const pct = (n, total) => (total ? Math.round((100 * n) / total) : 0)

// one stacked bar: how much of the catalog has a cost; then every status as a small row
function CatalogHealth({ stats, counts }) {
  const total = Math.max(1, stats.total_products)
  const parts = [
    { key: 'with', label: 'لها تكلفة', n: stats.with_cost, color: '#2f9e5a', to: 'catalog?cost=with' },
    { key: 'without', label: 'بدون تكلفة', n: stats.without_cost, color: '#e0a100', to: 'catalog?no_cost' },
  ]
  const sorted = [...counts].sort((a, b) => b.products - a.products)
  return (
    <section className="ov-panel dash-cat" aria-labelledby="dash-cat">
      <div className="ov-panel-head"><h2 id="dash-cat">التكلفة في الكتالوج</h2>
        <button type="button" className="btn-link" onClick={() => go('review')}>{stats.needing_review} تحتاج مراجعة</button></div>
      <div className="dash-total">
        <button type="button" className="dash-total-n" onClick={() => go('catalog')}><span className="stat-value">{stats.total_products.toLocaleString('en-US')}</span> منتج</button>
        <span className="dash-total-p"><b>{pct(stats.with_cost, total)}%</b> ليها تكلفة</span>
      </div>
      <div className="ov-seg" role="img" aria-label={parts.map((x) => `${x.label} ${x.n}`).join('، ')}>
        {parts.map((x) => x.n > 0 && <span key={x.key} style={{ flexGrow: x.n, background: x.color }} />)}
      </div>
      <div className="seg-legend">
        {parts.map((x) => (
          <button key={x.key} type="button" onClick={() => go(x.to)}><i style={{ background: x.color }} />{x.label} <b>{x.n.toLocaleString('en-US')}</b></button>
        ))}
      </div>
      <h3 className="dash-sub">حسب حالة المطابقة مع Odoo</h3>
      {sorted.length === 0 ? <Empty>لا توجد منتجات بعد — ابدأ باستيراد كتالوج Noon.</Empty> : (
        <ul className="dash-status">
          {sorted.map((c) => (
            <li key={c.match_status}>
              <button type="button" onClick={() => go(`catalog?status=${c.match_status}`)}>
                <i style={{ background: TONE_COLOR[STATUS[c.match_status]?.tone] || '#b4b8be' }} />
                <span className="dash-status-label">{STATUS[c.match_status]?.label || c.match_status}</span>
                <span className="dash-status-bar"><span style={{ width: `${Math.max(1.5, pct(c.products, sorted[0].products))}%`, background: TONE_COLOR[STATUS[c.match_status]?.tone] || '#b4b8be' }} /></span>
                <b>{c.products.toLocaleString('en-US')}</b>
              </button>
            </li>
          ))}
        </ul>
      )}
    </section>
  )
}

const GROWTH_COLOR = { strong_growth: '#157f3b', growth: '#4caf72', started: '#86cf9f', resumed: '#b7e2c4', stable: '#9aa0a6', unstable: '#e9c46a',
  decline: '#f4a259', strong_decline: '#e05a47', stopped: '#b42318', out_of_stock: '#c9cdd2', no_sales: '#e7e9ec' }
const STAG_COLOR = { high: '#b42318', medium: '#f4a259', mild: '#e9c46a', resumed: '#86cf9f', good: '#157f3b', recent: '#8fb6e8', no_stock: '#c9cdd2', no_transfer: '#e7e9ec' }

/** Growth and stagnation (database 0028) as two stacked bars; every part opens those products in the catalog. */
function MovementSummary({ m }) {
  const stag = { ...m.stagnation }
  if (stag.no_barcode) stag.no_transfer = (stag.no_transfer || 0) + stag.no_barcode
  delete stag.no_barcode
  const block = (title, map, counts, colors, key) => {
    const parts = Object.entries(map).filter(([k]) => counts?.[k]).map(([k, v]) => ({ k, v, n: counts[k] }))
    return (
      <div className="dash-move">
        <h3 className="dash-sub">{title}</h3>
        <div className="ov-seg" role="img" aria-label={parts.map((x) => `${x.v.label} ${x.n}`).join('، ')}>
          {parts.map((x) => <span key={x.k} style={{ flexGrow: x.n, background: colors[x.k] }} title={`${x.v.label}: ${x.n}`} />)}
        </div>
        <ul className="seg-legend">
          {parts.map((x) => (
            <li key={x.k}>
              <button type="button" className="chip" onClick={() => go(`catalog?${key}=${x.k === 'no_transfer' ? 'not_assessable' : x.k}`)}>
                <i style={{ background: colors[x.k] }} />{x.v.label} <b>{x.n}</b>
              </button>
            </li>
          ))}
        </ul>
      </div>
    )
  }
  return (
    <section className="ov-panel movement-summary" aria-labelledby="dash-move">
      <div className="ov-panel-head"><h2 id="dash-move">حركة المنتجات</h2>
        <span>لحد {String(m.ref_day || '').slice(0, 10) || '—'}{m.transfers_last ? '' : ' · تحويلات Odoo لسه ماتقرتش'}</span></div>
      {block('النمو — آخر 30 يوم قدام اللي قبلها', GROWTH, m.growth, GROWTH_COLOR, 'growth')}
      {block('الركود', STAG, stag, STAG_COLOR, 'stagnation')}
      {m.below_usual > 0 && <p className="ov-muted">{m.below_usual} منتج مبيعاته أقل من معدله المعتاد.</p>}
    </section>
  )
}
