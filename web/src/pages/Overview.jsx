import { managerOverview, teamTasks } from '@api'
import { useLoad, ErrorBox, go } from '../ui.jsx'
import { count, day } from '../lib/format.js'
import { isLate, isOpen } from '../lib/team.js'
import './Overview.css'

const ltr = (v) => <bdi dir="ltr">{v}</bdi>
const int = new Intl.NumberFormat('en-US', { maximumFractionDigits: 0 })
// whole riyals, the currency small after the number (stays on one line)
const sar = (v) => (v === null || v === undefined ? '—' : <>{ltr(int.format(Math.round(v)))}<small className="ov-cur">ر.س</small></>)

function Delta({ cur, avg }) {
  if (!avg) return null
  const p = Math.round(((cur - avg) / avg) * 100)
  if (p === 0) return <span className="ov-delta">زي متوسط الأسبوع</span>
  return (
    <span className="ov-delta">
      <span className={`ov-pill ${p > 0 ? 'up' : 'down'}`}>{p > 0 ? '▲' : '▼'} {ltr(`${Math.abs(p)}%`)}</span> عن متوسط الأسبوع
    </span>
  )
}

function Kpi({ label, value, sub, to, tone }) {
  return (
    <button type="button" className={`ov-kpi${tone ? ` t-${tone}` : ''}`} onClick={() => go(to)}>
      <span className="ov-label">{label}</span>
      <span className="ov-value">{value}</span>
      {sub && <span className="ov-sub">{sub}</span>}
    </button>
  )
}

function Issue({ label, value, sub, to, tone, zero }) {
  return (
    <button type="button" className={`ov-issue${zero ? ' is-zero' : tone ? ` t-${tone}` : ''}`} onClick={() => go(to)}>
      <span className="ov-issue-text"><span className="ov-issue-label">{label}</span>{sub && <span className="ov-sub">{sub}</span>}</span>
      <span className="ov-issue-value">{zero ? '✓' : value}</span>
    </button>
  )
}

// «نظرة سريعة»: the most important number from every tool; each card opens its page
export default function Overview({ profile }) {
  const o = useLoad(() => managerOverview(), [])
  const tasks = useLoad(() => teamTasks(1).catch(() => null), [])
  if (o.error) return <ErrorBox error={o.error} onRetry={o.reload} />
  if (!o.data) return <section className="card overview"><h2>نظرة سريعة</h2><p className="muted small">بجمع الأرقام…</p></section>
  const { sales, stock, restock, issues: s, movers } = o.data
  const t = tasks.data || []
  const open = t.filter(isOpen); const late = open.filter(isLate)
  const mine = open.filter((x) => x.to_user === profile.id); const review = t.filter((x) => x.status === 'review')
  return (
    <section className="card overview">
      <div className="ov-head"><h2>نظرة سريعة</h2><span className="muted small">مبيعات نون لحد {day(sales.day)}</span></div>

      <div className="ov-kpis">
        <Kpi label="مبيعات آخر يوم" value={<>{ltr(int.format(sales.units))}<small className="ov-cur">قطعة</small></>} sub={<Delta cur={sales.units} avg={sales.avg_units_7} />} to="profit/profit" />
        <Kpi label="إيراد آخر يوم" value={sar(sales.revenue)} sub={<Delta cur={sales.revenue} avg={sales.avg_revenue_7} />} to="profit/profit" />
        <Kpi label="المخزون في نون (بالتكلفة)" value={sar(stock.value)}
          sub={<span className="ov-delta">{count(stock.units)} قطعة{stock.no_cost ? ` · ${count(stock.no_cost)} SKU من غير تكلفة` : ''}</span>} to="noon-tools/stock" />
        <Kpi label="محتاج توريد" value={ltr(int.format(restock.out + restock.soon))} tone={restock.out ? 'warn' : ''}
          sub={<span className="ov-delta"><b className="bad-text">{count(restock.out)}</b> خلص · {count(restock.soon)} هيخلص</span>} to="noon-tools/restock" />
        <Kpi label="مهام متأخرة" value={tasks.data ? ltr(int.format(late.length)) : '…'} tone={late.length ? 'bad' : ''}
          sub={tasks.data && <span className="ov-delta">{count(open.length)} مفتوحة · {count(review.length)} للمراجعة · {count(mine.length)} عندك</span>} to="team/manage" />
      </div>

      <h3 className="ov-h">محتاج نظرة</h3>
      <div className="ov-issues">
        <Issue label="بيخسر بالسعر الحالي" value={count(s.losing)} sub={`${count(s.below_target)} أقل من الهدف`} to="catalog?below_target" tone="bad" zero={!s.losing} />
        <Issue label="مش Live وعليه مخزون" value={count(s.not_live)} to="catalog?noon_problem" tone="bad" zero={!s.not_live} />
        <Issue label="خسر الـ Buy Box" value={count(s.buy_box_lost)} sub="من اللي باعوا آخر 30 يوم" to="catalog?not_buy_box" tone="warn" zero={!s.buy_box_lost} />
        <Issue label="التكلفة زادت والسعر لأ" value={count(s.cost_up)} to="profit/costs" tone="warn" zero={!s.cost_up} />
        <Issue label="وقف بيع" value={count(s.stopped)} sub="آخر 30 يوم مقابل اللي قبلها" to="catalog?declining" zero={!s.stopped} />
        <Issue label="مخزون راكد للتصفية" value={sar(s.stagnant_value)} sub={`${count(s.stagnant)} منتج`} to="noon-tools/liquidation" zero={!s.stagnant} />
        <Issue label="الصلاحية" value={count(s.expired + s.expiring_30)} sub={s.expired + s.expiring_30 ? `${count(s.expired)} خلصت · ${count(s.expiring_30)} خلال 30 يوم` : 'مفيش تواريخ قريبة'}
          to="noon-tools/expiry" tone={s.expired ? 'bad' : 'warn'} zero={!(s.expired + s.expiring_30)} />
        <Issue label="من غير تكلفة" value={count(s.no_cost)} to="catalog?no_cost" zero={!s.no_cost} />
      </div>

      {(movers.up.length > 0 || movers.down.length > 0) && (
        <div className="ov-movers">
          {[['أكبر نمو', movers.up, 'up'], ['أكبر تراجع', movers.down, 'down']].map(([title, list, dir]) => (
            <div key={title} className="ov-mover-col">
              <h3 className="ov-h">{title} <span className="muted small">آخر 30 يوم مقابل اللي قبلها</span></h3>
              {list.length === 0 ? <p className="muted small">مفيش</p> : (
                <ol>
                  {list.map((m) => (
                    <li key={m.sku}>
                      <a href={`#/product/${encodeURIComponent(m.sku)}`} title={m.product_name || m.sku} dir="auto">{m.product_name || m.sku}</a>
                      <span className="ov-units">من {ltr(int.format(m.units_prev_30))} لـ <b>{ltr(int.format(m.units_30))}</b></span>
                      <span className={`ov-pill ${dir}`}>{ltr(`${m.growth_pct > 0 ? '+' : ''}${int.format(Math.round(m.growth_pct))}%`)}</span>
                    </li>
                  ))}
                </ol>
              )}
            </div>
          ))}
        </div>
      )}
    </section>
  )
}
