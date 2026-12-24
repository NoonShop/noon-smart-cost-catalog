import { useMemo, useState } from 'react'
import { isLosing } from '../lib/pricing.js'
import { runningOffers } from '@api'
import { useLoad, Loading, ErrorBox, Empty } from '../ui.jsx'
import { money } from '../lib/format.js'
import { n, t } from '../lib/exporter.js'
import { ExportButtons, useExport, rowLink, ltr } from './toolkit.jsx'
import { useKept } from '../lib/kept.js'
import { useBarcodeSkus, matches } from '../lib/codeSearch.js'

// «العروض» (database 0072): every product whose final price on Noon is under its own price — a sale the store set,
// or a campaign / Noon discount — with the profit at that price; plus offers that just ended and sales coming up.

const day = (s) => (s ? new Date(`${s}T00:00:00Z`).toLocaleDateString('ar-EG-u-nu-latn', { day: 'numeric', month: 'short', timeZone: 'UTC' }) : '—')
const todayIso = () => new Date(Date.now() + 3 * 3600e3).toISOString().slice(0, 10)   // Riyadh
const daysLeft = (end) => (end ? Math.round((Date.parse(`${end}T00:00:00Z`) - Date.parse(`${todayIso()}T00:00:00Z`)) / 864e5) : null)

const KIND = { sale: 'سعر عرض', campaign: 'حملة / خصم نون' }
const FILTERS = [
  ['running', 'شغالة', (x) => x.status === 'running'],
  ['loss', 'بتخسر', (x) => x.status === 'running' && x.profit !== null && Number(x.profit) < 0],
  ['below', 'أقل من الهدف', (x) => x.status === 'running' && x.target_price !== null && Number(x.final_price) < Number(x.target_price)],
  ['ending', 'بتخلص خلال 3 أيام', (x) => x.status === 'running' && x.sale_end && daysLeft(x.sale_end) <= 3],
  ['nosale', 'مابتبيعش (7 أيام)', (x) => x.status === 'running' && x.units_7 === 0],
  ['ended', 'خلصت', (x) => x.status === 'ended'],
  ['upcoming', 'جاية', (x) => x.status === 'upcoming'],
]

export default function Offers() {
  const { data, loading, error, reload } = useLoad(() => runningOffers(), [])
  const [f, setF] = useKept('Offers.f', 'running')
  const [q, setQ] = useKept('Offers.q', '')
  const ex = useExport()
  const list = data || []
  const codes = useBarcodeSkus(q)
  const counts = useMemo(() => Object.fromEntries(FILTERS.map(([k, , fn]) => [k, list.filter(fn).length])), [list])
  const rows = useMemo(() => {
    const fn = FILTERS.find(([k]) => k === f)[2]
    const s = q.trim().toLowerCase()
    return list.filter((x) => fn(x) && matches(s, codes, x.sku, x.product_name, x.category))
  }, [list, f, q, codes])

  function exportAs(format) {
    ex.run(format, { fileName: `offers-${f}`, title: 'العروض', rows,
      filters: [['الفلتر', FILTERS.find(([k]) => k === f)[1]]],
      columns: [['SKU', (x) => t(x.sku)], ['المنتج', (x) => t(x.product_name)], ['النوع', (x) => t(KIND[x.kind])],
        ['سعرك على نون', (x) => n(x.own_price)], ['السعر النهائي', (x) => n(x.final_price)], ['الخصم %', (x) => n(x.discount_pct)],
        ['سعر العرض', (x) => n(x.sale_price)], ['من', (x) => t(x.sale_start)], ['لحد', (x) => t(x.sale_end)],
        ['المكسب في القطعة', (x) => n(x.profit)], ['الهامش %', (x) => n(x.margin)], ['أقل سعر للهدف', (x) => n(x.target_price)],
        ['مبيعات 7 أيام', (x) => n(x.units_7)], ['الـ 7 اللي قبلها', (x) => n(x.units_prev_7)], ['مخزون نون', (x) => n(x.noon_stock)]] })
  }

  if (loading && !data) return <Loading />
  if (error) return <ErrorBox error={error} onRetry={reload} />
  return (
    <div className="offers">
      <p className="muted small">
        كل منتج سعره النهائي على نون أقل من سعرك (سعر عرض حطيته، أو حملة أو خصم من نون)، بالمكسب على السعر اللي العميل بيدفعه دلوقتي.
        السعر النهائي بيتقرا من نون 3 مرات في اليوم.
      </p>
      <div className="toolbar">
        <div className="chips" role="group" aria-label="فلتر">
          {FILTERS.map(([k, l]) => (
            <button key={k} type="button" className={f === k ? 'chip active' : 'chip'} onClick={() => setF(k)}>
              {l} <span className="chip-n">{counts[k]}</span>
            </button>
          ))}
        </div>
        <input className="search" type="search" placeholder="SKU أو باركود أو اسم أو تصنيف…" value={q} onChange={(e) => setQ(e.target.value)} aria-label="بحث" />
        <ExportButtons onExport={exportAs} busy={ex.busy} disabled={!rows.length} />
      </div>
      <ErrorBox error={ex.error} />
      {rows.length === 0 ? <Empty>مفيش منتجات بالفلتر ده.</Empty> : (
        <div className="table-wrap">
          <table className="table table-click offers-table">
            <thead>
              <tr>
                <th>المنتج</th><th>النوع</th><th>سعرك</th><th>السعر النهائي</th><th>الخصم</th><th>لحد</th>
                <th>المكسب في القطعة</th><th>الهامش</th><th>أقل سعر للهدف</th><th>مبيعات 7 أيام</th><th>مخزون نون</th>
              </tr>
            </thead>
            <tbody>
              {rows.slice(0, 500).map((x) => {
                const left = daysLeft(x.sale_end)
                const loss = x.margin !== null && isLosing(Number(x.margin) / 100)
                const below = x.target_price !== null && x.final_price !== null && Number(x.final_price) < Number(x.target_price)
                const shown = x.status === 'upcoming' ? x.sale_price : x.final_price
                return (
                  <tr key={x.sku} {...rowLink(x.sku)}>
                    <td className="np-name">{x.product_name || x.sku}<div className="muted small" dir="ltr">{x.sku}</div></td>
                    <td>{KIND[x.kind]}{x.status === 'ended' && <div className="muted small">خلص — التقرير لسه شايله</div>}
                      {x.status === 'upcoming' && <div className="muted small">يبدأ {day(x.sale_start)}</div>}</td>
                    <td className="num">{ltr(money(x.own_price))}</td>
                    <td className="num strong">{ltr(money(shown))}{x.status === 'ended' && <div className="muted small">كان {ltr(money(x.report_price))}</div>}</td>
                    <td className="num" data-sort={x.discount_pct ?? ''}>{x.discount_pct !== null ? ltr(`${x.discount_pct}%`) : '—'}</td>
                    <td data-sort={x.sale_end || ''}>{x.sale_end ? <>{day(x.sale_end)}{x.status === 'running' && left !== null && left <= 3 && <span className="tag tag-warn">باقي {Math.max(left, 0)} يوم</span>}</> : <span className="muted">—</span>}</td>
                    <td className={`num ${loss ? 'bad-text' : ''}`} data-sort={x.profit ?? ''}>{x.profit === null ? <span className="muted">مالوش تكلفة</span> : ltr(money(x.profit))}</td>
                    <td className={`num ${loss ? 'bad-text' : ''}`} data-sort={x.margin ?? ''}>{x.margin === null ? '—' : ltr(`${x.margin}%`)}</td>
                    <td className="num">{ltr(money(x.target_price))}</td>
                    <td className="num" data-sort={x.units_7}>{x.units_7} <span className="muted small">(قبلها {x.units_prev_7})</span></td>
                    <td className="num" data-sort={x.noon_stock ?? ''}>{x.noon_stock ?? '—'}{x.live === false && <div className="muted small">مش Live</div>}</td>
                  </tr>
                )
              })}
            </tbody>
          </table>
          {rows.length > 500 && <p className="muted small">أول 500 من {rows.length} — صدّر Excel عشان الكل.</p>}
        </div>
      )}
    </div>
  )
}
