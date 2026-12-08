import { dashboardStats, statusCounts, recentCostRuns, recentImports, movementSummary } from '@api'
import { STATUS, dateTime } from '../lib/format.js'
import { useLoad, Loading, ErrorBox, Stat, StatusBadge, Empty, go } from '../ui.jsx'
import SyncPanel from './SyncPanel.jsx'
import Overview from './Overview.jsx'
import BackupPanel from './BackupPanel.jsx'
import { GROWTH, STAG } from '../lib/movement.js'
import './Movement.css'
import './Overview.css'

const RUN_STATUS = { running: 'جاري', completed: 'تم', failed: 'فشل' }

export default function Dashboard({ profile }) {
  const { data, error, loading, reload } = useLoad(async () => {
    const [stats, counts, runs, imports, movement] = await Promise.all([
      dashboardStats(), statusCounts(), recentCostRuns(), recentImports(), movementSummary().catch(() => null)])
    return { stats, counts, runs, imports, movement }
  }, [])

  if (loading) return <Loading />
  if (error) return <ErrorBox error={error} onRetry={reload} />
  const { stats, counts, runs, imports, movement } = data

  return (
    <>
      <header className="page-head">
        <h1>لوحة المتابعة</h1>
      </header>

      <Overview profile={profile} />

      <h2 className="dash-h">الكتالوج والتكلفة</h2>
      <section className="stats">
        <Stat label="إجمالي المنتجات" value={stats.total_products} onClick={() => go('catalog')} />
        <Stat label="منتجات لها تكلفة" value={stats.with_cost} tone="ok" />
        <Stat label="منتجات بدون تكلفة" value={stats.without_cost} tone="warn" onClick={() => go('catalog?no_cost')} />
        <Stat label="تحتاج مراجعة" value={stats.needing_review} tone="bad" onClick={() => go('review')} />
      </section>

      {movement && <MovementSummary m={movement} />}

      <div className="grid-2">
        <section className="card">
          <h2>المنتجات حسب الحالة</h2>
          {counts.length === 0 ? <Empty>لا توجد منتجات بعد — ابدأ باستيراد كتالوج Noon.</Empty> : (
            <ul className="status-list">
              {[...counts].sort((a, b) => b.products - a.products).map((c) => (
                <li key={c.match_status}>
                  <StatusBadge status={c.match_status} />
                  <span className="status-count">{c.products}</span>
                  <span className="status-bar" style={{ width: `${(100 * c.products) / Math.max(1, stats.total_products)}%` }}
                    data-tone={STATUS[c.match_status]?.tone} />
                </li>
              ))}
            </ul>
          )}
        </section>

        <section className="card">
          <h2>آخر تحديثات التكلفة</h2>
          <p className="muted small">آخر تحديث تكلفة: {dateTime(stats.last_cost_update_at)} · آخر تشغيل: {dateTime(stats.last_cost_run_at)}</p>
          {runs.length === 0 ? <Empty>لم يتم تشغيل أي تحديث بعد. التحديث يعمل تلقائيًا كل يوم الصبح بعد مزامنة نون.</Empty> : (
            <table className="table table-compact">
              <thead><tr><th>#</th><th>التاريخ</th><th>النوع</th><th>الحالة</th><th>محدَّث</th><th>مراجعة</th></tr></thead>
              <tbody>
                {runs.map((r) => (
                  <tr key={r.id}>
                    <td>{r.id}</td>
                    <td>{dateTime(r.started_at)}</td>
                    <td>{r.trigger === 'scheduled' ? 'مجدول' : r.scope_sku ? <>منتج <span className="mono" dir="ltr">{r.scope_sku}</span></> : 'يدوي'}</td>
                    <td><span className={`badge badge-${r.status === 'completed' ? 'ok' : r.status === 'failed' ? 'bad' : 'muted'}`}
                      title={r.error_message || ''}>{RUN_STATUS[r.status]}</span></td>
                    <td>{r.counts?.cost_updated ?? '—'}</td>
                    <td>{r.counts?.review ?? '—'}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
          <h2 className="mt">آخر عمليات الاستيراد</h2>
          <p className="muted small">آخر استيراد: {dateTime(stats.last_import_at)}</p>
          {imports.length === 0 ? <Empty>لا توجد عمليات استيراد بعد.</Empty> : (
            <table className="table table-compact">
              <thead><tr><th>#</th><th>الملف</th><th>التاريخ</th><th>جديد</th><th>محدَّث</th><th>أخطاء</th></tr></thead>
              <tbody>
                {imports.map((r) => (
                  <tr key={r.id}>
                    <td>{r.id}</td><td className="ellipsis">{r.file_name || r.source}</td><td>{dateTime(r.started_at)}</td>
                    <td>{r.new_count}</td><td>{r.updated_count}</td><td>{r.error_count}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
        </section>
      </div>

      <h2 className="dash-h">المزامنة والنسخ الاحتياطية</h2>
      <div className="grid-2 dash-sys">
        <SyncPanel profile={profile} onFinished={reload} />
        <BackupPanel profile={profile} />
      </div>
    </>
  )
}

/** How many products in each growth / stagnation status (database 0028); a click opens them in the catalog. */
function MovementSummary({ m }) {
  const row = (map, counts, key) => Object.entries(map).filter(([k]) => counts?.[k])
    .map(([k, v]) => (
      <li key={k}>
        <button type="button" className={`chip badge-${v.tone}`} onClick={() => go(`catalog?${key}=${k === 'no_transfer' ? 'not_assessable' : k}`)}>
          {v.icon} {v.label} <b>{counts[k]}</b>
        </button>
      </li>
    ))
  const stag = { ...m.stagnation }
  if (stag.no_barcode) stag.no_transfer = (stag.no_transfer || 0) + stag.no_barcode
  delete stag.no_barcode
  return (
    <section className="card movement-summary">
      <h2>حركة المنتجات <small className="muted">— لحد {String(m.ref_day || '').slice(0, 10) || '—'}{m.transfers_last ? '' : ' · تحويلات Odoo لسه ماتقرتش'}</small></h2>
      <h3 className="small">النمو (آخر 30 يوم قدام اللي قبلها)</h3>
      <ul className="chips">{row(GROWTH, m.growth, 'growth')}</ul>
      <h3 className="small">الركود</h3>
      <ul className="chips">{row(STAG, stag, 'stagnation')}</ul>
      {m.below_usual > 0 && <div className="small muted">{m.below_usual} منتج مبيعاته أقل من معدله المعتاد.</div>}
    </section>
  )
}
