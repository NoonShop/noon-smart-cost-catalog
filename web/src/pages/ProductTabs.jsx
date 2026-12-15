import { money, plain } from '../lib/format.js'

// The product page tabs (owner's pick, 15 Dec: big buttons, each with its number under it) and the cost equation.
const int = new Intl.NumberFormat('en-US', { maximumFractionDigits: 0 })

export default function ProductTabs({ tab, setTab, p, summary: s, historyCount }) {
  const tabs = [
    ['overview', 'نظرة عامة', p.final_cost !== null && p.final_cost !== undefined
      ? `تكلفة ${plain(p.final_cost)}${s?.margin !== null && s?.margin !== undefined ? ` · هامش ${s.margin}%` : ''}` : 'مالوش تكلفة'],
    ['noon', 'نون', s ? [s.live === true ? 'Live' : s.live === false ? 'مش Live' : null, s.noon_stock !== null && s.noon_stock !== undefined ? `FBN ${int.format(s.noon_stock)}` : null].filter(Boolean).join(' · ') || '—' : '…'],
    ['movement', 'حركة المنتج', s ? `${int.format(s.units_30)} في 30 يوم` : '…'],
    ['tasks', 'المهام', 'شغل الفريق على المنتج'],
    ['log', 'السجل', `${int.format(historyCount)} تغيير تكلفة + نون`],
  ]
  return (
    <div className="ptabs" role="tablist" aria-label="أقسام المنتج">
      {tabs.map(([k, label, sub]) => (
        <button key={k} type="button" role="tab" aria-selected={tab === k} className={tab === k ? 'on' : ''} onClick={() => setTab(k)}>
          {label}<small>{sub}</small>
        </button>
      ))}
    </div>
  )
}

/** Unit price × pieces − discount = cost, as one line of boxes (read-only; the rows under it edit each part). */
export function CostEquation({ p }) {
  if (p.unit_price === null || p.unit_price === undefined) return null
  const disc = p.discount_type
    ? (p.discount_type === 'percent' ? `${Number(p.discount_value)}%` : plain(p.discount_value))
    : null
  const discAmount = p.discount_type && p.gross_cost !== null ? Number(p.gross_cost) - Number(p.final_cost) : null
  return (
    <div className="cost-eq" aria-label="معادلة التكلفة">
      <div className="ce-term"><span className="l">سعر الوحدة</span><span className="v">{plain(p.unit_price)}</span><span className="s">{p.cost_locked ? 'يدوي' : `من Odoo${p.uom_name ? ` / ${p.uom_name}` : ''}`}</span></div>
      <span className="ce-op" aria-hidden="true">×</span>
      <div className="ce-term"><span className="l">عدد القطع</span><span className="v">{p.quantity}</span><span className="s">{p.quantity_source === 'manual' ? 'مثبت يدوي' : p.quantity_source === 'name' ? 'من الاسم' : 'افتراضي'}</span></div>
      {disc && <>
        <span className="ce-op" aria-hidden="true">−</span>
        <div className="ce-term"><span className="l">الخصم</span><span className="v">{disc}</span><span className="s">{discAmount !== null ? `${money(discAmount)}` : ''}</span></div>
      </>}
      <span className="ce-op" aria-hidden="true">=</span>
      <div className="ce-term ce-res"><span className="l">التكلفة</span><span className="v cost-final">{plain(p.final_cost)}</span><span className="s">ر.س</span></div>
    </div>
  )
}
