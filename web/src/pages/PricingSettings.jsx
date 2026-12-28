import { useState } from 'react'
import { pricingSettings, updatePricingSettings, pricingSettingsLog, pricingLists, setPricingContract, currentAccount } from '@api'
import { dateTime } from '../lib/format.js'
import { useLoad, Loading, ErrorBox, Notice } from '../ui.jsx'

// [key, label, hint, unit]
const FIELDS = [
  ['target_pct', 'الربح المستهدف', 'من صافي المبيعات بدون ضريبة', '%'],
  ['ads_pct', 'الإعلانات (قبل الدعم)', 'فعلي شوب أكتوبر 4.3% من المبيعات', '%'],
  ['other_pct', 'تخزين ورسوم أخرى', 'تخزين نون وتلف المرتجعات', '%'],
  ['offplatform_pct', 'مصروفات خارج المنصة', 'راتب الإعلانات وسيارة التخزين', '%'],
  ['returns_pct', 'مخصص المرتجعات', 'مرتجعات شوب حوالي 0.7% + رسوم الإرجاع', '%'],
  ['extra_storage', 'تخزين إضافي للقطعة', 'اختياري: 2.75 لكل قدم مكعب شهرياً', 'ر.س'],
  ['health_rate', 'عمولة عقد الصحة', 'شاملة التوصيل', '%'],
  ['ad_credit_pct', 'دعم إعلاني من عقدي الصحة والمنزل', 'رصيد إعلاني بنسبة من سعر العميل', '%'],
  ['home_rate', 'عمولة عقد المنزل', 'كل فئات المنزل', '%'],
  ['home_fixed', 'رسوم ثابتة للقطعة في عقد المنزل', 'بدل رسوم التوصيل، بدون ضريبة', 'ر.س'],
]
const CONTRACT_FIELDS = ['health_rate', 'ad_credit_pct', 'home_rate', 'home_fixed']
const LABEL = Object.fromEntries([...FIELDS.map(([k, l]) => [k, l]), ['home_from', 'بداية عقد المنزل'], ['home_to', 'نهاية عقد المنزل'], ['fee_vat', 'ضريبة رسوم نون كتكلفة'], ['contract', 'العقد مع نون']])

/** The calculator's percentages: everyone sees them, only the admin changes them (checked by the database too). */
export default function PricingSettings({ isAdmin }) {
  const { data, error, loading, reload } = useLoad(async () => {
    const [s, log, lists] = await Promise.all([pricingSettings(), pricingSettingsLog(), pricingLists()])
    return { s, log, lists }
  }, [])
  const [form, setForm] = useState(null)
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState(null)
  const [flash, setFlash] = useState('')
  if (loading && !data) return <section className="card"><h2>إعدادات التسعير</h2><Loading /></section>
  if (error) return <section className="card"><h2>إعدادات التسعير</h2><ErrorBox error={error} onRetry={reload} /></section>
  const s = data.s
  const f = form || { ...s }
  const hasContract = data.lists.categories.some((c) => c.contract)
  const acct = currentAccount()

  async function toggleContract() {
    const on = !hasContract
    if (!window.confirm(on
      ? `ترجّع العقد لحساب ${acct.name_ar}؟ الفئات هترجع زي ما كانت وكل الأسعار هتتحسب من جديد.`
      : `حساب ${acct.name_ar} مالوش عقد مع نون؟ كل الفئات هتتحسب بالرسوم العادية وكل الأسعار هتتحسب من جديد. (العقد بيتحفظ، وتقدر ترجّعه)`)) return
    setBusy(true); setErr(null)
    try {
      await setPricingContract(on)
      setForm(null); setFlash(on ? 'العقد رجع — كل الأسعار اتحسبت من جديد' : 'اتشال العقد — كل الأسعار اتحسبت بالرسوم العادية'); reload()
    } catch (x) { setErr(x) } finally { setBusy(false) }
  }
  const set = (k, v) => setForm({ ...f, [k]: v })

  async function save(e) {
    e.preventDefault()
    const changed = {}
    for (const [k] of FIELDS) if (Number(f[k]) !== Number(s[k])) changed[k] = Number(f[k])
    for (const k of ['home_from', 'home_to']) if (f[k] !== s[k]) changed[k] = f[k]
    if (!!f.fee_vat !== !!s.fee_vat) changed.fee_vat = !!f.fee_vat
    if (!Object.keys(changed).length) { setForm(null); return }
    for (const [k, v] of Object.entries(changed)) {
      if (typeof v === 'number' && (!Number.isFinite(v) || v < 0)) { setErr(new Error(`قيمة غير صحيحة: ${LABEL[k]}`)); return }
    }
    setBusy(true); setErr(null)
    try {
      await updatePricingSettings(changed)
      setForm(null); setFlash('تم الحفظ — كل أسعار المنتجات اتحسبت من جديد'); reload()
    } catch (x) { setErr(x) } finally { setBusy(false) }
  }

  return (
    <section className="card pricing-settings">
      <h2>إعدادات التسعير <small className="muted">(حساب {acct.name_ar})</small></h2>
      <p className="muted small">أقل سعر للعميل (شامل الضريبة) يحقق الربح المستهدف بعد العمولة والتوصيل والإعلانات والتخزين والمرتجعات، لكل منتجات حساب {acct.name_ar}. {isAdmin ? 'أي تغيير بيعيد حساب كل المنتجات وبيتسجل.' : 'المدير بس اللي يقدر يغيّرها.'}</p>
      {flash && <Notice>{flash}</Notice>}
      <div className={hasContract ? 'contract-line on' : 'contract-line'}>
        <div>
          <b>{hasContract ? `حساب ${acct.name_ar} عليه عقد مع نون` : `حساب ${acct.name_ar} مالوش عقد مع نون`}</b>
          <small className="muted">{hasContract ? 'فئات العقد بتتحسب بعمولة العقد، والباقي بالرسوم العادية.' : 'كل الفئات بتتحسب بعمولة نون العادية ورسوم التوصيل حسب الحجم.'}</small>
        </div>
        {isAdmin && <button type="button" className="btn btn-sm" disabled={busy} onClick={toggleContract}>{hasContract ? 'شيل العقد' : 'رجّع العقد'}</button>}
      </div>
      <form onSubmit={save}>
        <div className="settings-grid">
          {FIELDS.filter(([k]) => hasContract || !CONTRACT_FIELDS.includes(k)).map(([k, label, hint, unit]) => (
            <label key={k} className="field">{label} <small className="muted">({unit})</small>
              <input type="number" step="0.01" min="0" dir="ltr" value={f[k] ?? ''} disabled={!isAdmin || busy} onChange={(e) => set(k, e.target.value)} />
              <small className="muted">{hint}</small>
            </label>
          ))}
          {hasContract && <>
          <label className="field">عقد المنزل ساري من
            <input type="date" value={f.home_from || ''} disabled={!isAdmin || busy} onChange={(e) => set('home_from', e.target.value)} />
          </label>
          <label className="field">لحد (اليوم ده مش داخل)
            <input type="date" value={f.home_to || ''} disabled={!isAdmin || busy} onChange={(e) => set('home_to', e.target.value)} />
            <small className="muted">بعدها فئات المنزل بتتحسب بالرسوم العادية تلقائي</small>
          </label>
          </>}
        </div>
        <label className="field toggle-line">
          <span><input type="checkbox" checked={!!f.fee_vat} disabled={!isAdmin || busy} onChange={(e) => set('fee_vat', e.target.checked)} /> احتساب ضريبة 15% على رسوم نون كتكلفة</span>
          <small className="muted">اتركها غير مفعلة: ضريبة الرسوم بتتخصم من الضريبة المستحقة في الإقرار، فمش تكلفة.</small>
        </label>
        <ErrorBox error={err} />
        {isAdmin && (
          <div className="row-gap">
            <button className="btn btn-primary btn-sm" disabled={busy || !form}>{busy ? 'جاري الحفظ وإعادة الحساب…' : 'حفظ'}</button>
            {form && <button type="button" className="btn btn-sm" disabled={busy} onClick={() => { setForm(null); setErr(null) }}>إلغاء</button>}
          </div>
        )}
      </form>

      <details className="mt">
        <summary>جدول العمولات وأحجام الشحن (زي الحاسبة)</summary>
        <div className="grid-2-tables">
          <table className="table table-compact">
            <thead><tr><th>الفئة</th><th>العمولة</th><th>العقد</th></tr></thead>
            <tbody>
              {data.lists.categories.map((c) => (
                <tr key={c.code}><td>{c.name_ar}</td>
                  <td>{c.rate_limit === null ? `${Number(c.rate_low)}%` : `${Number(c.rate_low)}% ${c.portion ? 'حتى' : 'لحد'} ${Number(c.rate_limit)} ر.س، و${Number(c.rate_high)}% ${c.portion ? 'على الزيادة' : 'فوقها'}`}</td>
                  <td>{c.contract === 'health' ? 'عقد الصحة' : c.contract === 'home' ? 'عقد المنزل' : '—'}</td></tr>
              ))}
            </tbody>
          </table>
          <table className="table table-compact">
            <thead><tr><th>حجم الشحنة</th><th>أقل من 25</th><th>25 فأكثر</th></tr></thead>
            <tbody>
              {data.lists.sizes.map((z) => <tr key={z.code}><td>{z.name_ar}</td><td>{Number(z.fee_under)}</td><td>{Number(z.fee_over)}</td></tr>)}
            </tbody>
          </table>
        </div>
      </details>

      {data.log.length > 0 && (
        <details className="mt">
          <summary>سجل التغييرات ({data.log.length})</summary>
          <ul className="small">
            {data.log.map((l) => <li key={l.id}>{dateTime(l.changed_at)} — {LABEL[l.field] || l.field}: {l.old_value} ← {l.new_value}</li>)}
          </ul>
        </details>
      )}
    </section>
  )
}
