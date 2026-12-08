import { useState } from 'react'
import { reviewProducts, lastRunResults } from '@api'
import { STATUS, REVIEW_STATUSES, money, dateTime } from '../lib/format.js'
import { useLoad, Loading, ErrorBox, StatusBadge, Empty, go } from '../ui.jsx'
import Candidates from './Candidates.jsx'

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

export default function Review() {
  const [status, setStatus] = useState('')
  const [open, setOpen] = useState(null)
  const { data, error, loading, reload } = useLoad(async () => {
    const rows = await reviewProducts(status || null)
    const runs = await lastRunResults(rows.slice(0, 300).map((r) => r.id))
    const latest = {}
    for (const r of runs) if (!latest[r.product_id]) latest[r.product_id] = r
    return { rows, latest }
  }, [status])

  return (
    <>
      <header className="page-head">
        <h1>مراجعة البيانات</h1>
        {data && <span className="muted">{data.rows.length} منتج</span>}
      </header>
      <div className="chips">
        <button className={status === '' ? 'chip active' : 'chip'} onClick={() => setStatus('')}>الكل</button>
        {REVIEW_STATUSES.map((s) => (
          <button key={s} className={status === s ? 'chip active' : 'chip'} onClick={() => setStatus(s)}>{STATUS[s].label}</button>
        ))}
      </div>
      {status && HELP[status] && <p className="muted">{HELP[status]}</p>}

      {loading && <Loading />}
      {error && <ErrorBox error={error} onRetry={reload} />}
      {data && data.rows.length === 0 && <Empty>لا توجد منتجات تحتاج مراجعة 🎉</Empty>}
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
