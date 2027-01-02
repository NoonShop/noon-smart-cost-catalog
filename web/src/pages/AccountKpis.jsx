// «متابعة الحساب»: the account's 15 figures for a month (0142), and every account side by side (admins).
import { useState } from 'react'
import { accountKpis, accountsKpis } from '@api'
import { useLoad, Loading, ErrorBox } from '../ui.jsx'
import './AllAccounts.css'
import './AccountKpis.css'

const int = new Intl.NumberFormat('en-US', { maximumFractionDigits: 0 })
const n0 = (v) => (v === null || v === undefined ? '—' : int.format(Math.round(Number(v))))
const pct = (v) => (v === null || v === undefined ? '—' : `${Number(v).toLocaleString('en-US', { maximumFractionDigits: 1 })}٪`)
const thisMonth = () => new Date().toISOString().slice(0, 7)

// [label, value, unit, what it means]
const GROUPS = (k) => [
  ['المبيعات', [
    ['القطع المباعة', k.month_totals.units, 'قطعة', 'مجموع القطع المطلوبة في الشهر (تقرير مبيعات نون)'],
    ['قيمة المباع', k.month_totals.revenue, 'ر.س', 'قيمة القطع اللي اتشحنت'],
    ['أصناف باعت', k.month_totals.selling, 'صنف', 'باعت قطعة واحدة على الأقل في الشهر'],
    ['أصناف فوق 1000 ر.س', k.month_totals.over_1000, 'صنف', 'مبيعاتها في الشهر أكتر من 1000 ر.س'],
    ['أصناف باعت لأول مرة', k.month_totals.new_sold, 'صنف', 'أول بيعة ليها في تاريخ الحساب كانت الشهر ده'],
  ]],
  ['التخزين والمرتجعات', [
    ['الوحدات المتخزنة', k.month_totals.stored, 'قطعة', 'القطع اللي مخازن نون استلمتها (سجل مخزون نون)'],
    ['عدد التخزينات', k.month_totals.storages, 'شحنة', 'شحنات التخزين (ASN) اللي اتستلمت، كل شحنة مرة في كل يوم استلام'],
    ['القطع المرتجعة', k.month_totals.returns, 'قطعة', 'مرتجعات العملاء اللي رجعت مخازن نون'],
    ['أصناف جديدة اتضافت', k.month_totals.new_added, 'صنف', 'ظهرت على نون لأول مرة الشهر ده'],
  ]],
  ['المخزون والمشتريات', [
    ['قيمة المشتريات للحساب', k.month_totals.purchases_value, 'ر.س', 'القطع اللي اتخزنت في نون الشهر ده × التكلفة'],
    ['قيمة المخزون', k.month_totals.stock_value, 'ر.س', `مخزون نون بالتكلفة في ${k.data?.stock || 'آخر يوم'}`],
    ['المخزون ÷ المبيعات', k.month_totals.stock_to_sales_pct, '٪', `قيمة المخزون بالتكلفة ÷ مبيعات آخر 30 يوم (${n0(k.month_totals.sales_30)} ر.س)`],
    ['اتشرت ولسه ماتخزنتش', k.now.not_stored_value, 'ر.س', 'اتنقلت لنون من Odoo في آخر 60 يوم ونون لسه مااستلمهاش × التكلفة (دلوقتي)'],
  ]],
  ['حالة المنتجات دلوقتي', [
    ['مش قابلة للبيع', k.now.not_sellable, 'صنف', `مش Live على نون دلوقتي، منهم ${n0(k.now.not_sellable_with_stock)} عليهم مخزون`],
    ['تقييمها تحت 3', k.now.low_rated, 'صنف', 'واجهة نون الرسمية مافيهاش التقييمات، فمش متاح'],
  ]],
]

export default function AccountKpis() {
  const [month, setMonth] = useState(thisMonth())
  const [all, setAll] = useState(false)
  return (
    <>
      <header className="page-head akpi-head">
        <div>
          <h1>متابعة الحساب</h1>
          <p className="muted">أرقام الحساب في الشهر، من تقارير نون الرسمية ومن Odoo.</p>
        </div>
        <div className="akpi-controls">
          <label className="akpi-month">الشهر
            <input type="month" value={month} max={thisMonth()} onChange={(e) => e.target.value && setMonth(e.target.value)} />
          </label>
          <div className="chips" role="group" aria-label="العرض">
            <button type="button" className={`chip${all ? '' : ' active'}`} aria-pressed={!all} onClick={() => setAll(false)}>الحساب ده</button>
            <button type="button" className={`chip${all ? ' active' : ''}`} aria-pressed={all} onClick={() => setAll(true)}>كل الحسابات</button>
          </div>
        </div>
      </header>
      {all ? <AllKpis month={month} /> : <OneAccount month={month} />}
    </>
  )
}

function OneAccount({ month }) {
  const { data: k, error, loading, reload } = useLoad(() => accountKpis(`${month}-01`), [month])
  if (loading) return <Loading />
  if (error) return <ErrorBox error={error} onRetry={reload} />
  const days = (k.days || []).filter((d) => d.units !== null || d.stored !== null || d.returns !== null || d.new_added !== null)
  return (
    <div className="akpi">
      <p className="muted small">آخر مبيعات وصلت: {k.data?.sales || '—'} · آخر حركة مخزون من نون: {k.data?.ledger || '—'}</p>
      {GROUPS(k).map(([title, items]) => (
        <section key={title} className="akpi-group" aria-label={title}>
          <h2>{title}</h2>
          <div className="stats">
            {items.map(([label, v, unit, hint]) => (
              <div key={label} className="stat" title={hint}>
                <div className="stat-label">{label}</div>
                <div className="stat-value">{unit === '٪' ? pct(v) : n0(v)}{unit !== '٪' && v !== null && v !== undefined && <small> {unit}</small>}</div>
                <div className="akpi-hint">{hint}</div>
              </div>
            ))}
          </div>
        </section>
      ))}
      <section className="akpi-group" aria-label="يوم بيوم">
        <h2>يوم بيوم</h2>
        {days.length === 0 ? <p className="muted">مفيش بيانات في الشهر ده.</p> : (
          <div className="allac-wrap">
            <table className="allac akpi-days">
              <thead>
                <tr>
                  <th scope="col">اليوم</th><th scope="col">قطع مباعة</th><th scope="col">قيمة المباع</th><th scope="col">وحدات متخزنة</th>
                  <th scope="col">تخزينات</th><th scope="col">مرتجعات</th><th scope="col">باعت لأول مرة</th><th scope="col">أصناف جديدة</th>
                </tr>
              </thead>
              <tbody>
                {days.map((d) => (
                  <tr key={d.day}>
                    <th scope="row">{d.day}</th>
                    <td>{n0(d.units)}</td><td>{n0(d.revenue)}</td><td>{n0(d.stored)}</td><td>{n0(d.storages)}</td>
                    <td>{n0(d.returns)}</td><td>{n0(d.new_sold)}</td><td>{n0(d.new_added)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>
    </div>
  )
}

// [label, value, unit, a total makes sense?]
const ROWS = [
  ['group', 'المبيعات'],
  ['القطع المباعة', (k) => k.month_totals?.units, '', true],
  ['قيمة المباع', (k) => k.month_totals?.revenue, 'ر.س', true],
  ['أصناف باعت', (k) => k.month_totals?.selling, '', true],
  ['أصناف فوق 1000 ر.س', (k) => k.month_totals?.over_1000, '', true],
  ['أصناف باعت لأول مرة', (k) => k.month_totals?.new_sold, '', true],
  ['group', 'التخزين والمرتجعات'],
  ['الوحدات المتخزنة', (k) => k.month_totals?.stored, '', true],
  ['عدد التخزينات', (k) => k.month_totals?.storages, '', true],
  ['القطع المرتجعة', (k) => k.month_totals?.returns, '', true],
  ['أصناف جديدة اتضافت', (k) => k.month_totals?.new_added, '', true],
  ['group', 'المخزون والمشتريات'],
  ['قيمة المشتريات للحساب', (k) => k.month_totals?.purchases_value, 'ر.س', true],
  ['قيمة المخزون', (k) => k.month_totals?.stock_value, 'ر.س', true],
  ['المخزون ÷ المبيعات', (k) => k.month_totals?.stock_to_sales_pct, '٪', false],
  ['اتشرت ولسه ماتخزنتش', (k) => k.now?.not_stored_value, 'ر.س', true],
  ['group', 'حالة المنتجات دلوقتي'],
  ['مش قابلة للبيع', (k) => k.now?.not_sellable, '', true],
]

function AllKpis({ month }) {
  const { data, error, loading, reload } = useLoad(() => accountsKpis(`${month}-01`), [month])
  if (loading) return <Loading />
  if (error) return <ErrorBox error={error} onRetry={reload} />
  const cols = data.map((a) => ({ ...a, k: a.kpis && !a.kpis.error ? a.kpis : null }))
  const ratio = (list) => {
    const s = list.reduce((a, c) => a + (Number(c.k?.month_totals?.sales_30) || 0), 0)
    const v = list.reduce((a, c) => a + (Number(c.k?.month_totals?.stock_value) || 0), 0)
    return s > 0 ? Math.round((1000 * v) / s) / 10 : null
  }
  return (
    <div className="allac-wrap">
      <table className="allac">
        <thead>
          <tr>
            <th scope="col"><span className="sr-only">الرقم</span></th>
            {cols.map((c) => <th key={c.code} scope="col">{c.name_ar}</th>)}
            {cols.length > 1 && <th scope="col" className="allac-total">الإجمالي</th>}
          </tr>
        </thead>
        <tbody>
          {ROWS.map(([label, get, unit, sum], i) => {
            if (label === 'group') return <tr key={i} className="allac-group"><th colSpan={cols.length + 2} scope="colgroup">{get}</th></tr>
            const vals = cols.map((c) => (c.k ? get(c.k) : null))
            const total = unit === '٪' ? ratio(cols) : vals.reduce((a, v) => a + (Number(v) || 0), 0)
            const show = (v) => (unit === '٪' ? pct(v) : <>{n0(v)}{unit && v !== null && v !== undefined && <small> {unit}</small>}</>)
            return (
              <tr key={i}>
                <th scope="row">{label}</th>
                {vals.map((v, j) => (
                  <td key={cols[j].code}>{cols[j].k ? show(v) : <span className="muted small">{cols[j].kpis?.error ? 'مش متاح' : '—'}</span>}</td>
                ))}
                {cols.length > 1 && <td className="allac-total">{sum || unit === '٪' ? show(total) : ''}</td>}
              </tr>
            )
          })}
        </tbody>
      </table>
    </div>
  )
}
