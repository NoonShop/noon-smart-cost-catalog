import { useState } from 'react'
import { reviewProducts, lastRunResults, pinnedCosts, unlockManualCost } from '@api'
import { STATUS, REVIEW_STATUSES, money, dateTime, errorText } from '../lib/format.js'
import { useLoad, Loading, ErrorBox, StatusBadge, Empty, Notice, go, can } from '../ui.jsx'
import Candidates from './Candidates.jsx'
import PackQty from './PackQty.jsx'

const HELP = {
  no_barcode: 'أضف الباركود في ملف Noon وأعد الاستيراد.',
  barcode_not_in_odoo: 'تأكد من الباركود على Noon أو في Odoo.',
  multiple_odoo_products: 'نفس الباركود على أكثر من منتج في Odoo — يحتاج تصحيح في Odoo.',
  no_team_po: 'لا يوجد طلب شراء مؤكد لهذا المنتج من مشتري فريق Noon. لو فيه تكلفة قديمة فهي محفوظة.',
  ambiguous_po_lines: 'أحدث طلب فيه أكثر من سعر لنفس المنتج — راجع الطلب في Odoo.',
  discount_exceeds_cost: 'السعر الجديد أقل من الخصم الثابت — عدّل الخصم من صفحة المنتج.',
  barcode_changed: 'التكلفة القديمة محفوظة لحد التحديث الجاي بالباركود الجديد.',
  odoo_error: 'حصل خطأ أثناء القراءة من Odoo — هيتعاد في التحديث الجاي.',
}

export default function Review({ profile }) {
  const [status, setStatus] = useState(() => (window.location.hash.includes('pinned') ? 'pinned' : window.location.hash.includes('qty') ? 'qty' : ''))
  const [open, setOpen] = useState(null)
  const { data, error, loading, reload } = useLoad(async () => {
    if (status === 'pinned' || status === 'qty') return { rows: [], latest: {} }
    const rows = await reviewProducts(status || null)
    const runs = await lastRunResults(rows.slice(0, 300).map((r) => r.id))
    const latest = {}
    for (const r of runs) if (!latest[r.product_id]) latest[r.product_id] = r
    return { rows, latest }
  }, [status])

  return (
    <>
      <header className="page-head">
        <h1>مراجعة التكلفة</h1>
        {data && status !== 'pinned' && status !== 'qty' && <span className="muted">{data.rows.length} منتج</span>}
      </header>
      <div className="chips">
        <button className={status === '' ? 'chip active' : 'chip'} onClick={() => setStatus('')}>الكل</button>
        {REVIEW_STATUSES.map((s) => (
          <button key={s} className={status === s ? 'chip active' : 'chip'} onClick={() => setStatus(s)}>{STATUS[s].label}</button>
        ))}
        <button className={status === 'pinned' ? 'chip active' : 'chip'} onClick={() => setStatus('pinned')}>📌 تكلفة مثبتة</button>
        <button className={status === 'qty' ? 'chip active' : 'chip'} onClick={() => setStatus('qty')}>عدد القطع</button>
      </div>
      {status && HELP[status] && <p className="muted">{HELP[status]}</p>}

      {status === 'pinned' && <Pinned profile={profile} />}
      {status === 'qty' && <PackQty profile={profile} />}
      {status !== 'pinned' && status !== 'qty' && loading && <Loading />}
      {status !== 'pinned' && status !== 'qty' && error && <ErrorBox error={error} onRetry={reload} />}
      {status !== 'pinned' && status !== 'qty' && data && data.rows.length === 0 && <Empty>لا توجد منتجات تحتاج مراجعة 🎉</Empty>}
      {data && data.rows.length > 0 && (
        <div className="table-wrap">
          <table className="table">
            <thead>
              <tr><th>SKU</th><th>اسم المنتج</th><th>الباركود</th><th>الحالة</th><th>السبب</th><th>التكلفة المحفوظة</th><th>آخر فحص</th><th></th></tr>
            </thead>
            <tbody>
              {data.rows.map((r) => {
                const run = data.latest[r.id]
                const hasDetails = Array.isArray(run?.details?.candidates)
                return [
                  <tr key={r.id}>
                    <td className="mono" dir="ltr"><a href={`#/product/${encodeURIComponent(r.sku)}`}>{r.sku}</a></td>
                    <td className="name-cell">{r.product_name || '—'}</td>
                    <td className="mono" dir="ltr">{r.barcode || '—'}</td>
                    <td><StatusBadge status={r.match_status} /></td>
                    <td className="reason">{r.review_reason || '—'}</td>
                    <td>{money(r.final_cost)}</td>
                    <td>{dateTime(r.last_checked_at)}</td>
                    <td>
                      {hasDetails && <button className="btn btn-sm" onClick={() => setOpen(open === r.id ? null : r.id)}>{open === r.id ? 'إخفاء' : 'التفاصيل'}</button>}
                      <button className="btn btn-sm btn-ghost" onClick={() => go(`product/${encodeURIComponent(r.sku)}`)}>فتح</button>
                    </td>
                  </tr>,
                  open === r.id && hasDetails && (
                    <tr key={`${r.id}-d`} className="details-row"><td colSpan={8}><Candidates details={run.details} /></td></tr>
                  ),
                ]
              })}
            </tbody>
          </table>
        </div>
      )}
    </>
  )
}

// every product whose cost is typed in by hand and pinned: since when, and how far Odoo's latest purchase order is from it
function Pinned({ profile }) {
  const d = useLoad(() => pinnedCosts(), [])
  const [msg, setMsg] = useState(null)
  const [busy, setBusy] = useState('')
  const old = (x) => x.pinned_at && Date.now() - Date.parse(x.pinned_at) > 60 * 864e5
  const far = (x) => x.diff_pct !== null && x.diff_pct !== undefined && Math.abs(Number(x.diff_pct)) >= 5
  async function unpin(x) {
    if (!window.confirm(`تلغي تثبيت تكلفة ${x.sku}؟ التكلفة هتتحدث من Odoo في المزامنة الجاية.`)) return
    setBusy(x.sku); setMsg(null)
    try { await unlockManualCost(x.sku); setMsg({ ok: true, text: `اتلغى تثبيت ${x.sku}` }); d.reload() } catch (e) { setMsg({ ok: false, text: errorText(e) }) } finally { setBusy('') }
  }
  if (d.error) return <ErrorBox error={d.error} onRetry={d.reload} />
  if (d.loading && !d.data) return <Loading />
  const rows = d.data
  return (
    <>
      <p className="muted">
        المنتجات دي تكلفتها مكتوبة يدوي ومثبتة، فالمزامنة مع Odoo مش بتغيّرها. «Odoo دلوقتي» هو سعر آخر طلب شراء في Odoo، بيتسجل كل ليلة من غير ما يغيّر حاجة.
        المعلّم بالأصفر: مثبت من أكتر من 60 يوم، أو Odoo مختلف عنه بـ 5% أو أكتر.
      </p>
      {msg && <Notice tone={msg.ok ? 'ok' : 'bad'}>{msg.text}</Notice>}
      {rows.length === 0 ? <Empty>مفيش منتجات تكلفتها مثبتة.</Empty> : (
        <div className="table-wrap">
          <table className="table pinned-table">
            <thead><tr><th>SKU</th><th>اسم المنتج</th><th>التكلفة المثبتة</th><th>مثبتة من</th><th>مين</th><th>ملاحظة</th><th>Odoo دلوقتي</th><th>الفرق</th><th></th></tr></thead>
            <tbody>
              {rows.map((x) => (
                <tr key={x.id} className={old(x) || far(x) ? 'row-warn' : ''}>
                  <td className="mono" dir="ltr"><a href={`#/product/${encodeURIComponent(x.sku)}`}>{x.sku}</a></td>
                  <td className="name-cell">{x.product_name || '—'}</td>
                  <td className="num strong">{money(x.unit_price)}</td>
                  <td className={old(x) ? 'warn-text' : ''}>{dateTime(x.pinned_at)}</td>
                  <td>{x.pinned_by || '—'}</td>
                  <td className="small">{x.note || '—'}</td>
                  <td className="num">{x.odoo_price ? money(x.odoo_price) : '—'}{x.odoo_po && <div className="muted small" dir="ltr">{x.odoo_po}</div>}</td>
                  <td className={`num ${far(x) ? 'warn-text strong' : ''}`}>{x.diff_pct === null || x.diff_pct === undefined ? '—' : `${Number(x.diff_pct) > 0 ? '+' : ''}${Number(x.diff_pct)}%`}</td>
                  <td className="row-gap">
                    <button className="btn btn-sm btn-ghost" onClick={() => go(`product/${encodeURIComponent(x.sku)}`)}>فتح</button>
                    {can(profile, 'manual_cost') && <button className="btn btn-sm" disabled={busy === x.sku} onClick={() => unpin(x)}>ألغِ التثبيت</button>}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </>
  )
}

