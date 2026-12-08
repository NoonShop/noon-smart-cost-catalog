import { managerOverview, teamTasks } from '@api'
import { useLoad, ErrorBox, go } from '../ui.jsx'
import { count, money, day } from '../lib/format.js'
import { isLate, isOpen } from '../lib/team.js'
import './Overview.css'

const ltr = (v) => <bdi dir="ltr">{v}</bdi>
function delta(cur, avg) {
  if (!avg) return null
  const p = Math.round(((cur - avg) / avg) * 100)
  if (p === 0) return <span className="muted">زي متوسط الأسبوع</span>
  return <span className={p > 0 ? 'ok-text' : 'bad-text'}>{ltr(`${p > 0 ? '+' : ''}${p}%`)} عن متوسط الأسبوع</span>
}

// «نظرة سريعة»: the most important number from every tool; each tile opens its page
export default function Overview({ profile }) {
  const o = useLoad(() => managerOverview(), [])
  const tasks = useLoad(() => teamTasks(1).catch(() => null), [])
  if (o.error) return <ErrorBox error={o.error} onRetry={o.reload} />
  if (!o.data) return <section className="card overview"><h2>نظرة سريعة</h2><p className="muted small">بجمع الأرقام…</p></section>
  const { sales, stock, restock, issues, movers } = o.data
  const t = tasks.data || []
  const open = t.filter(isOpen); const late = open.filter(isLate)
  const mine = open.filter((x) => x.to_user === profile.id); const review = t.filter((x) => x.status === 'review')
  const Tile = ({ label, value, sub, to, tone }) => (
    <button type="button" className={`ov-tile${tone ? ` ov-${tone}` : ''}`} onClick={() => go(to)}>
      <span className="ov-value">{value}</span><span className="ov-label">{label}</span>{sub && <span className="ov-sub small">{sub}</span>}
    </button>
  )
  return (
    <section className="card overview">
      <div className="section-head"><h2>نظرة سريعة</h2><span className="muted small">مبيعات نون لحد {day(sales.day)}</span></div>
      <div className="ov-grid">
        <Tile label="مبيعات آخر يوم (قطعة)" value={count(sales.units)} sub={delta(sales.units, sales.avg_units_7)} to="profit/profit" />
        <Tile label="إيراد آخر يوم" value={money(sales.revenue)} sub={delta(sales.revenue, sales.avg_revenue_7)} to="profit/profit" />
        <Tile label="المخزون في نون (بالتكلفة)" value={money(stock.value)} sub={`${count(stock.units)} قطعة${stock.no_cost ? ` · ${count(stock.no_cost)} SKU من غير تكلفة` : ''}`} to="noon-tools/stock" />
        <Tile label="محتاج توريد" value={count(restock.out + restock.soon)} sub={`${count(restock.out)} خلص · ${count(restock.soon)} هيخلص`} to="noon-tools/restock" tone={restock.out ? 'warn' : ''} />
        <Tile label="مهام متأخرة" value={tasks.data ? count(late.length) : '…'} sub={tasks.data ? `${count(open.length)} مفتوحة · ${count(review.length)} للمراجعة · ${count(mine.length)} عندك` : ''} to="team/manage" tone={late.length ? 'bad' : ''} />
      </div>
      <h3 className="ov-h">محتاج نظرة</h3>
      <div className="ov-grid ov-issues">
        <Tile label="بيخسر بالسعر الحالي" value={count(issues.losing)} sub={`${count(issues.below_target)} أقل من الهدف`} to="catalog?below_target" tone={issues.losing ? 'bad' : ''} />
        <Tile label="التكلفة زادت والسعر لأ" value={count(issues.cost_up)} to="profit/costs" tone={issues.cost_up ? 'warn' : ''} />
        <Tile label="خسر الـ Buy Box" value={count(issues.buy_box_lost)} sub="من اللي باعوا آخر 30 يوم" to="catalog?not_buy_box" tone={issues.buy_box_lost ? 'warn' : ''} />
        <Tile label="مش Live وعليه مخزون" value={count(issues.not_live)} to="catalog?noon_problem" tone={issues.not_live ? 'bad' : ''} />
        <Tile label="وقف بيع" value={count(issues.stopped)} to="catalog?declining" />
        <Tile label="مخزون راكد للتصفية" value={money(issues.stagnant_value)} sub={`${count(issues.stagnant)} منتج`} to="noon-tools/liquidation" />
        <Tile label="الصلاحية" value={count(issues.expired + issues.expiring_30)} sub={`${count(issues.expired)} خلصت · ${count(issues.expiring_30)} خلال 30 يوم`} to="noon-tools/expiry" tone={issues.expired ? 'bad' : issues.expiring_30 ? 'warn' : ''} />
        <Tile label="من غير تكلفة" value={count(issues.no_cost)} to="catalog?no_cost" />
      </div>
      {(movers.up.length > 0 || movers.down.length > 0) && (
        <div className="ov-movers">
          {[['أكبر نمو', movers.up, 'ok'], ['أكبر تراجع', movers.down, 'bad']].map(([title, list, tone]) => (
            <div key={title}>
              <h3 className="ov-h">{title} <span className="muted small">(آخر 30 يوم مقابل اللي قبلها)</span></h3>
              {list.length === 0 ? <p className="muted small">مفيش</p> : (
                <ul>
                  {list.map((m) => (
                    <li key={m.sku}>
                      <a href={`#/product/${encodeURIComponent(m.sku)}`}>{m.product_name || m.sku}</a>
                      <span className="small muted">{ltr(`${m.units_prev_30} → ${m.units_30}`)}</span>
                      <b className={`${tone}-text small`}>{ltr(`${m.growth_pct > 0 ? '+' : ''}${Math.round(m.growth_pct)}%`)}</b>
                    </li>
                  ))}
                </ul>
              )}
            </div>
          ))}
        </div>
      )}
    </section>
  )
}
