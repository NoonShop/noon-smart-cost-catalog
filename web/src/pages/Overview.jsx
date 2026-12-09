import { useState } from 'react'
import { managerOverview, teamTasks, teamItems, storeDaily, pinnedCosts } from '@api'
import { useLoad, ErrorBox, go } from '../ui.jsx'
import { count } from '../lib/format.js'
import { isLate, isOpen } from '../lib/team.js'
import './Overview.css'

const ltr = (v) => <bdi dir="ltr">{v}</bdi>
const int = new Intl.NumberFormat('en-US', { maximumFractionDigits: 0 })
const n0 = (v) => ltr(int.format(Math.round(Number(v || 0))))
const pctOf = (cur, base) => (base ? Math.round(((cur - base) / base) * 100) : null)
const longDay = (d) => (d ? new Date(`${d}T12:00:00Z`).toLocaleDateString('ar-EG-u-nu-latn', { weekday: 'long', day: 'numeric', month: 'long' }) : '')
const shortDay = (d) => (d ? new Date(`${d}T12:00:00Z`).toLocaleDateString('ar-EG-u-nu-latn', { day: 'numeric', month: 'short' }) : '')

function Change({ p, against }) {
  if (p === null || p === undefined) return null
  if (p === 0) return <span className="ov-change">{against ? `زي ${against}` : 'زيها'}</span>
  return <span className="ov-change"><span className={`ov-pill ${p > 0 ? 'up' : 'down'}`}>{p > 0 ? '▲' : '▼'} {ltr(`${Math.abs(p)}%`)}</span>{against && ` عن ${against}`}</span>
}

// the last 30 days of the store's revenue; the last day in yellow, the 7-day average as a line
function SalesBars({ days }) {
  const [hover, setHover] = useState(null)
  const last30 = days.slice(-30)
  if (last30.length < 2) return null
  const W = 600, H = 150, gap = 3
  const max = Math.max(1, ...last30.map((d) => d.revenue))
  const bw = W / last30.length
  const avg = last30.map((_, i) => {
    const all = days.slice(Math.max(0, days.length - 30 + i - 6), days.length - 30 + i + 1)
    return all.reduce((s, d) => s + d.revenue, 0) / all.length
  })
  const y = (v) => H - (v / max) * (H - 12)
  const line = avg.map((v, i) => `${i ? 'L' : 'M'}${(i + 0.5) * bw},${y(v)}`).join(' ')
  const h = hover !== null ? last30[hover] : null
  return (
    <div className="ov-chart">
      <svg viewBox={`0 0 ${W} ${H}`} role="img" aria-label="إيراد نون في آخر 30 يوم" onMouseLeave={() => setHover(null)}>
        {last30.map((d, i) => (
          <g key={d.day} onMouseEnter={() => setHover(i)}>
            <rect x={i * bw} y="0" width={bw} height={H} fill="transparent" />
            <rect x={i * bw + gap / 2} y={y(d.revenue)} width={bw - gap} height={Math.max(1, H - y(d.revenue))} rx="2"
              className={i === last30.length - 1 ? 'bar-last' : hover === i ? 'bar-on' : 'bar'} />
          </g>
        ))}
        <path d={line} className="avg-line" />
      </svg>
      <div className="ov-chart-foot">
        {h ? <span>{longDay(h.day)}: <b>{n0(h.revenue)}</b> ر.س · {n0(h.units)} قطعة</span>
          : <span><i className="key key-bar" /> الإيراد كل يوم <i className="key key-line" /> متوسط 7 أيام</span>}
        <span className="ov-axis">{shortDay(last30[0].day)} ← {shortDay(last30[last30.length - 1].day)}</span>
      </div>
    </div>
  )
}

function Decision({ tone, label, sub, value, to, money }) {
  return (
    <li>
      <button type="button" className={`ov-row t-${tone}`} onClick={() => go(to)}>
        <span className="ov-dot" aria-hidden="true" />
        <span className="ov-row-text"><span className="ov-row-label">{label}</span>{sub && <span className="ov-row-sub">{sub}</span>}</span>
        <span className="ov-row-value">{money ? <>{n0(value)}<small> ر.س</small></> : n0(value)}</span>
        <svg className="ov-chev" width="14" height="14" viewBox="0 0 24 24" aria-hidden="true"><path d="M15 6l-6 6 6 6" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" /></svg>
      </button>
    </li>
  )
}

function Fact({ label, value, sub, to, tone }) {
  return (
    <button type="button" className={`ov-fact${tone ? ` t-${tone}` : ''}`} onClick={() => go(to)}>
      <span className="ov-fact-label">{label}</span>
      <span className="ov-fact-value">{value}</span>
      {sub && <span className="ov-fact-sub">{sub}</span>}
    </button>
  )
}

// «نظرة سريعة»: yesterday on Noon, what needs a decision, stock, the team, and what moved — every line opens its page
export default function Overview({ profile }) {
  const o = useLoad(() => managerOverview(), [])
  const daily = useLoad(() => storeDaily(60).catch(() => []), [])
  const tasks = useLoad(() => teamTasks(1).catch(() => null), [])
  const items = useLoad(() => teamItems(1).catch(() => null), [])
  const pinned = useLoad(() => pinnedCosts().catch(() => null), [])
  if (o.error) return <ErrorBox error={o.error} onRetry={o.reload} />
  if (!o.data) return <section className="ov-hero ov-loading" aria-busy="true"><p>بجمع أرقام النهارده…</p></section>
  const { sales, stock, restock, issues: s, movers } = o.data
  const days = daily.data || []
  const prev30 = days.length >= 60 ? days.slice(0, 30).reduce((a, d) => a + d.revenue, 0) : null

  const t = tasks.data || []
  const openT = t.filter(isOpen)
  const w = items.data || []
  const openW = w.filter((i) => !['confirmed', 'closed'].includes(i.status))
  const lateT = openT.filter(isLate).length
  const review = t.filter((x) => x.status === 'review').length + w.filter((i) => i.status === 'review').length
  const queue = w.filter((i) => i.status === 'queue').length
  const mine = openT.filter((x) => x.to_user === profile.id).length + w.filter((i) => i.assignee === profile.id && ['todo', 'doing', 'hold'].includes(i.status)).length
  const pins = pinned.data || []
  const pinsOff = pins.filter((x) => x.diff_pct !== null && x.diff_pct !== undefined && Math.abs(Number(x.diff_pct)) >= 5).length

  const all = [
    { tone: 'bad', label: 'بيخسر بالسعر الحالي', sub: `${count(s.below_target)} كمان أقل من الهدف`, value: s.losing, to: 'catalog?below_target' },
    { tone: 'bad', label: 'مش Live وعليه مخزون', sub: 'مخزون واقف مش بيتباع', value: s.not_live, to: 'catalog?noon_problem' },
    { tone: s.expired ? 'bad' : 'warn', label: 'الصلاحية', sub: `${count(s.expired)} خلصت · ${count(s.expiring_30)} خلال 30 يوم`, value: s.expired + s.expiring_30, to: 'noon-tools/expiry' },
    { tone: 'warn', label: 'خسر الـ Buy Box', sub: 'من اللي باعوا آخر 30 يوم', value: s.buy_box_lost, to: 'catalog?not_buy_box' },
    { tone: 'warn', label: 'التكلفة زادت والسعر لأ', sub: 'آخر طلب شراء أغلى', value: s.cost_up, to: 'profit/costs' },
    { tone: 'warn', label: 'مخزون راكد للتصفية', sub: `${count(s.stagnant)} منتج`, value: s.stagnant_value, money: true, to: 'noon-tools/liquidation', zero: !s.stagnant },
    { tone: 'info', label: 'وقف بيع', sub: 'باع الشهر اللي فات ومابعش الشهر ده', value: s.stopped, to: 'catalog?declining' },
    { tone: 'info', label: 'من غير تكلفة', sub: 'الربح عليه مش معروف', value: s.no_cost, to: 'catalog?no_cost' },
    ...(pinned.data ? [{ tone: pinsOff ? 'warn' : 'info', label: 'تكلفة مثبتة يدوي', sub: pinsOff ? `${count(pinsOff)} مختلفين عن Odoo بـ 5% أو أكتر` : 'Odoo مش بيغيّرها', value: pins.length, to: 'review?pinned' }] : []),
  ]
  const rank = { bad: 0, warn: 1, info: 2 }
  const open = all.filter((x) => !(x.zero ?? !x.value)).sort((a, b) => rank[a.tone] - rank[b.tone])
  const clear = all.filter((x) => x.zero ?? !x.value)

  return (
    <div className="overview">
      <section className="ov-hero" aria-label="مبيعات نون">
        <div className="ov-hero-figures">
          <p className="ov-when">{longDay(sales.day)} <span>آخر يوم وصل من نون</span></p>
          <p className="ov-big">{n0(sales.revenue)}<small>ر.س</small></p>
          <p className="ov-under">
            <b>{n0(sales.units)}</b> قطعة
            <Change p={pctOf(sales.revenue, sales.avg_revenue_7)} against="متوسط الأسبوع" />
          </p>
          <dl className="ov-month">
            <div><dt>آخر 30 يوم</dt><dd>{n0(sales.revenue_30)} <small>ر.س</small></dd></div>
            <div><dt>قطع</dt><dd>{n0(sales.units_30)}</dd></div>
            {prev30 !== null && <div><dt>عن الـ 30 اللي قبلها</dt><dd><Change p={pctOf(sales.revenue_30, prev30)} against="" /></dd></div>}
          </dl>
        </div>
        <SalesBars days={days} />
      </section>

      <div className="ov-strip" aria-label="المخزون والفريق">
        <Fact label="المخزون في نون بالتكلفة" value={<>{n0(stock.value)}<small> ر.س</small></>} sub={`${count(stock.units)} قطعة${stock.no_cost ? ` · ${count(stock.no_cost)} من غير تكلفة` : ''}`} to="noon-tools/stock" />
        <Fact label="محتاج توريد" value={n0(restock.out + restock.soon)} tone={restock.out ? 'bad' : ''} sub={<><b>{count(restock.out)}</b> خلص · {count(restock.soon)} هيخلص</>} to="noon-tools/restock" />
        <Fact label="مهام متأخرة" value={tasks.data ? n0(lateT) : '…'} tone={lateT ? 'bad' : ''} sub={`مفتوح ${count(openT.length + openW.length)} · عندك ${count(mine)}`} to="team/monitor" />
        <Fact label="للمراجعة" value={n0(review)} tone={review ? 'warn' : ''} sub="مهام وبنود مستنية اعتماد" to="team/distribute" />
        <Fact label="في الطابور" value={n0(queue)} sub="بنود من غير توزيع" to="team/distribute" />
      </div>

      <section className="ov-panel ov-decisions" aria-labelledby="ov-dec">
        <div className="ov-panel-head"><h2 id="ov-dec">محتاج قرار</h2><span>{open.length ? `${open.length} حاجة` : 'كله تمام'}</span></div>
        <div className="ov-cols">
          {[['bad', 'عاجل'], ['warn', 'انتبه'], ['info', 'متابعة']].map(([tone, title]) => {
            const list = open.filter((x) => x.tone === tone)
            const done = tone === 'info' ? clear : []
            return (
              <div key={tone} className={`ov-col c-${tone}`}>
                <h3 className="ov-col-head"><span className="ov-dot" aria-hidden="true" />{title}<span className="ov-col-n">{list.length || ''}</span></h3>
                {list.length === 0 ? <p className="ov-col-empty"><span className="ov-ok">✓</span> مفيش حاجة هنا</p>
                  : <ul className="ov-rows">{list.map((x) => <Decision key={x.label} {...x} />)}</ul>}
                {done.length > 0 && (
                  <p className="ov-clear"><span className="ov-ok">✓</span> مفيش: {done.map((x, i) => <span key={x.label}>{i ? '، ' : ''}<button type="button" className="btn-link" onClick={() => go(x.to)}>{x.label}</button></span>)}</p>
                )}
              </div>
            )
          })}
        </div>
      </section>

      {(movers.up.length > 0 || movers.down.length > 0) && (
        <section className="ov-panel ov-movers" aria-label="أكبر نمو وتراجع">
          {[['أكبر نمو', movers.up, 'up'], ['أكبر تراجع', movers.down, 'down']].map(([title, list, dir]) => (
            <div key={title} className="ov-mover-col">
              <div className="ov-panel-head"><h2>{title}</h2><span>آخر 30 يوم مقابل اللي قبلها</span></div>
              {list.length === 0 ? <p className="ov-muted">مفيش</p> : (
                <ol>
                  {list.map((m) => {
                    const top = Math.max(m.units_30, m.units_prev_30, 1)
                    return (
                      <li key={m.sku}>
                        <a href={`#/product/${encodeURIComponent(m.sku)}`} title={m.product_name || m.sku} dir="auto">{m.product_name || m.sku}</a>
                        <span className="ov-spark" aria-hidden="true"><i style={{ width: `${(m.units_prev_30 / top) * 100}%` }} /><i className={dir} style={{ width: `${(m.units_30 / top) * 100}%` }} /></span>
                        <span className="ov-units">{n0(m.units_prev_30)} ← <b>{n0(m.units_30)}</b></span>
                        <span className={`ov-pill ${dir}`}>{ltr(`${m.growth_pct > 0 ? '+' : ''}${int.format(Math.round(m.growth_pct))}%`)}</span>
                      </li>
                    )
                  })}
                </ol>
              )}
            </div>
          ))}
        </section>
      )}
    </div>
  )
}
