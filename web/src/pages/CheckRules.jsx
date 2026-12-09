import { useState } from 'react'
import { checkRules, saveCheckRules } from '@api'
import { useLoad, Loading, ErrorBox, Notice } from '../ui.jsx'
import './ProductsCheck.css'

// «فحص المنتجات» numbers: everyone sees them, only the admin changes them (checked by the database too).
const GROUPS = [
  ['سرعة البيع مقابل المخزون', [
    ['good_days', 'كويس لو المخزون يخلص في', 'يوم أو أقل'],
    ['slow_days', 'بطيء لحد', 'يوم، وبعدها بطيء جدًا'],
    ['low_days', 'المخزون قرب يخلص لو يكفي', 'يوم أو أقل'],
  ]],
  ['المخزون الجديد', [
    ['new_days', 'مخزون جديد لو واصل من أقل من', 'يوم (مش بنحكم عليه بالسرعة)'],
    ['early_days', 'تنبيه لو عدى', 'يوم من غير ولا بيعة'],
  ]],
  ['السعر المقترح', [
    ['cut_slow', 'لو بطيء ننزل الهامش', '%'],
    ['cut_very_slow', 'لو بطيء جدًا أو مابيبيعش ننزله', '%'],
    ['min_margin', 'أقل هامش نقترحه', '%'],
  ]],
]

export default function CheckRules({ isAdmin }) {
  const { data, error, loading, reload } = useLoad(() => checkRules(), [])
  const [form, setForm] = useState(null)
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState(null)
  const [flash, setFlash] = useState('')
  if (loading && !data) return <section className="card"><h2>قواعد فحص المنتجات</h2><Loading /></section>
  if (error) return <section className="card"><h2>قواعد فحص المنتجات</h2><ErrorBox error={error} onRetry={reload} /></section>
  const f = form || data
  const dirty = form && Object.keys(form).some((k) => Number(form[k]) !== Number(data[k]))

  async function save(e) {
    e.preventDefault(); setBusy(true); setErr(null); setFlash('')
    try {
      const changed = Object.fromEntries(Object.keys(f).filter((k) => Number(f[k]) !== Number(data[k])).map((k) => [k, Number(f[k])]))
      await saveCheckRules(changed); setForm(null); setFlash('اتحفظت القواعد، وفحص المنتجات هيمشي عليها من دلوقتي'); reload()
    } catch (x) { setErr(x) } finally { setBusy(false) }
  }

  return (
    <section className="card check-rules">
      <h2>قواعد فحص المنتجات</h2>
      <p className="muted">الأرقام اللي صفحة «فحص المنتجات» بتحكم بيها على كل منتج.{!isAdmin && ' المدير بس اللي يقدر يغيرها.'}</p>
      <form onSubmit={save}>
        {GROUPS.map(([title, fields]) => (
          <fieldset key={title} className="cr-group">
            <legend>{title}</legend>
            {fields.map(([k, label, unit]) => (
              <label key={k} className="cr-row">
                <span>{label}</span>
                <input type="number" min="0" max="365" step="1" value={f[k] ?? ''} disabled={!isAdmin}
                  onChange={(e) => setForm({ ...f, [k]: e.target.value })} />
                <small>{unit}</small>
              </label>
            ))}
          </fieldset>
        ))}
        {isAdmin && (
          <div className="row-gap">
            <button className="btn btn-primary" disabled={busy || !dirty}>{busy ? 'بيحفظ…' : 'احفظ القواعد'}</button>
            {dirty && <button type="button" className="btn btn-ghost" onClick={() => setForm(null)}>رجّع زي ما كانت</button>}
          </div>
        )}
      </form>
      <ErrorBox error={err} />
      {flash && <Notice>{flash}</Notice>}
    </section>
  )
}
