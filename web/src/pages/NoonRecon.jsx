// «مطابقة نون» (0143): our stock and our money at Noon, matched by month from 1 January 2027 (admins).
import { useMemo, useState } from 'react'
import { noonRecon, noonReconItems } from '@api'
import { useLoad, Loading, ErrorBox } from '../ui.jsx'
import './AllAccounts.css'
import './AccountKpis.css'
import './NoonRecon.css'

const START = '2027-01'
const PAGE = 50
const int = new Intl.NumberFormat('en-US', { maximumFractionDigits: 0 })
const dec = new Intl.NumberFormat('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })
const n0 = (v) => (v === null || v === undefined ? '—' : int.format(Number(v)))
const sar = (v) => (v === null || v === undefined ? '—' : dec.format(Number(v)))
const signed = (v, f = n0) => <bdi dir="ltr">{Number(v) > 0 ? '+' : ''}{f(v)}</bdi>
const thisMonth = () => {
  const m = new Date().toISOString().slice(0, 7)
  return m < START ? START : m
}

export default function NoonRecon() {
  const [month, setMonth] = useState(thisMonth())
  const [tab, setTab] = useState('stock')
  const { data: r, error, loading, reload } = useLoad(() => noonRecon(`${month}-01`), [month])
  return (
    <>
      <header className="page-head akpi-head">
        <div>
          <h1>مطابقة نون</h1>
          <p className="muted">مخزونك وفلوسك عند نون. القطعة بتتحسب مباعة يوم ما تخرج من مخزن نون.</p>
        </div>
        <div className="akpi-controls">
          <label className="akpi-month">الشهر
            <input type="month" value={month} min={START} max={thisMonth()}
                   onChange={(e) => e.target.value >= START && setMonth(e.target.value)} />
          </label>
          <div className="chips" role="group" aria-label="العرض">
            {[['stock', 'المخزون'], ['money', 'الفلوس']].map(([k, label]) => (
              <button key={k} type="button" className={`chip${tab === k ? ' active' : ''}`} aria-pressed={tab === k} onClick={() => setTab(k)}>{label}</button>
            ))}
          </div>
        </div>
      </header>
      {loading ? <Loading /> : error ? <ErrorBox error={error} onRetry={reload} /> : (
        <div className="akpi recon">
          <Summary r={r} />
          {tab === 'stock' ? <Stock r={r} month={month} /> : <Money r={r} />}
        </div>
      )}
    </>
  )
}

function Stat({ label, value, unit, hint, bad }) {
  return (
    <div className="stat">
      <div className="stat-label">{label}</div>
      <div className={`stat-value${bad ? ' recon-bad' : ''}`}>{value}{value !== '—' && <small> {unit}</small>}</div>
      <div className="akpi-hint">{hint}</div>
    </div>
  )
}

// where every piece and every riyal is, at the end of the period
function Summary({ r }) {
  const u = r.uninvoiced?.closing
  const m = r.money
  return (
    <section className="akpi-group" aria-label="الوضع">
      <p className="muted small">المخزون لحد آخر يوم {r.to || '—'} · المالية لحد {m?.last_day || '—'}</p>
      <div className="stats">
        <Stat label="مخزونك عند نون" value={n0(r.stock?.actual)} unit="قطعة"
              hint={r.stock ? `المفروض ${n0(r.stock.expected)}، الفرق ${n0(Math.abs(r.stock.diff))} قطعة ${r.stock.diff < 0 ? 'ناقصة' : 'زيادة'}` : 'لسه مفيش رصيد للشهر ده'} />
        <Stat label="مباع ولسه ما اتفوترش" value={n0(u?.units)} unit="قطعة"
              hint={u ? `بحوالي ${n0(u.value)} ر.س بعد خصومات نون (تقدير من متوسط كل منتج${u.no_estimate ? `، و${n0(u.no_estimate)} قطعة من غير تقدير` : ''})` : ''} />
        <Stat label="اتفوتر ولسه ما اتحوّلش" value={sar(m?.last_day ? m.unpaid_closing : null)} unit="ر.س" hint="كشوفات نزلت ونون لسه ما حوّلتهاش للبنك" />
        <Stat label="اتحوّل للبنك في الشهر" value={sar(m?.last_day ? m.paid : null)} unit="ر.س" hint="مجموع تحويلات نون البنكية" />
      </div>
      {u?.late > 0 && <p className="recon-alert" role="status">{n0(u.late)} قطعة اتسلّمت للعملاء من أكتر من 14 يوم ولسه ما نزلتش في أي كشف.</p>}
    </section>
  )
}

const MOVES = [
  ['opening', 'رصيد أول المدة'],
  ['inbound', 'نون استلمته منك'],
  ['outbound', 'خرج للعملاء (مباع)'],
  ['customer_return', 'رجع من العملاء'],
  ['vendor_return', 'رجعلك من نون'],
  ['liquidation', 'تصفية وإعدام'],
  ['transfer', 'في الطريق بين مخازن نون'],
  ['lost', 'نون سجلته مفقود'],
  ['found', 'نون لقيته'],
  ['other', 'تالف وحركات تانية'],
]

function Stock({ r, month }) {
  if (!r.stock) return <p className="muted">لسه مفيش رصيد من نون للشهر ده. بينزل مع مزامنة كل ليلة.</p>
  const s = r.stock
  const u = r.uninvoiced
  return (
    <>
      <div className="recon-cols">
        <section className="akpi-group" aria-label="حركة المخزون">
          <h2>حركة المخزون من {r.from} لـ {r.to}</h2>
          <table className="allac recon-moves">
            <tbody>
              {MOVES.filter(([k]) => k === 'opening' || Number(s[k]) !== 0).map(([k, label]) => (
                <tr key={k}><th scope="row">{label}</th><td>{k === 'opening' ? n0(s[k]) : signed(s[k])}</td></tr>
              ))}
              <tr className="recon-sum"><th scope="row">المفروض يكون عندهم</th><td>{n0(s.expected)}</td></tr>
              <tr className="recon-sum"><th scope="row">الموجود فعلًا في تقرير نون</th><td>{n0(s.actual)}</td></tr>
              <tr className={s.diff ? 'recon-bad' : ''}><th scope="row">الفرق</th><td>{signed(s.diff)}</td></tr>
            </tbody>
          </table>
        </section>
        <section className="akpi-group" aria-label="تفاصيل">
          <h2>تفاصيل</h2>
          <table className="allac recon-moves">
            <tbody>
              <tr><th scope="row">أصناف مطابقة بالظبط</th><td>{n0(s.matched)} من {n0(s.items)}</td></tr>
              <tr><th scope="row">قطع ناقصة في أصناف</th><td>{n0(s.short)}</td></tr>
              <tr><th scope="row">قطع زيادة في أصناف</th><td>{n0(s.over)}</td></tr>
              {r.shipped !== null && r.shipped !== undefined && <tr><th scope="row">اتنقل لنون في Odoo (صافي)</th><td>{n0(r.shipped)}</td></tr>}
              <tr><th scope="row">غير مفوتر أول المدة</th><td>{n0(u.opening.units)}</td></tr>
              <tr><th scope="row">غير مفوتر آخر المدة</th><td>{n0(u.closing.units)}</td></tr>
              <tr><th scope="row">منهم اتسلّم للعميل</th><td>{n0(u.closing.delivered)}</td></tr>
              <tr><th scope="row">منهم لسه في الطريق للعميل</th><td>{n0(u.closing.on_way)}</td></tr>
              <tr><th scope="row">ما اتسلّمش وراجع لنون (مش محسوب مباع)</th><td>{n0(u.closing.returning)}</td></tr>
            </tbody>
          </table>
          <p className="muted small">فروق بسيطة في الصنف عادية: نون بتصوّر الرصيد في ساعة مختلفة عن تسجيل الحركة. الفرق اللي بيفضل أو بيكبر هو اللي يستاهل مطالبة.</p>
        </section>
      </div>
      <Items month={month} />
    </>
  )
}

const FILTERS = [
  ['diff', 'فيها فرق', (i) => i.diff !== 0],
  ['short', 'ناقصة', (i) => i.diff < 0],
  ['uninvoiced', 'غير مفوتر', (i) => i.uninvoiced > 0],
  ['all', 'كل المنتجات', () => true],
]

function Items({ month }) {
  const { data, error, loading, reload } = useLoad(() => noonReconItems(`${month}-01`), [month])
  const [filter, setFilter] = useState('diff')
  const [q, setQ] = useState('')
  const [shown, setShown] = useState(PAGE)
  const rows = useMemo(() => {
    const t = q.trim().toLowerCase()
    const keep = FILTERS.find(([k]) => k === filter)[2]
    return (data || []).filter((i) => keep(i) && (!t || [i.title, i.sku, i.barcode].some((v) => String(v || '').toLowerCase().includes(t))))
  }, [data, filter, q])
  if (loading) return <Loading />
  if (error) return <ErrorBox error={error} onRetry={reload} />
  return (
    <section className="akpi-group" aria-label="المنتجات">
      <h2>منتج منتج</h2>
      <div className="recon-tools">
        <div className="chips" role="group" aria-label="فلتر المنتجات">
          {FILTERS.map(([k, label, keep]) => (
            <button key={k} type="button" className={`chip${filter === k ? ' active' : ''}`} aria-pressed={filter === k}
                    onClick={() => { setFilter(k); setShown(PAGE) }}>{label} ({n0(data.filter(keep).length)})</button>
          ))}
        </div>
        <input type="search" value={q} onChange={(e) => { setQ(e.target.value); setShown(PAGE) }} placeholder="اسم أو SKU أو باركود" aria-label="بحث في المنتجات" />
      </div>
      {rows.length === 0 ? <p className="muted">مفيش منتجات هنا.</p> : (
        <div className="allac-wrap">
          <table className="allac recon-items">
            <thead>
              <tr>
                <th scope="col">المنتج</th><th scope="col">أول المدة</th><th scope="col">استلموا</th><th scope="col">مباع</th><th scope="col">مرتجع عملاء</th>
                <th scope="col">حركات تانية</th><th scope="col">المفروض</th><th scope="col">الموجود</th><th scope="col">الفرق</th><th scope="col">غير مفوتر</th>
              </tr>
            </thead>
            <tbody>
              {rows.slice(0, shown).map((i) => (
                <tr key={i.barcode}>
                  <th scope="row">
                    {i.in_catalog ? <a href={`#/product/${encodeURIComponent(i.sku)}`}>{i.title || i.sku}</a> : (i.title || i.sku)}
                    <div className="muted small"><bdi dir="ltr">{i.barcode}</bdi></div>
                  </th>
                  <td>{n0(i.opening)}</td><td>{n0(i.inbound)}</td><td>{n0(-i.outbound)}</td><td>{n0(i.customer_return)}</td>
                  <td>{signed(i.vendor_return + i.liquidation + i.transfer + i.lost + i.found + i.other)}</td>
                  <td>{n0(i.expected)}</td><td>{n0(i.actual)}</td>
                  <td className={i.diff < 0 ? 'recon-bad' : ''}>{i.diff ? signed(i.diff) : '✓'}</td>
                  <td>{i.uninvoiced ? n0(i.uninvoiced) : ''}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      {rows.length > shown && <button type="button" className="btn" onClick={() => setShown(shown + PAGE)}>عرض المزيد ({n0(rows.length - shown)})</button>}
    </section>
  )
}

const FEES = [
  ['net_proceeds', 'قيمة المبيعات بعد المرتجعات'],
  ['referral_fee', 'عمولة نون'],
  ['fulfillment_fee', 'الشحن والتجهيز'],
  ['shipping_credits', 'رصيد شحن'],
  ['other_order_fees', 'رسوم طلبات تانية'],
  ['order_subsidies', 'دعم من نون على الطلبات'],
  ['non_order_fees', 'إعلانات ورسوم عامة'],
  ['non_order_subsidies', 'دعم من نون على الإعلانات والرسوم'],
  ['balance_transfers', 'تحويلات رصيد بين عقودك'],
  ['others', 'بنود تانية'],
]

function Money({ r }) {
  const m = r.money
  if (!m?.last_day) return <p className="muted">لسه مفيش كشوفات من نون. بتنزل مع مزامنة كل ليلة.</p>
  const gap = Number(m.unpaid_opening) + Number(m.statements) - Number(m.paid) - Number(m.unpaid_closing)
  return (
    <div className="recon-cols">
      <section className="akpi-group" aria-label="رصيدك عند نون">
        <h2>رصيدك عند نون</h2>
        <table className="allac recon-moves">
          <tbody>
            <tr><th scope="row">مفوتر وما اتحوّلش أول الشهر</th><td>{sar(m.unpaid_opening)}</td></tr>
            <tr><th scope="row">كشوفات الشهر</th><td>{signed(m.statements, sar)}</td></tr>
            <tr><th scope="row">اتحوّل للبنك</th><td>{signed(-m.paid, sar)}</td></tr>
            {Math.abs(gap) >= 0.01 && <tr><th scope="row">فروق بين الكشف والتحويل</th><td>{signed(-gap, sar)}</td></tr>}
            <tr className="recon-sum"><th scope="row">لسه ما اتحوّلش</th><td>{sar(m.unpaid_closing)}</td></tr>
          </tbody>
        </table>
        <h2>كشوفات الشهر بالتفصيل</h2>
        <table className="allac recon-moves">
          <tbody>
            {FEES.filter(([k]) => Number(m[k]) !== 0).map(([k, label]) => <tr key={k}><th scope="row">{label}</th><td>{signed(m[k], sar)}</td></tr>)}
            <tr className="recon-sum"><th scope="row">صافي الكشوفات</th><td>{signed(m.statements, sar)}</td></tr>
          </tbody>
        </table>
      </section>
      <section className="akpi-group" aria-label="الكشوفات والتحويلات">
        <h2>الكشوفات والتحويلات</h2>
        {r.statements.length === 0 ? <p className="muted">مفيش كشوفات في الشهر ده لسه.</p> : (
          <div className="allac-wrap">
            <table className="allac recon-statements">
              <thead><tr><th scope="col">اليوم</th><th scope="col">النوع</th><th scope="col">المبلغ (ر.س)</th><th scope="col" className="recon-state">الحالة</th></tr></thead>
              <tbody>
                {r.statements.map((s) => (
                  <tr key={`${s.kind}${s.day}`} className={s.kind === 'payment' ? 'recon-pay' : ''}>
                    <th scope="row">{s.day}</th>
                    <td>{{ payment: 'تحويل بنكي', balance: 'تحويل رصيد بين عقودك' }[s.kind] || 'كشف حساب'}</td>
                    <td>{sar(s.amount)}</td>
                    <td><StatementState s={s} /></td>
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

const Day = ({ d }) => <bdi dir="ltr" className="recon-day">{d}</bdi>

function StatementState({ s }) {
  if (s.kind !== 'payment') return s.state === 'open' ? <span className="recon-open">لسه ما اتحوّلش</span> : <>اتحوّل{s.paid_on && <> يوم <Day d={s.paid_on} /></>}</>
  if (s.state === 'unmatched') return <span className="recon-bad">مش مطابق لأي كشف — راجعه مع نون</span>
  if (s.state === 'before') return 'عن كشوفات أقدم'
  return <>عن {s.covers_from === s.covers_to ? <>كشف <Day d={s.covers_from} /></> : <>كشوفات <Day d={s.covers_from} /> لـ <Day d={s.covers_to} /></>}{Math.abs(s.diff) >= 0.01 && <> · فرق {signed(s.diff, sar)}</>}</>
}
