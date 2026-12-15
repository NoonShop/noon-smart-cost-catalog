import { productMovement } from '@api'
import { count, dateTime } from '../lib/format.js'
import { GROWTH, STAG, growthText } from '../lib/movement.js'
import { useLoad, Loading, ErrorBox, Empty } from '../ui.jsx'
import './Movement.css'

const day = (v) => (v ? String(v).slice(0, 10) : '—')

/**
 * The product's movement (owner rules, project doc 06): growth = last 30 days vs the 30 before;
 * stagnation = only with stock on Noon and a recorded inbound transfer (Odoo: showroom → Noon Shop Store).
 * Every number that led to the status is shown, so the status can be checked by hand.
 */
export default function MovementPanel({ sku }) {
  const { data, error, loading, reload } = useLoad(() => productMovement(sku), [sku])
  if (loading && !data) return <section className="card"><h2>حركة المنتج</h2><Loading /></section>
  if (error) return <section className="card"><h2>حركة المنتج</h2><ErrorBox error={error} onRetry={reload} /></section>
  if (!data || !data.growth_status) {
    return <section className="card"><h2>حركة المنتج</h2><Empty>لسه ما اتحسبتش — بتتحسب بعد كل مزامنة.</Empty></section>
  }
  const m = data
  const g = GROWTH[m.growth_status] || {}
  const st = STAG[m.stag_status] || {}
  const judged = ['good', 'mild', 'medium', 'high', 'resumed', 'recent'].includes(m.stag_status)
  return (
    <section className="card movement-panel" aria-label="حركة المنتج">
      <h2>حركة المنتج <small className="muted">— لحد {day(m.ref_day)} (آخر يوم في تقرير مبيعات نون)</small></h2>
      <div className="movement-top">
        <div className={`price-box ${g.tone || ''}`}>
          <div className="muted small">النمو</div>
          <div className="price-value"><span aria-hidden="true">{g.icon}</span> {g.label} {growthText(m)}</div>
          <div className="small">آخر 30 يوم: <b>{count(m.units_30)}</b> قطعة · الـ 30 اللي قبلها: <b>{count(m.units_prev_30)}</b></div>
          <div className="small muted">{g.rule}</div>
          {m.below_usual && <div className="small trend-bad">أقل من معدله المعتاد ({count(m.usual_monthly)} قطعة في الشهر قبل كده)</div>}
          {m.not_live_days > 0 && <div className="small trend-bad">اتأثر بإيقاف المنتج على نون {m.not_live_days} يوم من آخر 30</div>}
        </div>
        <div className={`price-box ${st.tone || ''}`}>
          <div className="muted small">الركود</div>
          <div className="price-value"><span aria-hidden="true">{st.icon}</span> {st.label}</div>
          {st.why && <div className="small muted">{st.why}</div>}
          <div className="small"><b>الإجراء:</b> {m.action}</div>
        </div>
      </div>

      <div className="mv-tiles">
        <div className="mv-t"><span className="l">مخزون نون دلوقتي</span><span className="v">{count(m.stock_qty)}</span><span className="s">قطعة</span></div>
        <div className="mv-t"><span className="l">آخر وارد لنون</span><span className="v">{m.last_in_day ? count(m.last_in_qty) : '—'}</span>
          <span className="s">{m.last_in_day ? `${day(m.last_in_day)} · من ${count(m.days_since_in)} يوم` : 'مفيش تحويل'}</span></div>
        {judged && <>
          <div className="mv-t"><span className="l">اتباع من آخر وارد</span><span className="v">{count(m.sold_since_in)}</span>
            <span className="s">{m.sales_partial ? 'من أول يوم عندنا في التقرير' : 'قطعة'}</span></div>
          <div className="mv-t"><span className="l">سرعة البيع</span><span className="v">{m.daily_rate === null ? '—' : Number(m.daily_rate).toFixed(2)}</span><span className="s">قطعة في اليوم</span></div>
          <div className={`mv-t ${m.cover_days !== null && Number(m.cover_days) > 60 ? 'warn' : ''}`}><span className="l">المخزون يكفي</span>
            <span className="v">{m.cover_days === null ? '—' : Math.round(Number(m.cover_days))}</span><span className="s">يوم</span></div>
        </>}
        <div className={`mv-t ${m.days_no_sale > 14 ? 'warn' : ''}`}><span className="l">آخر بيع</span><span className="v">{m.last_sale_day ? day(m.last_sale_day) : '—'}</span>
          <span className="s">{m.last_sale_day ? `من ${count(m.days_no_sale)} يوم` : 'مابعش'}</span></div>
      </div>
      {(m.last_out_day || m.same_barcode_skus?.length > 0) && (
        <dl className="kv mv-notes">
          {m.last_out_day && <><dt>آخر رجوع من نون لصالة العرض</dt><dd>{day(m.last_out_day)}</dd></>}
          {m.same_barcode_skus?.length > 0 && <>
            <dt>نفس الباركود</dt><dd className="small">بيشترك مع <span className="mono" dir="ltr">{m.same_barcode_skus.join('، ')}</span> — كل تحويل بيتقسم عليهم حسب مبيعات كل واحد في الـ 90 يوم اللي قبله</dd>
          </>}
        </dl>
      )}

      {m.transfers?.length > 0 && (
        <details className="pricing-history">
          <summary>تحويلات Odoo ({m.transfers.length})</summary>
          <table className="table table-compact">
            <thead><tr><th>اليوم</th><th>الاتجاه</th><th>التحويل</th><th>الكمية</th>{m.same_barcode_skus?.length > 0 && <th>نصيب المنتج ده</th>}</tr></thead>
            <tbody>
              {m.transfers.map((t, i) => (
                <tr key={i}>
                  <td>{day(t.day)}</td>
                  <td>{t.source === 'adjustment' ? 'تسوية جرد ← نون' : t.direction === 'in' ? 'صالة العرض ← نون' : 'نون ← صالة العرض'}</td>
                  <td className="mono" dir="ltr">{t.picking || '—'}</td>
                  <td className="num">{count(t.qty)} {t.uom && t.uom !== 'Units' ? t.uom : ''}</td>
                  {m.same_barcode_skus?.length > 0 && <td className="num">{t.my_qty == null ? '—' : count(t.my_qty)}</td>}
                </tr>
              ))}
            </tbody>
          </table>
        </details>
      )}
      <div className="muted small">اتحسب {dateTime(m.computed_at)} — القواعد: النمو بالقطع المباعة، والركود بس للي ليه مخزون وتحويل وارد.</div>
    </section>
  )
}
