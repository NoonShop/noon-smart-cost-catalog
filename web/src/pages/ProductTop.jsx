import { createPortal } from 'react-dom'
import ProductNav, { useProductNav } from './ProductNav.jsx'
import { isLosing } from '../lib/pricing.js'
import { useEffect, useRef, useState } from 'react'
import { money, plain, dateTime } from '../lib/format.js'
import { StatusBadge, can } from '../ui.jsx'
import ProductSync from './ProductSync.jsx'
import NoonProductSync from './NoonProductSync.jsx'
import ProductVerdict from './ProductVerdict.jsx'

// The top of the product page (owner's picks, 15 Dec): a header with the codes to copy, the status chips and every
// action in one row; 5 number cards right under it; and a slim bar that stays at the top while scrolling.
// Numbers come from public.product_summary (0073) — the same ones the rest of the page shows.

const int = new Intl.NumberFormat('en-US', { maximumFractionDigits: 0 })
const day = (s) => (s ? new Date(`${s}T00:00:00Z`).toLocaleDateString('ar-EG-u-nu-latn', { day: 'numeric', month: 'short', timeZone: 'UTC' }) : '')

function Copy({ text }) {
  const [done, setDone] = useState(false)
  if (!text) return null
  const copy = async () => {
    try { await navigator.clipboard.writeText(text); setDone(true); setTimeout(() => setDone(false), 1400) } catch { /* no clipboard: nothing */ }
  }
  return (
    <button type="button" className="code-chip" onClick={copy} title="انسخ" aria-label={`انسخ ${text}`}>
      <span dir="ltr">{text}</span><span className="code-chip-ic" aria-hidden="true">{done ? '✓' : '⧉'}</span>
    </button>
  )
}

function Spark({ values }) {
  if (!values?.length) return null
  const max = Math.max(1, ...values); const W = 100; const H = 22; const bw = W / values.length
  return (
    <svg className="kpi-spark" viewBox={`0 0 ${W} ${H}`} preserveAspectRatio="none" aria-hidden="true">
      {values.map((v, i) => {
        const h = v ? Math.max(1.5, (v / max) * (H - 1)) : 0.8
        return <rect key={i} x={W - (i + 1) * bw + 0.4} y={H - h} width={Math.max(bw - 0.8, 0.6)} height={h} className={v ? 'on' : ''} />
      })}
    </svg>
  )
}

export default function ProductTop({ p, profile, summary: sum, onSynced, onNoonSynced }) {
  const s = sum.data
  const head = useRef(null)
  const [stuck, setStuck] = useState(false)
  const [slot, setSlot] = useState(null)
  const nav = useProductNav(p.sku)
  useEffect(() => { setSlot(document.getElementById('tb-slot')) }, [])
  useEffect(() => {
    const el = head.current
    if (!el || typeof IntersectionObserver === 'undefined') return undefined
    const io = new IntersectionObserver(([e]) => setStuck(!e.isIntersecting), { rootMargin: '-56px 0px 0px 0px' })
    io.observe(el)
    return () => io.disconnect()
  }, [])

  const profit = s?.profit !== null && s?.profit !== undefined ? Number(s.profit) : null
  const below = profit !== null && s?.target_pct !== null && Number(s.margin) < Number(s.target_pct)
  const cover = s && Number(s.units_30) > 0 && s.noon_stock !== null ? Math.round(Number(s.noon_stock) / (Number(s.units_30) / 30)) : null
  const change = s && Number(s.units_prev_30) > 0 ? Math.round((Number(s.units_30) / Number(s.units_prev_30) - 1) * 100) : null
  const goTasks = () => {
    window.dispatchEvent(new CustomEvent('product-tab', { detail: 'tasks' }))
    setTimeout(() => document.getElementById('product-tasks')?.scrollIntoView({ behavior: 'smooth', block: 'start' }), 60)
  }

  return (
    <>
      {stuck && slot && createPortal(   // in the top bar once the header scrolls away
        <div className="prod-sticky show">
          <ProductNav nav={nav} compact />
          <span className="ps-name">{p.product_name || p.sku}</span>
          <span className="ps-item">السعر <b>{money(s?.final_price ?? p.noon_price)}</b>{s?.promo && <span className={`promo-tag ${s.promo_kind === 'yours' ? 'yours' : ''}`}>{s.promo_kind === 'yours' ? 'عرضك' : 'حملة أو خصم نون'}</span>}</span>
          {profit !== null && <span className={`ps-item ${isLosing(Number(s.margin) / 100) ? 'bad-text' : ''}`}>المكسب <b>{money(profit)}</b> ({s.margin}%)</span>}
          {s?.units_30 !== undefined && s?.units_30 !== null && <span className="ps-item ps-more">30 يوم <b>{s.units_30}</b></span>}
          <button type="button" className="btn btn-sm" onClick={() => window.scrollTo({ top: 0, behavior: 'smooth' })}>فوق ↑</button>
        </div>, slot)}

      <header className="prod-head" ref={head}>
        <div className="ph-main">
          <div className="ph-topline">
            <a href={nav?.back && nav.back !== '#/catalog' ? nav.back : '#/catalog'} className="back">→ {nav?.label && nav.back !== '#/catalog' ? nav.label : 'الكتالوج'}</a>
            <ProductNav nav={nav} />
          </div>
          <h1>{p.product_name || p.sku}</h1>
          <div className="ph-codes">
            <Copy text={p.sku} />
            {p.barcode && <Copy text={p.barcode} />}
            {p.partner_sku && p.partner_sku !== p.sku && <Copy text={p.partner_sku} />}
          </div>
          <div className="ph-chips">
            {s?.live === true && <span className="chip-s ok">Live على نون</span>}
            {s?.live === false && <span className="chip-s bad">مش Live</span>}
            {s?.noon_problems?.length > 0 && (
              <button type="button" className="chip-s bad chip-btn" onClick={() => window.dispatchEvent(new CustomEvent('product-tab', { detail: 'noon' }))}
                title={s.noon_problems.map((x) => x.label).join('، ')}>⚠ {s.noon_problems.length === 1 ? s.noon_problems[0].label : `${s.noon_problems.length} مشاكل من نون`}</button>
            )}
            {s?.buy_box_pct !== null && s?.buy_box_pct !== undefined && (
              <span className={`chip-s ${Number(s.buy_box_pct) >= 80 ? 'ok' : Number(s.buy_box_pct) >= 50 ? 'warn' : 'bad'}`}>Buy Box {s.buy_box_pct}%</span>)}
            {s?.discount_pct && <span className="chip-s warn">عرض شغال −{s.discount_pct}%{s.sale_end ? ` لحد ${day(s.sale_end)}` : ''}</span>}
            <StatusBadge status={p.match_status} />
            {p.cost_locked && <span className="chip-s">📌 تكلفة مثبتة</span>}
          </div>
        </div>
        <div className="ph-actions">
          {can(profile, 'sync_product') && <NoonProductSync key={`noonsync-${p.sku}`} p={p} compact onFinished={onNoonSynced} />}
          {can(profile, 'sync_product') && <ProductSync key={`sync-${p.sku}`} p={p} compact onFinished={onSynced} />}
          <button type="button" className="btn" onClick={goTasks}>ابعت لمهمة</button>
          {p.noon_url && <a className="btn" href={p.noon_url} target="_blank" rel="noreferrer">فتح على نون ↗</a>}
        </div>
      </header>

      <section className="kpis" aria-label="المنتج في أرقام">
        <div className="kpi">
          <div className="kpi-l">السعر النهائي</div>
          <div className="kpi-v">{money(s?.final_price ?? p.noon_price)}</div>
          <div className="kpi-s">
            {s?.promo && s.base_price
              ? <><span className={`promo-tag ${s.promo_kind === 'yours' ? 'yours' : ''}`}>{s.promo_kind === 'yours' ? 'عرضك' : 'حملة أو خصم نون'}</span> الأساسي <s>{money(s.base_price)}</s> · −{Math.round((1 - Number(s.final_price) / Number(s.base_price)) * 100)}%</>
              : s?.discount_pct ? <>سعرك {money(s.own_price)} · −{s.discount_pct}%</> : s?.price_checked_at ? <>اللي العميل شايفه · {dateTime(s.price_checked_at)}</> : 'من تقرير نون'}
          </div>
        </div>
        <div className="kpi">
          <div className="kpi-l">التكلفة</div>
          <div className="kpi-v">{money(p.final_cost)}</div>
          <div className="kpi-s" dir="rtl">{p.unit_price !== null ? <>{plain(p.unit_price)} × {p.quantity}{p.discount_type ? ` − ${p.discount_type === 'percent' ? `${plain(p.discount_value)}%` : plain(p.discount_value)}` : ''}</> : 'مالوش تكلفة'}</div>
        </div>
        <div className={`kpi kpi-hero ${profit !== null && isLosing(Number(s.margin) / 100) ? 'loss' : ''}`}>
          <div className="kpi-l">المكسب في القطعة</div>
          <div className="kpi-v">{profit === null ? '—' : money(profit)}</div>
          <div className="kpi-s">{profit === null ? 'محتاج تكلفة وسعر' : <>هامش {s.margin}% · الهدف {plain(s.target_pct)}%{below && s.target_price ? ` (${money(s.target_price)})` : ''}</>}</div>
        </div>
        <div className="kpi">
          <div className="kpi-l">مبيعات 30 يوم</div>
          <div className="kpi-v">{s ? int.format(s.units_30) : '—'} <small>قطعة</small></div>
          <Spark values={s?.daily} />
          <div className="kpi-s">{change === null ? (s ? `قبلها ${int.format(s.units_prev_30)}` : '') : <span className={change >= 0 ? 'ok-text' : 'bad-text'}>{change >= 0 ? '▲' : '▼'} {Math.abs(change)}% عن الـ 30 اللي قبلها</span>}</div>
        </div>
        <div className="kpi">
          <div className="kpi-l">مخزون نون</div>
          <div className="kpi-v">{s?.noon_stock ?? '—'} <small>قطعة</small></div>
          <div className="kpi-s">{s?.noon_stock === 0 ? 'خلص' : cover !== null ? `يكفي ~${int.format(cover)} يوم` : Number(s?.units_30) === 0 ? 'مفيش بيع في 30 يوم' : ''}</div>
        </div>
      </section>
      <ProductVerdict p={p} />
      {sum.error && <div className="muted small">الأرقام اللي فوق ماتحمّلتش: {sum.error.message}</div>}
    </>
  )
}
