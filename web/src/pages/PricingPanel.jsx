import { useEffect, useMemo, useState } from 'react'
import { productPricing, setProductPricing, pricingLists } from '@api'
import { money, dateTime } from '../lib/format.js'
import { paramsOf, calc, solve, displayPrice } from '../lib/pricing.js'
import { useLoad, Loading, ErrorBox, Empty, Notice, can } from '../ui.jsx'

const pc = (x) => (Number.isFinite(x) ? `${(x * 100).toFixed(1)}%` : '—')
const SOURCE = { auto: 'تلقائي من نون', noon: 'من تقرير FBN', default: 'افتراضي (مافيش بيانات من نون)', manual: 'متعدّل يدوي' }

/**
 * Pricing = the manager's calculator on this product: the lowest price for the target profit (saved settings),
 * Noon's current price against it, the full breakdown, and a "try" box (other % or price — never saved).
 */
export default function PricingPanel({ sku, profile, quantity }) {
  const { data, error, loading, reload } = useLoad(() => productPricing(sku), [sku])
  const [editing, setEditing] = useState(false)
  if (loading && !data) return <section className="card"><h2>التسعير</h2><Loading /></section>
  if (error) return <section className="card"><h2>التسعير</h2><ErrorBox error={error} onRetry={reload} /></section>
  if (!data) return null
  const j = data
  const target = Number(j.settings?.target_pct) / 100
  const hasCost = j.cost !== null && j.cost !== undefined
  const p = hasCost ? paramsOf(j) : null
  const base = j.base_price !== null && j.base_price !== undefined ? calc(Number(j.base_price), p) : null
  const now = hasCost && Number(j.noon_price) > 0 ? calc(Number(j.noon_price), p) : null
  const contractText = j.contract === 'health' ? `عقد الصحة في شوب: عمولة ${Number(j.settings.health_rate)}% شاملة التوصيل`
    : j.contract === 'home' ? `عقد المنزل في شوب: عمولة ${Number(j.settings.home_rate)}% + ${money(j.settings.home_fixed)} للقطعة بدل التوصيل`
      : 'رسوم نون العادية (العمولة + توصيل FBN)'

  return (
    <section className="card pricing-panel" aria-label="التسعير">
      <div className="noon-head">
        <h2>التسعير <small className="muted">— حاسبة نون شوب، ربح {pc(target)}</small></h2>
        {can(profile, 'edit_details') && !editing && (
          <button type="button" className="btn btn-sm" onClick={() => setEditing(true)}>تعديل الفئة / الحجم / الضريبة</button>
        )}
      </div>

      {editing && <OverrideForm j={j} onClose={() => setEditing(false)} onSaved={() => { setEditing(false); reload() }} />}

      <dl className="kv pricing-inputs">
        <dt>الفئة</dt><dd>{j.category_name} <small className="muted">({SOURCE[j.category_source]}{j.family ? ` — ${j.family}` : ''}{j.brand ? ` · ${j.brand}` : ''})</small></dd>
        <dt>الحساب</dt><dd>{contractText}{j.contract !== 'health' && (
          <small className="muted"> ({j.home_contract ? 'منزلي — داخل عقد المنزل' : 'برّه عقد المنزل'}، {j.home_contract_source === 'manual' ? 'متعدّل يدوي' : 'حسب الفئة'})</small>
        )}</dd>
        <dt>حجم الشحنة</dt><dd>{j.contract === 'health' ? <span className="muted">مش محسوب (عقد الصحة بيخصم التوصيل) — </span> : null}{j.size_name} <small className="muted">({SOURCE[j.size_source]})</small></dd>
        <dt>ضريبة المنتج</dt><dd>{j.vat_exempt ? 'معفي (صحة)' : 'خاضع 15%'} <small className="muted">({j.vat_source === 'manual' ? 'متعدّل يدوي' : 'تلقائي'})</small></dd>
        <dt>التكلفة</dt><dd>{hasCost ? <>{money(j.cost)} <small className="muted">لـ {quantity} قطعة بعد الخصم — عدد القطع بيتعدل من كارت التكلفة</small></> : '—'}</dd>
      </dl>

      {!hasCost ? <Empty>مفيش تكلفة للمنتج ده لسه — السعر بيتحسب أول ما التكلفة تتسجل.</Empty> : (
        <>
          <div className="pricing-top">
            <div className="price-box main">
              <div className="muted small">أقل سعر للعميل يحقق {pc(target)}</div>
              <div className="price-value">{money(j.base_price)}</div>
              <div className="small">مقترح للعرض: <b>{money(j.display_price)}</b></div>
            </div>
            <div className={`price-box ${now ? (now.ok ? 'ok' : now.profit < 0 ? 'bad' : 'warn') : ''}`}>
              <div className="muted small">سعر نون الحالي</div>
              <div className="price-value">{money(j.noon_price)}</div>
              {now ? (
                <div className="small">
                  ربح {money(now.profit)} = <b>{pc(now.margin)}</b> —{' '}
                  {Number(j.noon_price) >= Number(j.base_price)
                    ? <span className="trend-ok">أعلى من سعر الهدف بـ {money(Number(j.noon_price) - Number(j.base_price))}</span>
                    : <span className="trend-bad">أقل من سعر الهدف بـ {money(Number(j.base_price) - Number(j.noon_price))}</span>}
                </div>
              ) : <div className="small muted">مافيش سعر على نون للمنتج ده</div>}
            </div>
          </div>

          <TryBox p={p} sku={sku} current={Number(j.noon_price) || null} key={sku} />

          {base && <Breakdown r={base} p={p} title={`تفصيل السعر عند ${money(base.S)}`} />}
        </>
      )}

      {j.history?.length > 0 && (
        <details className="pricing-history">
          <summary>سجل تعديلات التسعير ({j.history.length})</summary>
          <ul className="small">
            {j.history.map((h, i) => (
              <li key={i}>{dateTime(h.at)} — {h.by || 'النظام'}: {({ category: 'الفئة', size: 'الحجم', vat_exempt: 'الضريبة', home_contract: 'عقد المنزل' })[h.field] || h.field} {HIST[h.old] || h.old || 'تلقائي'} ← {HIST[h.new] || h.new || 'تلقائي'}</li>
            ))}
          </ul>
        </details>
      )}
    </section>
  )
}

/** Try another profit % or another price. Kept only on this page: a refresh brings back the saved settings. */
function TryBox({ p, sku, current }) {
  const [pct, setPct] = useState('')
  const [price, setPrice] = useState('')
  useEffect(() => {   // «جرّب السعر» from «فحص المنتجات»: the suggested price waits in sessionStorage for this product
    let v = null
    try { v = sessionStorage.getItem(`try-price:${sku}`); if (v) sessionStorage.removeItem(`try-price:${sku}`) } catch { /* none */ }
    if (v) { setPrice(v); setPct(''); setTimeout(() => document.getElementById('try-price')?.scrollIntoView({ behavior: 'smooth', block: 'center' }), 300) }
  }, [sku])
  useEffect(() => {   // the decision banner's «جرّب السعر المقترح» (ProductVerdict)
    const on = (e) => { setPrice(String(e.detail)); setPct('') }
    window.addEventListener('try-price', on)
    return () => window.removeEventListener('try-price', on)
  }, [])
  const byPct = useMemo(() => {
    const t = parseFloat(pct)
    if (!Number.isFinite(t) || t < 0 || t > 80) return null
    const q = { ...p, target: t / 100 }
    const r = solve(q)
    return r ? { r, disp: displayPrice(r.S, q) } : null
  }, [pct, p])
  const byPrice = useMemo(() => {
    const v = parseFloat(price)
    return Number.isFinite(v) && v > 0 ? calc(v, p) : null
  }, [price, p])
  return (
    <div className="try-box" id="try-price">
      <div className="try-head"><b>جرّب</b> <span className="muted small">(تجربة بس — مش بتتحفظ، والتحديث بيرجّعها)</span></div>
      <div className="field-row">
        <label className="field">
          نسبة ربح %
          <input type="number" inputMode="decimal" min="0" max="80" step="0.5" value={pct} onChange={(e) => setPct(e.target.value)} placeholder="مثلاً 10" dir="ltr" />
          <span className="try-out" aria-live="polite">
            {pct === '' ? '' : byPct ? <>السعر: <b>{money(byPct.r.S)}</b> · للعرض {money(byPct.disp)} · ربح {money(byPct.r.profit)}</> : 'مافيش سعر يحقق النسبة دي'}
          </span>
        </label>
        <label className="field">
          سعر للعميل (شامل الضريبة)
          <input type="number" inputMode="decimal" min="0" step="0.05" value={price} onChange={(e) => setPrice(e.target.value)} placeholder={current ? String(current) : 'مثلاً 49.95'} dir="ltr" />
          <span className="try-out" aria-live="polite">
            {byPrice ? <span className={byPrice.ok ? 'trend-ok' : 'trend-bad'}>ربح {money(byPrice.profit)} = <b>{pc(byPrice.margin)}</b> — {byPrice.ok ? 'يحقق الهدف' : 'أقل من الهدف'}</span> : ''}
          </span>
        </label>
      </div>
      {byPrice && <Breakdown r={byPrice} p={p} title={`تفصيل السعر عند ${money(byPrice.S)}`} compact />}
    </div>
  )
}

function Breakdown({ r, p, title, compact }) {
  const s = (x) => `${((x / r.S) * 100).toFixed(1)}%`
  const vl = p.v > 1 ? ' (شامل الضريبة)' : ''
  const rows = [
    ['سعر البيع للعميل', r.S, 'sum'],
    [`ضريبة المنتج${p.k > 1 ? ' 15%' : ' (معفي)'}`, r.productVat, 'sub'],
    ['تكلفة المنتج', p.cost],
    [`عمولة نون ${r.rate}%${r.referral <= 1.0001 ? ' (الحد الأدنى)' : ''}`, r.referral],
    [p.contract === 'health' ? 'رسوم التوصيل FBN (يخصمها عقد الصحة)' : p.contract === 'home' ? 'الرسوم الثابتة لعقد المنزل' : 'رسوم التوصيل FBN', r.fbn],
    r.stor ? ['تخزين إضافي', r.stor] : null,
    r.feeVat ? ['ضريبة 15% على رسوم نون', r.feeVat] : null,
    [`الإعلانات${vl}`, r.adsAmt],
    r.creditAmt ? [p.contract === 'home' ? 'دعم إعلاني من عقد المنزل' : 'دعم إعلاني من عقد الصحة', -r.creditAmt, 'sub'] : null,
    [`تخزين ورسوم أخرى${vl}`, r.othAmt],
    ['مصروفات خارج المنصة', r.offAmt],
    ['مخصص المرتجعات', r.retAmt],
    [`صافي الربح — ${pc(r.margin)} من صافي المبيعات`, r.profit, 'profit'],
  ].filter(Boolean)
  const table = (
    <table className="breakdown">
      <tbody>
        {rows.map(([label, v, cls], i) => (
          <tr key={i} className={cls || ''}><td>{label}</td><td className="share">{s(v)}</td><td className="num">{money(v)}</td></tr>
        ))}
      </tbody>
    </table>
  )
  // closed until clicked (the owner: the breakdown shouldn't always take the space); the profit shows on the closed line
  return (
    <details className="breakdown-wrap">
      <summary>
        <span className="bd-arrow" aria-hidden="true">◂</span>
        <span className="bd-title">{title}</span>
        <span className={`bd-result ${r.profit < 0 ? 'bad' : ''}`}>صافي الربح {money(r.profit)} ({pc(r.margin)})</span>
      </summary>
      {table}
    </details>
  )
}

const HIST = { true: 'نعم', false: 'لا' }

function OverrideForm({ j, onClose, onSaved }) {
  const { data: lists, error } = useLoad(() => pricingLists(), [])
  const [v, setV] = useState({
    category: j.category_source === 'manual' ? j.category_code : '',
    size: j.size_source === 'manual' ? j.size_code : '',
    vat: j.vat_source === 'manual' ? String(j.vat_exempt) : '',
    home: j.home_contract_source === 'manual' ? String(j.home_contract) : '',
  })
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState(null)
  const save = async (e) => {
    e.preventDefault()
    setBusy(true); setErr(null)
    try {
      await setProductPricing(j.sku, { category: v.category || null, size: v.size || null, vatExempt: v.vat === '' ? null : v.vat === 'true',
        homeContract: v.home === '' ? null : v.home === 'true' })
      onSaved()
    } catch (x) { setErr(x); setBusy(false) }
  }
  if (error) return <ErrorBox error={error} />
  if (!lists) return <Loading />
  const autoCat = lists.categories.find((c) => c.code === j.category_auto)?.name_ar
  const autoSize = lists.sizes.find((z) => z.code === (j.size_auto || 'std_parcel_250'))?.name_ar
  return (
    <form className="inline-edit" onSubmit={save}>
      <div className="field-row">
        <label className="field">الفئة
          <select value={v.category} onChange={(e) => setV({ ...v, category: e.target.value })}>
            <option value="">تلقائي ({autoCat})</option>
            {lists.categories.map((c) => <option key={c.code} value={c.code}>{c.name_ar}</option>)}
          </select>
        </label>
        <label className="field">حجم الشحنة
          <select value={v.size} onChange={(e) => setV({ ...v, size: e.target.value })}>
            <option value="">تلقائي ({autoSize})</option>
            {lists.sizes.map((z) => <option key={z.code} value={z.code}>{z.name_ar} — {Number(z.fee_under)} / {Number(z.fee_over)} ر.س</option>)}
          </select>
        </label>
        <label className="field">ضريبة المنتج
          <select value={v.vat} onChange={(e) => setV({ ...v, vat: e.target.value })}>
            <option value="">تلقائي (الصحة معفية)</option>
            <option value="false">خاضع 15%</option>
            <option value="true">معفي</option>
          </select>
        </label>
        <label className="field">عقد المنزل
          <select value={v.home} onChange={(e) => setV({ ...v, home: e.target.value })}>
            <option value="">حسب الفئة</option>
            <option value="true">داخل العقد (منزلي)</option>
            <option value="false">برّه العقد (جهاز بفيشة)</option>
          </select>
        </label>
      </div>
      {err && <Notice tone="bad">{err.message || String(err)}</Notice>}
      <div className="row-gap">
        <button className="btn btn-primary btn-sm" disabled={busy}>{busy ? 'جاري الحفظ…' : 'حفظ'}</button>
        <button type="button" className="btn btn-sm" onClick={onClose} disabled={busy}>إلغاء</button>
        <span className="muted small">التعديل بيتسجل في سجل التسعير، و«تلقائي» يرجّع اختيار الموقع.</span>
      </div>
    </form>
  )
}
