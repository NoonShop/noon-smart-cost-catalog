import { useState } from 'react'
import { noonContracts, saveNoonContract, deleteNoonContract, orderNoonContracts, saveListingLean } from '@api'
import { useLoad, Loading, ErrorBox, Notice, go } from '../ui.jsx'
import './NoonContracts.css'

// Settings → «عقود نون»: Shop's contracts with Noon and the categories each covers. When new products are prepared
// for Noon (the NIS sheet), their category leans to these contracts, first one first, as far as the product fits.
const ALL = '__all__'

export default function NoonContracts({ isAdmin }) {
  const loaded = useLoad(() => noonContracts(), [])
  const [fresh, setData] = useState(null)          // the answer of the last change, until the next load
  const { error, loading, reload } = loaded
  const data = fresh || loaded.data
  const [editing, setEditing] = useState(null)     // a contract being edited / added (id null = new)
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState(null)
  const [flash, setFlash] = useState('')
  if (loading && !data) return <Loading />
  if (error) return <ErrorBox error={error} onRetry={reload} />

  async function run(fn, msg) {
    setBusy(true); setErr(null); setFlash('')
    try { const d = await fn(); setData(d); setFlash(msg); return true } catch (x) { setErr(x); return false } finally { setBusy(false) }
  }
  const move = (i, d) => {
    const ids = data.contracts.map((c) => c.id); const j = i + d
    if (j < 0 || j >= ids.length) return
    ;[ids[i], ids[j]] = [ids[j], ids[i]]
    run(() => orderNoonContracts(ids), 'اتغير الترتيب')
  }

  return (
    <section className="card noon-contracts">
      <h2>عقود نون</h2>
      <p className="muted">
        لما نجهّز منتجات جديدة لنون، بنقرّب تصنيفها للعقود دي بالترتيب، على قد ما المنتج يسمح، عشان العمولة تبقى أقل والسعر أحسن.
        ولو المنتج مالوش مكان في أي عقد، بيتحط في أقرب تصنيف ليه عادي.
      </p>

      <fieldset className="nc-lean" disabled={!isAdmin || busy}>
        <legend>تصنيف المنتجات الجديدة</legend>
        <label><input type="radio" name="lean" checked={data.lean === 'contracts'} onChange={() => run(() => saveListingLean('contracts'), 'هنقرّب للعقود')} />
          قرّبه للعقود بالترتيب، ولو مالوش مكان فيها حطه في أقرب تصنيف</label>
        <label><input type="radio" name="lean" checked={data.lean === 'nearest'} onChange={() => run(() => saveListingLean('nearest'), 'هنحط كل منتج في أقرب تصنيف ليه')} />
          أقرب تصنيف للمنتج من غير ما نبص على العقود</label>
      </fieldset>

      <ErrorBox error={err} />
      {flash && <Notice>{flash}</Notice>}

      <ol className="nc-list">
        {data.contracts.map((c, i) => (
          <li key={c.id} className={c.active ? '' : 'off'}>
            <div className="nc-order" aria-label="الترتيب">
              <span className="nc-n">{i + 1}</span>
              {isAdmin && <>
                <button type="button" className="btn-link" disabled={busy || i === 0} aria-label={`طلّع ${c.name}`} onClick={() => move(i, -1)}>▲</button>
                <button type="button" className="btn-link" disabled={busy || i === data.contracts.length - 1} aria-label={`نزّل ${c.name}`} onClick={() => move(i, 1)}>▼</button>
              </>}
            </div>
            <div className="nc-body">
              <div className="nc-title">
                <b>{c.name}</b>
                {!c.active && <span className="tag">موقوف</span>}
                {c.commission_pct != null && <span className="nc-rate">عمولة {Number(c.commission_pct)}%{c.home_fixed != null ? ` + ${Number(c.home_fixed)} ر.س للقطعة` : ''}</span>}
                {c.valid_to && <span className="muted small">لحد {c.valid_to}</span>}
              </div>
              {c.note && <div className="muted small">{c.note}</div>}
              <div className="nc-scope">{c.scope.map((s, k) => <span key={k} className="chip-static">{s.family}{s.product_type ? ` ← ${s.product_type}` : ' (كله)'}</span>)}</div>
              {c.rate_from_pricing && <div className="muted small">النسبة بتتعدل من <button type="button" className="btn-link small" onClick={() => go('settings/pricing')}>التسعير</button>، وحاسبة التسعير بتستخدمها.</div>}
            </div>
            {isAdmin && (
              <div className="nc-actions">
                <button className="btn btn-sm" disabled={busy} onClick={() => setEditing({ ...c, scope: [...c.scope] })}>تعديل</button>
                <button className="btn btn-sm btn-ghost" disabled={busy}
                  onClick={() => run(() => saveNoonContract({ ...c, active: !c.active }), c.active ? `اتوقف ${c.name}` : `اتشغل ${c.name}`)}>{c.active ? 'وقّفه' : 'شغّله'}</button>
                {!c.code && <button className="btn btn-sm btn-ghost danger" disabled={busy} onClick={() => run(() => deleteNoonContract(c.id), `اتمسح ${c.name}`)}>امسح</button>}
              </div>
            )}
          </li>
        ))}
      </ol>
      {isAdmin && !editing && (
        <button className="btn nc-add" onClick={() => setEditing({ id: null, name: '', commission_pct: '', note: '', scope: [], active: true })}>+ ضيف عقد</button>
      )}
      {editing && (
        <ContractForm c={editing} classes={data.classes} busy={busy} onCancel={() => setEditing(null)}
          onSave={async (c) => { if (await run(() => saveNoonContract(c), c.id ? `اتحفظ ${c.name}` : `اتضاف ${c.name}`)) setEditing(null) }} />
      )}
    </section>
  )
}

function ContractForm({ c, classes, busy, onCancel, onSave }) {
  const [f, setF] = useState(c)
  const [fam, setFam] = useState('')
  const [type, setType] = useState(ALL)
  const families = Object.keys(classes || {}).sort()
  const add = () => {
    if (!fam) return
    const item = { family: fam, product_type: type === ALL ? null : type }
    if (f.scope.some((s) => s.family === item.family && s.product_type === item.product_type)) return
    setF({ ...f, scope: [...f.scope.filter((s) => !(item.product_type === null && s.family === fam)), item] })
    setType(ALL)
  }
  return (
    <form className="nc-form" onSubmit={(e) => { e.preventDefault(); onSave(f) }}>
      <h3>{c.id ? `تعديل ${c.name}` : 'عقد جديد'}</h3>
      <div className="nc-fields">
        <label className="field">اسم العقد<input value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} required maxLength={80} /></label>
        <label className="field">العمولة %
          <input type="number" min="0" max="100" step="0.5" value={f.commission_pct ?? ''} disabled={!!f.code}
            onChange={(e) => setF({ ...f, commission_pct: e.target.value })} />
          {f.code && <small className="muted">بتتعدل من التسعير</small>}
        </label>
        <label className="field nc-wide">ملاحظة<input value={f.note || ''} onChange={(e) => setF({ ...f, note: e.target.value })} placeholder="مثلًا: لحد آخر السنة" /></label>
      </div>
      <div className="nc-pick">
        <span className="nc-pick-label">التصنيفات اللي العقد بيغطيها</span>
        <div className="nc-scope">
          {f.scope.length === 0 && <span className="muted small">لسه مفيش؛ اختار عائلة من نون</span>}
          {f.scope.map((s, k) => (
            <span key={k} className="chip-static">{s.family}{s.product_type ? ` ← ${s.product_type}` : ' (كله)'}
              <button type="button" aria-label="شيل" onClick={() => setF({ ...f, scope: f.scope.filter((_, x) => x !== k) })}>×</button></span>
          ))}
        </div>
        <div className="nc-add-row">
          <select aria-label="العائلة" value={fam} onChange={(e) => { setFam(e.target.value); setType(ALL) }}>
            <option value="">العائلة على نون…</option>
            {families.map((x) => <option key={x} value={x}>{x}</option>)}
          </select>
          <select aria-label="نوع المنتج" value={type} disabled={!fam} onChange={(e) => setType(e.target.value)}>
            <option value={ALL}>كل الأنواع</option>
            {(classes?.[fam] || []).map((x) => <option key={x} value={x}>{x}</option>)}
          </select>
          <button type="button" className="btn btn-sm" disabled={!fam} onClick={add}>+ ضيف التصنيف</button>
        </div>
      </div>
      <div className="row-gap">
        <button className="btn btn-primary" disabled={busy || !f.name.trim() || f.scope.length === 0}>{busy ? 'بيحفظ…' : 'احفظ العقد'}</button>
        <button type="button" className="btn btn-ghost" onClick={onCancel}>إلغاء</button>
      </div>
    </form>
  )
}
