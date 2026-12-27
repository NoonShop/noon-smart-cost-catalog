import { useEffect, useMemo, useRef, useState } from 'react'
import { productPricing, pricingSettings, skusForBarcode } from '@api'
import { money } from '../lib/format.js'
import { paramsOf, calc, solve, displayPrice, isLosing } from '../lib/pricing.js'
import './PriceCalc.css'

// The pricing calculator, a click away on every page: a round button at the bottom left opens it over the page
// (the page stays as it is). With a SKU or barcode it uses that product's cost, category and contract (same as the
// product page); without one it prices a cost by hand on شوب's contract (flat commission, no VAT on medical items).
const pc = (x) => (Number.isFinite(x) ? `${(x * 100).toFixed(1)}%` : '—')
const num = (v) => (v === '' || v === null || v === undefined ? null : Number(String(v).replace(',', '.')))

export default function PriceCalc() {
  const [open, setOpen] = useState(false)
  const btn = useRef(null)
  useEffect(() => {
    if (!open) return undefined
    const esc = (e) => { if (e.key === 'Escape') { setOpen(false); btn.current?.focus() } }
    window.addEventListener('keydown', esc)
    return () => window.removeEventListener('keydown', esc)
  }, [open])
  return (
    <>
      <button ref={btn} type="button" className={`pcalc-fab ${open ? 'on' : ''}`} onClick={() => setOpen((v) => !v)}
        aria-expanded={open} aria-label="حاسبة التسعير" title="حاسبة التسعير">
        <svg viewBox="0 0 24 24" width="24" height="24" aria-hidden="true"><rect x="5" y="3" width="14" height="18" rx="2.5" fill="none" stroke="currentColor" strokeWidth="1.8" />
          <rect x="8" y="6" width="8" height="3.5" rx="0.8" fill="currentColor" />
          <circle cx="9" cy="13" r="1.1" fill="currentColor" /><circle cx="12" cy="13" r="1.1" fill="currentColor" /><circle cx="15" cy="13" r="1.1" fill="currentColor" />
          <circle cx="9" cy="17" r="1.1" fill="currentColor" /><circle cx="12" cy="17" r="1.1" fill="currentColor" /><circle cx="15" cy="17" r="1.1" fill="currentColor" /></svg>
      </button>
      {open && <Panel onClose={() => { setOpen(false); btn.current?.focus() }} />}
    </>
  )
}

function Panel({ onClose }) {
  const [code, setCode] = useState('')
  const [prod, setProd] = useState(null)       // product_pricing of the SKU typed, or null = by hand
  const [settings, setSettings] = useState(null)
  const [err, setErr] = useState('')
  const [busy, setBusy] = useState(false)
  const [cost, setCost] = useState('')
  const [target, setTarget] = useState('')
  const [price, setPrice] = useState('')
  const first = useRef(null)

  useEffect(() => { first.current?.focus() }, [])
  useEffect(() => {
    let alive = true
    pricingSettings().then((s) => {
      if (!alive) return
      setSettings(s)
      setTarget((t) => (t === '' && s?.target_pct != null ? String(Number(s.target_pct)) : t))
    }).catch(() => {})
    return () => { alive = false }
  }, [])

  async function load(e) {
    e?.preventDefault()
    const c = code.trim()
    setErr('')
    if (!c) { setProd(null); return }
    setBusy(true)
    try {
      let sku = c
      if (/^\d{5,}$/.test(c.replace(/\s+/g, ''))) {
        const found = await skusForBarcode(c)
        if (!found.length) throw new Error('مالقيناش منتج بالباركود ده')
        sku = found[0]
      }
      const j = await productPricing(sku)
      if (!j) throw new Error('مالقيناش منتج بالـ SKU ده')
      setProd({ ...j, sku })
      setCost(j.cost != null ? String(Number(j.cost)) : '')
      setPrice(j.noon_price != null && Number(j.noon_price) > 0 ? String(Number(j.noon_price)) : '')
      if (j.settings?.target_pct != null) setTarget(String(Number(j.settings.target_pct)))
    } catch (x) {
      setErr(x.message || 'حصلت مشكلة')
      setProd(null)
    } finally { setBusy(false) }
  }
  function byHand() { setProd(null); setCode(''); setErr('') }

  // the calculator's inputs: the product's own (category, size, VAT, contract) or شوب's contract by hand
  const base = useMemo(() => prod || (settings ? { settings, contract: 'health', vat_exempt: true } : null), [prod, settings])
  const p = useMemo(() => {
    const c = num(cost); const t = num(target)
    if (!base || c === null || !Number.isFinite(c) || c < 0) return null
    return paramsOf(base, { cost: c, target: t !== null && Number.isFinite(t) ? t / 100 : undefined })
  }, [base, cost, target])
  const best = useMemo(() => (p ? solve(p) : null), [p])
  const shown = useMemo(() => (p && best ? displayPrice(best.S, p) : null), [p, best])
  const even = useMemo(() => (p ? solve({ ...p, target: 0.01 }) : null), [p])
  const S = num(price)
  const at = p && S > 0 ? calc(S, p) : null

  return (
    <section className="pcalc" role="dialog" aria-label="حاسبة التسعير">
      <header className="pcalc-head">
        <h2>حاسبة التسعير</h2>
        <button type="button" className="pcalc-x" onClick={onClose} aria-label="اقفل">×</button>
      </header>

      <form className="pcalc-code" onSubmit={load}>
        <input ref={first} type="search" value={code} onChange={(e) => setCode(e.target.value)} dir="ltr"
          placeholder="SKU أو باركود (اختياري)" aria-label="SKU أو باركود" />
        <button type="submit" className="btn btn-sm" disabled={busy}>{busy ? '…' : 'هات'}</button>
      </form>
      {err && <div className="pcalc-err">{err}</div>}
      {prod ? (
        <div className="pcalc-prod">
          <b dir="ltr">{prod.sku}</b>{prod.product_name ? ` — ${prod.product_name}` : ''}
          <div className="muted small">{prod.category_name}{prod.contract === 'health' ? ' · عقد الصحة' : prod.contract === 'home' ? ' · عقد المنزل' : ' · رسوم نون العادية'}
            {prod.vat_exempt ? ' · معفي من الضريبة' : ' · ضريبة 15%'} <button type="button" className="linkish" onClick={byHand}>احسب بإيدك</button></div>
        </div>
      ) : (
        <div className="muted small pcalc-prod">بإيدك: عقد شوب{settings ? ` (عمولة ${Number(settings.health_rate)}%)` : ''}، من غير ضريبة، والإعلانات والتخزين وباقي الرسوم من إعدادات التسعير.</div>
      )}

      <div className="pcalc-fields">
        <label>التكلفة<input inputMode="decimal" value={cost} onChange={(e) => setCost(e.target.value)} placeholder="0.00" dir="ltr" /></label>
        <label>الربح المستهدف %<input inputMode="decimal" value={target} onChange={(e) => setTarget(e.target.value)} dir="ltr" /></label>
        <label>سعر البيع (اختياري)<input inputMode="decimal" value={price} onChange={(e) => setPrice(e.target.value)} placeholder="جرّب سعر" dir="ltr" /></label>
      </div>

      {!p ? <p className="muted small">اكتب التكلفة.</p> : (
        <>
          <div className="pcalc-boxes">
            <div className="pcalc-box main">
              <span>أقل سعر يحقق {pc(p.target)}</span>
              <b>{best ? money(best.S) : '—'}</b>
              {shown && <small>للعرض: <b>{money(shown)}</b></small>}
            </div>
            <div className="pcalc-box">
              <span>سعر التعادل (هامش 1%)</span>
              <b>{even ? money(even.S) : '—'}</b>
            </div>
          </div>
          {at && (
            <div className={`pcalc-at ${isLosing(at.margin) ? 'bad' : 'ok'}`}>
              <div className="pcalc-at-top">بسعر {money(at.S)}: ربح <b>{money(at.profit)}</b> · هامش <b>{pc(at.margin)}</b>
                {isLosing(at.margin) ? ' — بيخسر' : at.ok ? ' — يحقق الهدف' : ' — أقل من الهدف'}</div>
              <dl className="pcalc-break">
                <dt>عمولة نون ({at.rate}%)</dt><dd>{money(at.referral)}</dd>
                {at.fbn > 0 && <><dt>توصيل FBN</dt><dd>{money(at.fbn)}</dd></>}
                {at.stor > 0 && <><dt>تخزين إضافي</dt><dd>{money(at.stor)}</dd></>}
                {at.feeVat > 0 && <><dt>ضريبة الرسوم</dt><dd>{money(at.feeVat)}</dd></>}
                <dt>الإعلانات</dt><dd>{money(at.adsAmt - at.creditAmt)}</dd>
                <dt>مصاريف تانية ومرتجعات</dt><dd>{money(at.othAmt + at.offAmt + at.retAmt)}</dd>
                {at.productVat > 0 && <><dt>ضريبة المنتج</dt><dd>{money(at.productVat)}</dd></>}
                <dt>التكلفة</dt><dd>{money(p.cost)}</dd>
              </dl>
            </div>
          )}
        </>
      )}
    </section>
  )
}
