import { useMemo, useState } from 'react'
import {
  restockList, noonInventory, noonShortage, adCandidates, noonToolSettings, setNoonToolSettings, managerOverview,
} from '@api'
import { plain, count, pct, day, money, BUY_BOX } from '../lib/format.js'
import { download, n, t, d } from '../lib/exporter.js'
import { useLoad, Loading, ErrorBox, Empty, Stat, go, can } from '../ui.jsx'
import { useSendToTeam } from './SendToTeam.jsx'
import { Liquidation, NewProducts, Expiry } from './StockTools.jsx'
import './NoonTools.css'
import NoonProblems from './NoonProblems.jsx'
import { useKept } from '../lib/kept.js'
import { useBarcodeSkus, matches } from '../lib/codeSearch.js'

const TABS = [
  ['overview', 'نظرة عامة'],
  ['restock', 'التوريد', (o) => o.restock.out + o.restock.soon],
  ['stock', 'المخزون في نون'],
  ['shortage', 'العجز'],
  ['ads', 'طلب إعلانات'],
  ['liquidation', 'التصفية', (o) => o.issues.stagnant],
  ['new', 'منتجات جديدة واقفة'],
  ['expiry', 'الصلاحية', (o) => o.issues.expired + o.issues.expiring_30],
  ['problems', 'مشاكل نون'],
]

/** Tools for the Noon team: restock list, Noon stock value, shortage, ads list (database 0039–0041). */
export default function NoonTools({ tab = 'overview', profile }) {
  const active = TABS.some(([k]) => k === tab) ? tab : 'overview'
  const settings = useLoad(() => noonToolSettings(), [])
  const ov = useLoad(() => managerOverview(), [])     // the tab counts + the overview's numbers (kept fresh by the daily refresh)
  const ex = useExport()
  return (
    <>
      <header className="page-head st-head">
        <div>
          <h1>قرارات المخزون</h1>
          <span className="muted">مخزون نون بالتكلفة{ov.data?.stock?.day ? ` · قراءة ${day(ov.data.stock.day)}` : ''} — من بيانات نون اليومية وOdoo (قراءة بس)</span>
        </div>
        {active === 'overview' && <StockExcel ex={ex} />}
      </header>
      <div className="st-tabs" role="tablist">
        {TABS.map(([k, label, cnt]) => {
          const v = cnt && ov.data ? cnt(ov.data) : null
          return (
            <button key={k} role="tab" aria-selected={active === k} className={active === k ? 'on' : ''}
              onClick={() => go(`noon-tools/${k}`)}>{label}{v > 0 && <em>{count(v)}</em>}</button>
          )
        })}
      </div>
      <ErrorBox error={ex.error} />
      {active === 'overview' && <Overview ov={ov} />}
      {active === 'problems' && <NoonProblems />}
      {active === 'restock' && <Restock profile={profile} settings={settings} />}
      {active === 'stock' && <Stock />}
      {active === 'shortage' && <Shortage profile={profile} settings={settings} />}
      {active === 'ads' && <Ads />}
      {active === 'liquidation' && <Liquidation profile={profile} />}
      {active === 'new' && <NewProducts profile={profile} />}
      {active === 'expiry' && <Expiry profile={profile} />}
    </>
  )
}

// ---------------------------------------------------------------- 0. overview (redesign A)
function StockExcel({ ex }) {
  const run = async () => {
    const j = await noonInventory(90)
    ex.run('xlsx', { fileName: 'noon-stock-overview', title: 'المخزون في مستودعات نون', filters: [['آخر يوم', day(j.day)]],
      rows: j.categories, columns: [['التصنيف', (r) => t(r.cat)], ['عدد المنتجات', (r) => n(r.skus)], ['القطع', (r) => n(r.units)], ['القيمة', (r) => n(r.value)], ['قطع بدون تكلفة', (r) => n(r.units_no_cost)]] })
  }
  return <button type="button" className="btn" disabled={!!ex.busy} onClick={run}>{ex.busy ? 'جاري التجهيز…' : 'Excel ⇩'}</button>
}

const SPANS = [[30, '30'], [90, '90 يوم'], [365, 'سنة']]
function Overview({ ov }) {
  const [days, setDays] = useKept('Overview.days', 90)
  const inv = useLoad(() => noonInventory(days), [days])
  const o = ov.data
  const j = inv.data
  if (ov.error) return <ErrorBox error={ov.error} onRetry={ov.reload} />
  if (!o) return <Loading />
  const cats = (j?.categories || []).filter((c) => c.value !== null).slice(0, 6)
  const maxCat = Math.max(1, ...cats.map((c) => Number(c.value) || 0))
  return (
    <div className="st-ov">
      <div className="st-kpis">
        <a className="st-kpi dark" href="#/noon-tools/stock">
          <small>قيمة المخزون</small><b>{count(Math.round(o.stock.value))}</b><span>ر.س · {count(o.stock.units)} قطعة</span>
        </a>
        <a className="st-kpi" href="#/noon-tools/restock">
          <small>محتاج توريد</small><b className={o.restock.out ? 'bad-text' : ''}>{count(o.restock.out + o.restock.soon)}</b>
          <span>{count(o.restock.out)} خلص · {count(o.restock.soon)} هيخلص</span>
        </a>
        <a className="st-kpi" href="#/noon-tools/liquidation">
          <small>راكد للتصفية</small><b className={o.issues.stagnant ? 'warn-text' : ''}>{count(Math.round(o.issues.stagnant_value || 0))}</b>
          <span>ر.س في {count(o.issues.stagnant)} منتج</span>
        </a>
        <div className="st-kpi">
          <small>بدون تكلفة</small><b>{j?.summary ? count(j.summary.units_no_cost) : '…'}</b>
          <span>قطعة{j?.summary ? ` في ${count(j.summary.skus_no_cost)} منتج` : ''}</span>
        </div>
      </div>
      <div className="st-grid">
        <section className="card st-card">
          <div className="st-card-head">
            <h2>قيمة المخزون</h2>
            <div className="st-seg" role="group" aria-label="الفترة">
              {SPANS.map(([v, l]) => <button key={v} type="button" className={days === v ? 'on' : ''} aria-pressed={days === v} onClick={() => setDays(v)}>{l}</button>)}
            </div>
          </div>
          {inv.error && <ErrorBox error={inv.error} onRetry={inv.reload} />}
          {!j && !inv.error && <Loading />}
          {j && <AreaChart points={(j.daily || []).map((r) => ({ x: r.day, y: Number(r.value), units: Number(r.units) }))} dim={inv.loading} />}
        </section>
        <section className="card st-card">
          <div className="st-card-head"><h2>حسب التصنيف</h2><a className="small" href="#/noon-tools/stock">التفاصيل</a></div>
          {!j && <Loading />}
          {j && !cats.length && <Empty>مافيش تصنيفات.</Empty>}
          {cats.map((c) => (
            <div key={c.cat} className="st-cat">
              <div className="st-cat-line"><span>{c.cat}</span><b>{count(Math.round(c.value))}</b></div>
              <div className="st-cat-bar"><i style={{ width: `${(Number(c.value) / maxCat) * 100}%` }} /></div>
            </div>
          ))}
        </section>
      </div>
    </div>
  )
}

/** Area chart (value per day) with a hover readout. */
function AreaChart({ points, dim }) {
  const [hover, setHover] = useState(null)
  if (points.length < 2) return <Empty>تاريخ المخزون لسه قصير — بيزيد كل يوم مع المزامنة.</Empty>
  const W = 640; const H = 200
  const ys = points.map((p) => p.y)
  let lo = Math.min(...ys); let hi = Math.max(...ys)
  const pad = (hi - lo) * 0.2 || hi * 0.05 || 1
  lo = Math.max(0, lo - pad); hi += pad
  const x = (i) => (i * W) / (points.length - 1)              // oldest on the left, today on the right — like the dashboard
  const y = (v) => 8 + (1 - (v - lo) / (hi - lo)) * (H - 16)
  const line = points.map((p, i) => `${i ? 'L' : 'M'}${x(i).toFixed(1)},${y(p.y).toFixed(1)}`).join(' ')
  const area = `${line} L${x(points.length - 1).toFixed(1)},${H} L${x(0).toFixed(1)},${H} Z`
  const h = points[hover ?? points.length - 1]
  const onMove = (e) => {
    const r = e.currentTarget.getBoundingClientRect()
    const i = Math.round(((e.clientX - r.left) / r.width) * (points.length - 1))
    setHover(Math.max(0, Math.min(points.length - 1, i)))
  }
  return (
    <div className={dim ? 'st-area dim' : 'st-area'}>
      <p className="st-readout"><span className="muted">{day(h.x)}</span> <b>{count(Math.round(h.y))}</b> ر.س · {count(h.units)} قطعة</p>
      <svg viewBox={`0 0 ${W} ${H}`} preserveAspectRatio="none" role="img" aria-label="قيمة المخزون يوم بيوم" onMouseMove={onMove} onMouseLeave={() => setHover(null)}>
        <path d={area} className="st-area-fill" />
        <path d={line} className="st-area-line" vectorEffect="non-scaling-stroke" />
        {hover !== null && <line x1={x(hover)} x2={x(hover)} y1="0" y2={H} className="st-area-cross" vectorEffect="non-scaling-stroke" />}
      </svg>
      <div className="st-axis" dir="ltr"><span>{day(points[0].x)}</span><span>{day(points[points.length - 1].x)}</span></div>
    </div>
  )
}

// ---------------------------------------------------------------- shared bits
function ExportButtons({ onExport, busy }) {
  return (
    <div className="export-btns">
      <button type="button" className="btn btn-sm" disabled={!!busy} onClick={() => onExport('xlsx')}>{busy === 'xlsx' ? 'جاري التجهيز…' : '⇩ Excel'}</button>
      <button type="button" className="btn btn-sm" disabled={!!busy} onClick={() => onExport('csv')}>{busy === 'csv' ? 'جاري التجهيز…' : '⇩ CSV'}</button>
    </div>
  )
}

function useExport() {
  const [busy, setBusy] = useState('')
  const [error, setError] = useState(null)
  const run = async (format, opts) => {
    setBusy(format); setError(null)
    try { await download(format, opts) } catch (e) { setError(e) } finally { setBusy('') }
  }
  return { busy, error, run }
}

/** Number fields of one settings group, editable by the manager. */
function SettingsEditor({ group, fields, settings, profile, children }) {
  const [open, setOpen] = useState(false)
  const [form, setForm] = useState({})
  const [error, setError] = useState(null)
  const [saving, setSaving] = useState(false)
  const cur = settings.data?.[group] || {}
  const isAdmin = profile?.role === 'admin'
  async function save(e) {
    e.preventDefault(); setSaving(true); setError(null)
    try {
      const value = Object.fromEntries(fields.map(([k]) => [k, Number(form[k] ?? cur[k])]))
      await setNoonToolSettings(group, value)
      await settings.reload(); setOpen(false)
    } catch (err) { setError(err) } finally { setSaving(false) }
  }
  return (
    <div className="tool-settings small">
      <div className="tool-settings-line">
        <span>{children(cur)}</span>
        {isAdmin && !open && <button type="button" className="btn btn-sm btn-ghost" onClick={() => { setForm(cur); setOpen(true) }}>تعديل</button>}
      </div>
      {open && (
        <form className="tool-settings-form" onSubmit={save}>
          {fields.map(([k, label]) => (
            <label key={k} className="field">{label}
              <input type="number" min="0" value={form[k] ?? ''} onChange={(e) => setForm({ ...form, [k]: e.target.value })} />
            </label>
          ))}
          <button className="btn btn-sm btn-primary" disabled={saving}>{saving ? '…' : 'حفظ'}</button>
          <button type="button" className="btn btn-sm btn-ghost" onClick={() => setOpen(false)}>إلغاء</button>
          <ErrorBox error={error} />
        </form>
      )}
    </div>
  )
}

const rowLink = (sku) => ({
  'data-sku': sku,
  onClick: () => go(`product/${encodeURIComponent(sku)}`), tabIndex: 0,
  onKeyDown: (e) => e.key === 'Enter' && go(`product/${encodeURIComponent(sku)}`),
})
const sum = (rows, f) => rows.reduce((a, r) => a + (Number(f(r)) || 0), 0)
// numbers with a minus sign or a range keep their left-to-right order inside Arabic text
const ltr = (v) => <bdi dir="ltr">{v}</bdi>

// ---------------------------------------------------------------- 1. restock
// The owner's rule (0125): the speed comes from the latest 30-day blocks the product was in stock every day;
// everything in pieces; the showroom keeps 60 days of its own sales and gives only what is above that.
const STEP_LABEL = {
  1: 'آخر 30 يوم (كان موجود كل يوم) × 60',
  2: 'شهرين ورا بعض كان موجود فيهم × 60',
  3: '3 شهور ورا بعض في آخر 6 شهور × 60',
  4: '3 شهور ورا بعض أقدم من 6 شهور × 30',
}
const restockFilters = (low) => [
  ['all', 'الكل'], ['out', 'خلص مخزونها'], ['soon', `هتخلص خلال ${low ?? '…'} يوم`],
  ['transfer', 'تتحوّل من صالة العرض'], ['buy', 'محتاجة شراء'], ['po', 'عليها طلب شراء مفتوح'], ['no_data', 'مفيش بيانات كفاية'],
]
const dm = (v) => (v ? `${v.slice(8, 10)}/${v.slice(5, 7)}` : '')

function Restock({ profile, settings }) {
  const [all, setAll] = useState(false)
  const [filter, setFilter] = useKept('Restock.filter', 'all')
  const [q, setQ] = useKept('Restock.q', '')
  const [sort, setSort] = useKept('Restock.sort', 'value')
  const codes = useBarcodeSkus(q)
  const list = useLoad(() => restockList(all), [all, settings.data])
  const ex = useExport()
  const [picked, setPicked] = useState(new Set())
  const canSend = can(profile, 'team_send')
  const st = settings.data?.restock
  const FILTERS = restockFilters(st?.low_days)

  const rows = useMemo(() => {
    let r = list.data || []
    if (filter === 'out') r = r.filter((x) => x.status === 'out')
    if (filter === 'soon') r = r.filter((x) => x.status === 'soon')
    if (filter === 'transfer') r = r.filter((x) => x.transfer_qty > 0)
    if (filter === 'buy') r = r.filter((x) => x.buy_qty > 0)
    if (filter === 'po') r = r.filter((x) => x.po_qty > 0)
    if (filter === 'no_data') r = r.filter((x) => x.status === 'no_data')
    const s = q.trim().toLowerCase()
    if (s) r = r.filter((x) => matches(s, codes, x.sku, x.product_name, x.barcode))
    const key = { value: (x) => -(Number(x.need_value) || 0), cover: (x) => Number(x.cover_days ?? 0), rate: (x) => -Number(x.daily_rate || 0) }[sort]
    return [...r].sort((a, b) => key(a) - key(b))
  }, [list.data, filter, q, sort, codes])

  const need = (list.data || []).filter((x) => ['out', 'soon'].includes(x.status) && (x.transfer_qty > 0 || x.buy_qty > 0))
  const pick = (id) => { const s = new Set(picked); if (s.has(id)) s.delete(id); else s.add(id); setPicked(s) }
  const shown = rows.filter((x) => x.transfer_qty > 0 || x.buy_qty > 0)
  const allShown = shown.length > 0 && shown.every((x) => picked.has(x.product_id))
  // the picked products become items in «التوريد والتخزين» (each is confirmed by itself once the goods reach the Noon store in Odoo)
  const team = useSendToTeam()
  function sendToStorage() {
    const chosen = (list.data || []).filter((x) => picked.has(x.product_id) && (x.transfer_qty > 0 || x.buy_qty > 0))
    team.open(chosen.map((x) => ({ product_id: x.product_id, sku: x.sku, target: { qty: String((x.transfer_qty || 0) + (x.buy_qty || 0)) },
      reason: [x.transfer_qty ? `يتحوّل ${x.transfer_qty} قطعة من صالة العرض` : '', x.buy_qty ? `يتشتري ${x.buy_qty} قطعة` : ''].filter(Boolean).join(' + ') })), 'restock')
  }

  function exportAs(format) {
    ex.run(format, {
      fileName: 'noon-restock', title: 'قايمة التوريد لنون', rows,
      filters: [['الفلتر', FILTERS.find(([k]) => k === filter)[1]], ['بحث', q || '—'],
        ['المطلوب', 'يكفي 60 يوم (30 لو السرعة من فترة أقدم من 6 شهور)'], ['صالة العرض', 'بنسيبلها اللي يكفيها 60 يوم'],
        ['البضاعة توصل مخزون نون خلال', st ? `${st.booking_days} يوم` : '—'], ['عدد المنتجات', rows.length]],
      columns: [
        ['SKU', (x) => t(x.sku)], ['المنتج', (x) => t(x.product_name)], ['الباركود', (x) => t(x.barcode)],
        ['قطع في الكود', (x) => n(x.quantity)], ['الحالة', (x) => t(STATUS_LABEL[x.status])],
        ['مخزون نون (قطعة)', (x) => n(x.stock)], ['في الطريق لنون (قطعة)', (x) => n(x.in_transit)],
        ['بيبيع في اليوم (قطعة)', (x) => n(x.daily_rate)], ['السرعة محسوبة من', (x) => t(x.rate_step ? `${STEP_LABEL[x.rate_step]} — ${x.rate_from} إلى ${x.rate_to}` : 'مفيش بيانات كفاية')],
        ['يكفي (يوم)', (x) => n(x.cover_days)], ['المطلوب لنون (قطعة)', (x) => n(x.need_qty)], ['ناقص نون (قطعة)', (x) => n(x.noon_short)],
        ['رصيد صالة العرض (قطعة)', (x) => n(x.showroom_qty)], ['صالة العرض محتاجة 60 يوم', (x) => n(x.showroom_need)],
        ['زيادة صالة العرض', (x) => n(x.showroom_spare)], ['ناقص صالة العرض (على الشراء)', (x) => n(x.showroom_short)],
        ['طلب شراء مفتوح (قطعة)', (x) => n(x.po_qty)], ['طلبات الشراء', (x) => t(x.po_names)], ['ميعاد الاستلام', (x) => d(x.po_next_date)],
        ['يتحوّل من صالة العرض (قطعة)', (x) => n(x.transfer_qty)], ['اطلب من المورد (قطعة)', (x) => n(x.buy_qty)],
        ['منها لنون (كود)', (x) => n(x.buy_codes)],
        ['التكلفة (للكود)', (x) => n(x.final_cost)], ['قيمة الكمية', (x) => n(x.need_value)], ['قيمة الشراء', (x) => n(x.buy_value)],
      ],
    })
  }

  return (
    <>
      {team.element}
      <SettingsEditor group="restock" settings={settings} profile={profile}
        fields={[['booking_days', 'البضاعة توصل مخزون نون خلال (يوم)']]}>
        {(c) => <>المنتجات اللي خلصت على نون أو مخزونها يكفي <b>{c.low_days ?? '…'} يوم</b> أو أقل (من «قواعد فحص المنتجات»).
          الكمية بالقطعة و<b>تكفي 60 يوم</b>، بسرعة البيع من آخر فترة كان المنتج موجود فيها كل يوم، وصالة العرض بيفضلها اللي يكفيها 60 يوم.
          اللي اتحوّل لنون في آخر <b>{c.booking_days ?? '…'} يوم</b> بيتحسب إنه لسه في الطريق.
          {!c.showroom_read_at && <span className="warn-text"> مبيعات صالة العرض لسه ماتقرتش من Odoo، فاحتياجها محسوب صفر لحد أول قراية.</span>}</>}
      </SettingsEditor>

      {list.error && <ErrorBox error={list.error} onRetry={list.reload} />}
      {list.loading && !list.data && <Loading />}
      {list.data && (
        <>
          <div className="stats">
            <Stat label="منتج محتاج توريد" value={count(need.length)} tone="warn" onClick={() => setFilter('all')} />
            <Stat label="خلص مخزونها على نون" value={count(need.filter((x) => x.status === 'out').length)} tone="bad" onClick={() => setFilter('out')} />
            <Stat label="الكمية المطلوبة (قطعة)" value={count(sum(need, (x) => x.transfer_qty + x.buy_qty))} />
            <Stat label="قيمتها بالتكلفة" value={money(Math.round(sum(need, (x) => x.need_value)))} />
            <Stat label="تتحوّل من صالة العرض (قطعة)" value={count(sum(need, (x) => x.transfer_qty))} tone="ok" onClick={() => setFilter('transfer')} />
            <Stat label={`اطلب من المورد (قطعة) — ${money(Math.round(sum(need, (x) => x.buy_value)))}`} value={count(sum(need, (x) => x.buy_qty))} onClick={() => setFilter('buy')} />
            <Stat label="مفيش بيانات كفاية" value={count((list.data || []).filter((x) => x.status === 'no_data').length)} onClick={() => setFilter('no_data')} />
          </div>

          <div className="toolbar">
            <input className="search" type="search" placeholder="ابحث بالـ SKU أو الاسم أو الباركود…" value={q} onChange={(e) => setQ(e.target.value)} aria-label="بحث" />
            <select value={sort} onChange={(e) => setSort(e.target.value)} aria-label="الترتيب">
              <option value="value">ترتيب: الأكبر قيمة</option>
              <option value="cover">ترتيب: الأقل تغطية</option>
              <option value="rate">ترتيب: الأسرع بيعًا</option>
            </select>
            <label className="inline-check"><input type="checkbox" checked={all} onChange={(e) => setAll(e.target.checked)} /> اعرض كمان اللي مخزونها كافي</label>
            <ExportButtons onExport={exportAs} busy={ex.busy} />
            {canSend && <button type="button" className="btn btn-primary" disabled={!picked.size} onClick={sendToStorage}
              title="المنتجات اللي علّمت عليها تبقى بنود في «التوريد والتخزين»">ابعت للتخزين{picked.size ? ` (${picked.size})` : ''}</button>}
          </div>
          <div className="chips">
            {FILTERS.map(([k, label]) => (
              <button key={k} className={filter === k ? 'chip active' : 'chip'} onClick={() => setFilter(k)}>{label}</button>
            ))}
          </div>
          <ErrorBox error={ex.error} />
          {rows.length === 0 ? <Empty>مفيش منتجات هنا.</Empty> : (
            <div className="table-wrap">
              <table className="table table-click">
                <thead>
                  <tr>
                    {canSend && <th><input type="checkbox" checked={allShown} aria-label="علّم الكل"
                      onChange={() => setPicked(allShown ? new Set() : new Set(shown.map((x) => x.product_id)))} /></th>}
                    <th>SKU</th><th>المنتج</th><th>الحالة</th><th>مخزون نون</th><th>بيبيع في اليوم</th>
                    <th>المطلوب لنون</th><th>صالة العرض</th><th>طلب شراء مفتوح</th><th>يتحوّل</th><th>اطلب من المورد</th><th>القيمة</th>
                  </tr>
                </thead>
                <tbody>
                  {rows.map((x) => (
                    <tr key={x.product_id} {...rowLink(x.sku)} className={picked.has(x.product_id) ? 'row-picked' : ''}>
                      {canSend && <td onClick={(e) => e.stopPropagation()} onKeyDown={(e) => e.stopPropagation()}>
                        <input type="checkbox" checked={picked.has(x.product_id)} disabled={!(x.transfer_qty > 0 || x.buy_qty > 0)}
                          onChange={() => pick(x.product_id)} aria-label={`علّم ${x.sku}`} /></td>}
                      <td className="mono" dir="ltr">{x.sku}</td>
                      <td className="name-cell">{x.product_name || '—'}
                        {x.live === false && <div><span className="badge badge-bad">مش Live</span></div>}
                        {x.quantity > 1 && <div className="small muted">الكود فيه {x.quantity} قطع</div>}</td>
                      <td><StatusChip x={x} /></td>
                      <td className={`num ${x.stock === 0 ? 'bad-text' : ''}`}>{count(x.stock)}
                        {x.in_transit > 0 && <div className="small muted" title="اتحوّل لنون في الأيام الأخيرة ولسه ممكن مايكونش ظهر في مخزونهم">+{count(x.in_transit)} في الطريق</div>}</td>
                      <td className="num">{x.daily_rate === null ? '—' : plain(x.daily_rate)}
                        {x.rate_step && <div className="small muted" title={`${STEP_LABEL[x.rate_step]} — باع ${x.rate_units} مرة`}>
                          من {dm(x.rate_from)} لـ {dm(x.rate_to)}{x.rate_step === 4 ? ' · × 30' : ''}</div>}</td>
                      <td className="num strong">{x.need_qty === null ? '—' : count(x.need_qty)}
                        {x.noon_short !== x.need_qty && x.need_qty !== null && <div className="small muted">ناقص {count(x.noon_short)}</div>}</td>
                      <td className="num">{count(x.showroom_qty)}
                        <div className="small muted" title="مبيعات صالة العرض في نقطة البيع آخر 30 يوم × 60 يوم">محتاجة {count(x.showroom_need)}</div>
                        {x.showroom_short > 0 && <div className="small bad-text">ناقصها {count(x.showroom_short)}</div>}
                        {x.shared_barcode && <div className="small muted" title="الباركود ده عليه أكتر من SKU — نفس الرصيد ليهم كلهم">مشترك</div>}</td>
                      <td className="num">{x.po_qty ? <>{count(x.po_qty)}<div className="small muted">{x.po_names}{x.po_next_date ? ` — ${day(x.po_next_date)}` : ''}</div></> : '—'}</td>
                      <td className="num ok-text">{x.transfer_qty ? count(x.transfer_qty) : '—'}</td>
                      <td className="num">{x.buy_qty ? <><b>{count(x.buy_qty)}</b>
                        {x.quantity > 1 && x.buy_codes > 0 && <div className="small muted">{count(x.buy_codes)} كود</div>}
                        {x.showroom_short > 0 && <div className="small muted">منها {count(x.showroom_short)} للمعرض</div>}</> : '—'}</td>
                      <td className="num">{x.need_value === null ? <span className="muted small">بدون تكلفة</span> : plain(x.need_value)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
          <p className="muted small">
            كله بالقطعة. السرعة = المبيعات (مرات × قطع الكود) ÷ أيام الفترة، من آخر 30 يوم كان المنتج موجود فيها كل يوم؛ لو لأ شهرين ورا بعض، لو لأ 3 شهور ورا بعض في آخر 6 شهور (× 60)، ولو لأ 3 شهور أقدم (× 30).
            المطلوب لنون − مخزون نون − اللي في الطريق = الناقص. بيتغطى من زيادة صالة العرض (بعد ما نسيبلها 60 يوم من مبيعاتها في Odoo)، وبعدين من طلبات الشراء المفتوحة، والباقي + ناقص صالة العرض = «اطلب من المورد».
          </p>
        </>
      )}
    </>
  )
}

const STATUS_LABEL = { out: 'خلص', soon: 'هيخلص قريب', ok: 'كافي', no_rate: 'مابيبيعش', no_data: 'مفيش بيانات كفاية' }
function StatusChip({ x }) {
  if (x.status === 'out') return <span className="badge badge-bad">خلص</span>
  if (x.status === 'soon') return <span className="badge badge-warn">يكفي {Math.round(Number(x.cover_days))} يوم</span>
  if (x.status === 'ok') return <span className="badge badge-ok">يكفي {Math.round(Number(x.cover_days))} يوم</span>
  if (x.status === 'no_data') return <span className="badge badge-muted" title="مالقيناش 30 يوم ورا بعض كان المنتج موجود فيهم على نون">مفيش بيانات كفاية</span>
  return <span className="badge badge-muted">مابيبيعش</span>
}

// ---------------------------------------------------------------- 2. Noon stock value
function Stock() {
  const [days, setDays] = useKept('Stock.days', 90)
  const inv = useLoad(() => noonInventory(days), [days])
  const ex = useExport()
  const j = inv.data
  function exportAs(format, what) {
    const sets = {
      daily: { rows: j.daily, columns: [['اليوم', (r) => d(r.day)], ['القطع', (r) => n(r.units)], ['القيمة', (r) => n(r.value)], ['عدد المنتجات', (r) => n(r.skus)], ['قطع بدون تكلفة', (r) => n(r.units_no_cost)]] },
      monthly: { rows: j.monthly, columns: [['الشهر', (r) => t(r.month)], ['يوم القراءة', (r) => d(r.day)], ['القطع', (r) => n(r.units)], ['القيمة', (r) => n(r.value)], ['عدد المنتجات', (r) => n(r.skus)]] },
      categories: { rows: j.categories, columns: [['التصنيف', (r) => t(r.cat)], ['عدد المنتجات', (r) => n(r.skus)], ['القطع', (r) => n(r.units)], ['القيمة', (r) => n(r.value)], ['قطع بدون تكلفة', (r) => n(r.units_no_cost)]] },
    }[what]
    ex.run(format, { fileName: `noon-stock-${what}`, title: 'المخزون في مستودعات نون', filters: [['آخر يوم', day(j.day)]], ...sets })
  }
  return (
    <>
      {inv.error && <ErrorBox error={inv.error} onRetry={inv.reload} />}
      {inv.loading && !j && <Loading />}
      {j && !j.summary && <Empty>لسه مافيش مخزون نون متسجّل.</Empty>}
      {j?.summary && (
        <>
          <p className="muted small">مخزون FBN في مستودعات نون آخر يوم ({day(j.day)}). القيمة = الكمية × التكلفة النهائية الحالية لكل منتج.</p>
          <div className="stats">
            <Stat label="القيمة بالتكلفة" value={money(Math.round(j.summary.value))} tone="ok" />
            <Stat label="عدد القطع" value={count(j.summary.units)} />
            <Stat label="عدد المنتجات" value={count(j.summary.skus)} />
            <Stat label={`قطع بدون تكلفة (${count(j.summary.skus_no_cost)} منتج)`} value={count(j.summary.units_no_cost)} tone={j.summary.units_no_cost ? 'warn' : undefined} />
          </div>

          <section className="card">
            <div className="section-head">
              <h2>القيمة يوم بيوم</h2>
              <div className="toolbar-inline">
                <select value={days} onChange={(e) => setDays(Number(e.target.value))} aria-label="الفترة">
                  <option value={30}>آخر 30 يوم</option><option value={90}>آخر 90 يوم</option><option value={180}>آخر 180 يوم</option>
                </select>
                <ExportButtons onExport={(f) => exportAs(f, 'daily')} busy={ex.busy} />
              </div>
            </div>
            <LineChart points={j.daily.map((r) => ({ x: r.day, y: Number(r.value), units: Number(r.units) }))} />
            {j.daily.length < 14 && <p className="muted small">تاريخ المخزون اليومي لسه قصير ({j.daily.length} يوم) — بيزيد كل يوم مع المزامنة.</p>}
          </section>

          <div className="grid-2 tools-grid">
            <section className="card">
              <div className="section-head"><h2>شهر بشهر</h2><ExportButtons onExport={(f) => exportAs(f, 'monthly')} busy={ex.busy} /></div>
              <table className="table">
                <thead><tr><th>الشهر</th><th>القطع</th><th>القيمة</th><th>التغيير</th></tr></thead>
                <tbody>
                  {[...j.monthly].reverse().map((m, i, arr) => {
                    const prev = arr[i + 1]
                    const ch = prev && Number(prev.value) ? (Number(m.value) - Number(prev.value)) / Number(prev.value) * 100 : null
                    return (
                      <tr key={m.month}>
                        <td>{m.month}<div className="small muted">قراءة {day(m.day)}</div></td>
                        <td className="num">{count(m.units)}</td>
                        <td className="num strong">{plain(Math.round(m.value))}</td>
                        <td className={`num ${ch === null ? '' : ch < 0 ? 'bad-text' : 'ok-text'}`}>{ch === null ? '—' : ltr(`${ch > 0 ? '+' : ''}${ch.toFixed(1)}%`)}</td>
                      </tr>
                    )
                  })}
                </tbody>
              </table>
            </section>
            <section className="card">
              <div className="section-head"><h2>حسب التصنيف</h2><ExportButtons onExport={(f) => exportAs(f, 'categories')} busy={ex.busy} /></div>
              <table className="table">
                <thead><tr><th>التصنيف</th><th>المنتجات</th><th>القطع</th><th>القيمة</th></tr></thead>
                <tbody>
                  {j.categories.map((c) => {
                    const max = Math.max(...j.categories.map((x) => Number(x.value) || 0)) || 1
                    return (
                      <tr key={c.cat}>
                        <td>{c.cat}<div className="bar-track"><div className="bar-fill" style={{ width: `${(Number(c.value) || 0) / max * 100}%` }} /></div></td>
                        <td className="num">{count(c.skus)}</td>
                        <td className="num">{count(c.units)}</td>
                        <td className="num strong">{c.value === null ? <span className="muted small">بدون تكلفة</span> : plain(Math.round(c.value))}</td>
                      </tr>
                    )
                  })}
                </tbody>
              </table>
            </section>
          </div>

          <section className="card">
            <h2>أكبر 30 منتج قيمةً في نون</h2>
            <table className="table table-click">
              <thead><tr><th>SKU</th><th>المنتج</th><th>التصنيف</th><th>القطع</th><th>التكلفة</th><th>القيمة</th></tr></thead>
              <tbody>
                {j.top.map((r) => (
                  <tr key={r.sku} {...rowLink(r.sku)}>
                    <td className="mono" dir="ltr">{r.sku}</td><td>{r.product_name || '—'}</td><td className="small">{r.cat}</td>
                    <td className="num">{count(r.qty)}</td><td className="num">{plain(r.final_cost)}</td><td className="num strong">{plain(r.value)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </section>
          <ErrorBox error={ex.error} />
        </>
      )}
    </>
  )
}

/** One-series line chart (value per day) with a hover crosshair + tooltip. */
function LineChart({ points }) {
  const [hover, setHover] = useState(null)
  if (!points.length) return <Empty>مافيش بيانات.</Empty>
  const W = 900; const H = 220; const P = { l: 70, r: 16, t: 12, b: 26 }
  const ys = points.map((p) => p.y)
  let lo = Math.min(...ys); let hi = Math.max(...ys)
  const pad = (hi - lo) * 0.15 || hi * 0.05 || 1
  lo = Math.max(0, lo - pad); hi += pad
  const x = (i) => P.l + (points.length === 1 ? (W - P.l - P.r) / 2 : i * (W - P.l - P.r) / (points.length - 1))
  const y = (v) => P.t + (1 - (v - lo) / (hi - lo)) * (H - P.t - P.b)
  const ticks = [0, 0.5, 1].map((k) => lo + k * (hi - lo))
  const path = points.map((p, i) => `${i ? 'L' : 'M'}${x(i).toFixed(1)},${y(p.y).toFixed(1)}`).join(' ')
  const labelEvery = Math.max(1, Math.ceil(points.length / 8))
  const h = hover === null ? null : points[hover]
  return (
    <div className="line-chart">
      <svg viewBox={`0 0 ${W} ${H}`} role="img" aria-label="قيمة المخزون في نون يوم بيوم"
        onMouseLeave={() => setHover(null)}
        onMouseMove={(e) => {
          const r = e.currentTarget.getBoundingClientRect()
          const px = (e.clientX - r.left) / r.width * W
          let best = 0
          points.forEach((_, i) => { if (Math.abs(x(i) - px) < Math.abs(x(best) - px)) best = i })
          setHover(best)
        }}>
        {ticks.map((v) => (
          <g key={v}>
            <line x1={P.l} x2={W - P.r} y1={y(v)} y2={y(v)} className="lc-grid" />
            <text x={P.l - 8} y={y(v) + 4} className="lc-axis" textAnchor="end">{Math.round(v / 1000).toLocaleString('en-US')}k</text>
          </g>
        ))}
        {points.map((p, i) => (i === points.length - 1 || (i % labelEvery === 0 && points.length - 1 - i >= labelEvery / 2)) && (
          <text key={p.x} x={x(i)} y={H - 6} className="lc-axis" textAnchor="middle">{p.x.slice(5)}</text>
        ))}
        <path d={path} className="lc-line" />
        {points.length <= 31 && points.map((p, i) => <circle key={p.x} cx={x(i)} cy={y(p.y)} r="4" className="lc-dot" />)}
        {h && <line x1={x(hover)} x2={x(hover)} y1={P.t} y2={H - P.b} className="lc-cross" />}
        {h && <circle cx={x(hover)} cy={y(h.y)} r="5.5" className="lc-dot lc-dot-active" />}
      </svg>
      {h && (
        <div className="lc-tip" style={{ left: `${x(hover) / W * 100}%` }}>
          <b>{day(h.x)}</b><div>القيمة: {plain(Math.round(h.y))}</div><div>القطع: {count(h.units)}</div>
        </div>
      )}
    </div>
  )
}

// ---------------------------------------------------------------- 3. shortage
function Shortage({ profile, settings }) {
  const list = useLoad(() => noonShortage(), [settings.data])
  const [dir, setDir] = useKept('Shortage.dir', 'short')
  const ex = useExport()
  const rows = useMemo(() => (list.data || []).filter((r) => (dir === 'short' ? Number(r.gap) < 0 : Number(r.gap) > 0))
    .sort((a, b) => (dir === 'short' ? (Number(b.gap_value) || 0) - (Number(a.gap_value) || 0) : Number(b.gap) - Number(a.gap))), [list.data, dir])
  const short = (list.data || []).filter((r) => Number(r.gap) < 0)
  const period = list.data?.[0]
  function exportAs(format) {
    ex.run(format, {
      fileName: 'noon-shortage', title: 'العجز في مخزون نون', rows,
      filters: [['الفترة', period ? `${day(period.from_day)} → ${day(period.to_day)}` : '—'], ['النوع', dir === 'short' ? 'عجز' : 'زيادة']],
      columns: [['الباركود', (r) => t(r.barcode)], ['SKUs', (r) => t(r.skus)], ['المنتج', (r) => t(r.product_name)],
        ['المخزون في البداية', (r) => n(r.stock_start)], ['اتبعت لنون', (r) => n(r.sent)], ['رجع لصالة العرض', (r) => n(r.returned)],
        ['اتباع (FBN)', (r) => n(r.sold)], ['المتوقع', (r) => n(r.expected)], ['الفعلي', (r) => n(r.stock_now)],
        ['الفرق (قطعة)', (r) => n(r.gap)], ['الفرق %', (r) => n(r.gap_pct)], ['قيمة العجز', (r) => n(r.gap_value)]],
    })
  }
  return (
    <>
      <SettingsEditor group="shortage" settings={settings} profile={profile}
        fields={[['window_days', 'الفترة (يوم)'], ['transit_days', 'التحويل يوصل نون خلال (يوم)'], ['min_gap', 'أقل فرق يظهر (قطعة)']]}>
        {(c) => <>لكل باركود، بالقطعة: المخزون في نون أول الفترة + اللي اتبعت من صالة العرض − اللي رجع − اللي اتباع من مستودعات نون
          = <b>المتوقع</b>، قصاد مخزون نون الفعلي. الفترة لحد {c.window_days ?? '…'} يوم، والتحويل محسوب إنه بيوصل نون خلال {c.transit_days ?? '…'} يوم.</>}
      </SettingsEditor>
      {list.error && <ErrorBox error={list.error} onRetry={list.reload} />}
      {list.loading && !list.data && <Loading />}
      {list.data && list.data.length === 0 && (
        <Empty>لسه مفيش نتيجة: الحساب محتاج مخزون نون اليومي لـ 14 يوم على الأقل، والتاريخ ده بيتجمّع كل يوم مع المزامنة (وقراءة بيانات نون القديمة بتكمّله).</Empty>
      )}
      {list.data && list.data.length > 0 && (
        <>
          <p className="muted small">الفترة: <b>{day(period.from_day)} ← {day(period.to_day)}</b>. ده «عجز محتمل» يتراجع بإيد: تحويل لسه ماوصلش، أو مرتجع عميل رجع للمخزون، بيغيّر الرقم.</p>
          <div className="stats">
            <Stat label="باركود فيه عجز" value={count(short.length)} tone="bad" onClick={() => setDir('short')} />
            <Stat label="القطع الناقصة" value={count(Math.round(-sum(short, (r) => r.gap)))} />
            <Stat label="قيمة العجز بالتكلفة" value={money(Math.round(sum(short, (r) => r.gap_value)))} tone="bad" />
            <Stat label="باركود فيه زيادة" value={count(list.data.length - short.length)} onClick={() => setDir('excess')} />
          </div>
          <div className="toolbar">
            <div className="chips">
              <button className={dir === 'short' ? 'chip active' : 'chip'} onClick={() => setDir('short')}>عجز</button>
              <button className={dir === 'excess' ? 'chip active' : 'chip'} onClick={() => setDir('excess')}>زيادة عن المتوقع</button>
            </div>
            <ExportButtons onExport={exportAs} busy={ex.busy} />
          </div>
          <ErrorBox error={ex.error} />
          <div className="table-wrap">
            <table className="table table-click">
              <thead>
                <tr><th>الباركود</th><th>المنتج</th><th>أول الفترة</th><th>اتبعت</th><th>رجع</th><th>اتباع</th><th>المتوقع</th><th>الفعلي</th><th>الفرق</th><th>القيمة</th></tr>
              </thead>
              <tbody>
                {rows.map((r) => (
                  <tr key={r.barcode} {...rowLink(r.skus.split('، ')[0])}>
                    <td className="mono" dir="ltr">{r.barcode}</td>
                    <td className="name-cell">{r.product_name || '—'}<div className="small muted mono" dir="ltr">{r.skus}</div></td>
                    <td className="num">{count(r.stock_start)}</td><td className="num">{count(r.sent)}</td><td className="num">{count(r.returned)}</td>
                    <td className="num">{count(r.sold)}</td><td className="num">{count(r.expected)}</td><td className="num">{count(r.stock_now)}</td>
                    <td className={`num strong ${Number(r.gap) < 0 ? 'bad-text' : 'ok-text'}`}>{ltr(`${Number(r.gap) > 0 ? '+' : ''}${count(r.gap)}`)}<div className="small muted">{ltr(`${Number(r.gap_pct) > 0 ? '+' : ''}${pct(r.gap_pct)}`)}</div></td>
                    <td className="num">{r.gap_value ? plain(r.gap_value) : '—'}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </>
      )}
    </>
  )
}

// ---------------------------------------------------------------- 4. ads
const AD_GROUPS = [
  ['new', 'جديد عمره ما باع', 'عليه مخزون على نون ومافيش ولا طلب في آخر سنتين'],
  ['stagnant', 'راكد', 'ركود بسيط أو متوسط أو عالي'],
  ['slow', 'بطيء', 'مبيعاته بتتراجع أو أقل من معدله المعتاد'],
]
function Ads() {
  const list = useLoad(() => adCandidates(), [])
  const [grp, setGrp] = useState('new')
  const ex = useExport()
  const rows = useMemo(() => (list.data || []).filter((r) => r.grp === grp)
    .sort((a, b) => (Number(b.stock_value) || 0) - (Number(a.stock_value) || 0)), [list.data, grp])
  const label = AD_GROUPS.find(([k]) => k === grp)[1]
  function exportAs(format) {
    ex.run(format, {
      fileName: `noon-ads-${grp}`, title: `طلب إعلانات — ${label}`, rows, filters: [['المجموعة', label], ['عدد المنتجات', rows.length]],
      columns: [['SKU', (r) => t(r.sku)], ['المنتج', (r) => t(r.product_name)], ['التصنيف', (r) => t(r.category)], ['السبب', (r) => t(r.reason)],
        ['مخزون نون', (r) => n(r.stock)], ['قيمة المخزون', (r) => n(r.stock_value)], ['مبيعات 30 يوم', (r) => n(r.units_30)],
        ['الـ 30 اللي قبلها', (r) => n(r.units_prev_30)], ['Buy Box %', (r) => n(r.buy_box_pct)], ['سعر نون', (r) => n(r.noon_price)],
        ['الربح الحالي %', (r) => (r.margin_now === null ? null : Math.round(Number(r.margin_now) * 1000) / 10)]],
    })
  }
  return (
    <>
      <p className="muted small">منتجات عليها مخزون في نون وLive، ومحتاجة دفعة إعلان. كل منتج في مجموعة واحدة بس، بالأولوية: جديد ثم راكد ثم بطيء. والقايمة مترتبة بقيمة المخزون.</p>
      {list.error && <ErrorBox error={list.error} onRetry={list.reload} />}
      {list.loading && !list.data && <Loading />}
      {list.data && (
        <>
          <div className="stats">
            {AD_GROUPS.map(([k, l, hint]) => {
              const g = list.data.filter((r) => r.grp === k)
              return <Stat key={k} label={`${l} — ${money(Math.round(sum(g, (r) => r.stock_value)))}`} value={count(g.length)}
                tone={grp === k ? 'warn' : undefined} onClick={() => setGrp(k)} title={hint} />
            })}
          </div>
          <div className="toolbar">
            <div className="chips">
              {AD_GROUPS.map(([k, l]) => <button key={k} className={grp === k ? 'chip active' : 'chip'} onClick={() => setGrp(k)}>{l}</button>)}
            </div>
            <ExportButtons onExport={exportAs} busy={ex.busy} />
          </div>
          <ErrorBox error={ex.error} />
          {rows.length === 0 ? <Empty>مفيش منتجات في المجموعة دي.</Empty> : (
            <div className="table-wrap">
              <table className="table table-click">
                <thead><tr><th>SKU</th><th>المنتج</th><th>السبب</th><th>مخزون نون</th><th>قيمته</th><th>مبيعات 30 يوم</th><th>Buy Box</th><th>سعر نون</th><th>الربح الحالي</th></tr></thead>
                <tbody>
                  {rows.map((r) => {
                    const m = r.margin_now === null || r.margin_now === undefined ? null : Number(r.margin_now)
                    return (
                      <tr key={r.product_id} {...rowLink(r.sku)}>
                        <td className="mono" dir="ltr">{r.sku}</td>
                        <td className="name-cell">{r.product_name || '—'}</td>
                        <td className="small">{r.reason}</td>
                        <td className="num">{count(r.stock)}</td>
                        <td className="num strong">{plain(r.stock_value)}</td>
                        <td className="num">{count(r.units_30)}</td>
                        <td title={BUY_BOX[r.buy_box_pct === null ? 'none' : Number(r.buy_box_pct) >= 100 ? 'winning' : 'partial']}>{r.buy_box_pct === null ? '—' : pct(r.buy_box_pct)}</td>
                        <td className="num">{plain(r.noon_price)}</td>
                        <td className={`num ${m === null ? '' : m < 0 ? 'bad-text' : 'ok-text'}`}>{m === null ? '—' : ltr(`${(m * 100).toFixed(1)}%`)}</td>
                      </tr>
                    )
                  })}
                </tbody>
              </table>
            </div>
          )}
        </>
      )}
    </>
  )
}
