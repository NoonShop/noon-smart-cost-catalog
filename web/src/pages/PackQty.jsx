import { useMemo, useState } from 'react'
import { packQtyList, packQtyDecide } from '@api'
import { money } from '../lib/format.js'
import { useLoad, Loading, ErrorBox, Notice, Empty, go, can } from '../ui.jsx'
import './ProductsCheck.css'
import { useKept } from '../lib/kept.js'

// «عدد القطع»: pieces read from Noon's name. Clear cases were applied already; the unclear ones wait here.
// Whatever is decided here is pinned: nothing automatic changes it afterwards.
const highlight = (name, tokens) => {
  if (!name || !tokens?.length) return name
  const esc = tokens.map((t) => t.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')).join('|')
  return name.split(new RegExp(`(${esc})`, 'gi')).map((part, i) => (i % 2 ? <mark key={i}>{part}</mark> : part))
}

export default function PackQty({ profile }) {
  const { data, error, loading, reload } = useLoad(() => packQtyList(), [])
  const [tab, setTab] = useKept('PackQty.tab', 'pending')
  const [qty, setQty] = useState({})
  const [picked, setPicked] = useState(() => new Set())
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState(null)
  const [flash, setFlash] = useState('')
  const canEdit = can(profile, 'edit_quantity_discount')
  const rows = useMemo(() => (data ? (tab === 'pending' ? data.pending : data.from_name) : []), [data, tab])

  if (loading && !data) return <Loading />
  if (error) return <ErrorBox error={error} onRetry={reload} />

  const valueOf = (r) => Number(qty[r.product_id] ?? (tab === 'pending' ? r.suggested : r.quantity))
  async function decide(list, action) {
    setBusy(true); setErr(null); setFlash('')
    try {
      // one call per distinct number (the typed numbers can differ row to row)
      const groups = new Map()
      for (const r of list) { const q = action === 'keep' ? null : valueOf(r); const k = String(q); groups.set(k, [...(groups.get(k) || []), r.product_id]) }
      for (const [k, ids] of groups) await packQtyDecide(ids, action, k === 'null' ? null : Number(k))
      setFlash(action === 'keep' ? `اتثبت ${list.length} منتج على عددهم الحالي` : `اتحدث عدد القطع لـ ${list.length} منتج واتثبت، والتكلفة والأسعار اتحسبت من جديد`)
      setPicked(new Set()); setQty({}); reload()
    } catch (x) { setErr(x) } finally { setBusy(false) }
  }
  const chosen = rows.filter((r) => picked.has(r.product_id))
  const allOn = rows.length > 0 && rows.every((r) => picked.has(r.product_id))

  return (
    <section className="pack-qty">
      <p className="muted">
        بنقرأ عدد القطع من اسم المنتج على نون ونقارنه باسمه في Odoo: الرقم اللي موجود في الاتنين هو اللي جوه العبوة، والرقم الزيادة في نون بس هو عدد العبوات.
        الواضح اتحدث لوحده، والملخبط مستنيك هنا. أي رقم تعتمده بيتثبت.
      </p>
      <div className="chips">
        <button className={tab === 'pending' ? 'chip active' : 'chip'} onClick={() => { setTab('pending'); setPicked(new Set()) }}>محتاج قرارك {data.pending.length}</button>
        <button className={tab === 'from_name' ? 'chip active' : 'chip'} onClick={() => { setTab('from_name'); setPicked(new Set()) }}>اتحدث لوحده من الاسم {data.from_name.length}</button>
        <span className="muted pq-pinned">📌 {data.pinned} مثبت يدوي</span>
      </div>
      <ErrorBox error={err} />
      {flash && <Notice>{flash}</Notice>}
      {rows.length === 0 ? <Empty>{tab === 'pending' ? 'مفيش منتجات محتاجة قرار في عدد القطع 🎉' : 'مفيش منتجات اتحدث عددها من الاسم.'}</Empty> : (
        <>
          {canEdit && (
            <div className="pc-bar">
              <span className="muted">{chosen.length ? `اخترت ${chosen.length}` : `${rows.length} منتج`}</span>
              <div className="row-gap">
                <button className="btn btn-sm btn-primary" disabled={busy || !chosen.length} onClick={() => decide(chosen, 'apply')}>
                  {tab === 'pending' ? 'اعتمد العدد للمختار' : 'ثبّت العدد للمختار'}
                </button>
                {tab === 'pending' && <button className="btn btn-sm" disabled={busy || !chosen.length} onClick={() => decide(chosen, 'keep')}>سيبهم على عددهم</button>}
              </div>
            </div>
          )}
          <div className="table-wrap">
            <table className="table pq-table">
              <thead><tr>
                {canEdit && <th><input type="checkbox" aria-label="اختار الكل" checked={allOn} onChange={() => setPicked(allOn ? new Set() : new Set(rows.map((r) => r.product_id)))} /></th>}
                <th>الاسم على نون</th><th>الاسم في Odoo</th><th>{tab === 'pending' ? 'ليه مش واضح' : 'اتقرا من'}</th>
                <th>الحالي</th><th>{tab === 'pending' ? 'المقترح' : 'العدد'}</th><th>التكلفة بالعدد ده</th>{canEdit && <th />}
              </tr></thead>
              <tbody>
                {rows.map((r) => {
                  const v = valueOf(r)
                  const cost = r.unit_price != null ? Number(r.unit_price) * v : null
                  return (
                    <tr key={r.product_id} data-sku={r.sku}>
                      {canEdit && <td><input type="checkbox" aria-label={`اختار ${r.sku}`} checked={picked.has(r.product_id)}
                        onChange={() => setPicked((s) => { const x = new Set(s); x.has(r.product_id) ? x.delete(r.product_id) : x.add(r.product_id); return x })} /></td>}
                      <td className="pq-name">
                        <span dir="auto">{highlight(r.name, r.tokens || (r.note ? [r.note.replace('من اسم نون: ', '').split('، ')].flat() : []))}</span>
                        <button type="button" className="btn-link small" onClick={() => go(`product/${encodeURIComponent(r.sku)}`)} dir="ltr">{r.sku}</button>
                      </td>
                      <td dir="auto">{r.odoo_name || <span className="muted">—</span>}</td>
                      <td className="small">{tab === 'pending' ? r.why : (r.note || '').replace('من اسم نون: ', '')}</td>
                      <td className="num">{r.quantity}</td>
                      <td>{canEdit
                        ? <input type="number" min="1" max="1000" className="pq-input" aria-label={`عدد القطع ${r.sku}`} value={qty[r.product_id] ?? (tab === 'pending' ? r.suggested : r.quantity)}
                            onChange={(e) => setQty({ ...qty, [r.product_id]: e.target.value })} />
                        : v}</td>
                      <td className="num">{cost != null ? money(cost) : '—'}</td>
                      {canEdit && (
                        <td className="pq-actions">
                          <button className="btn btn-sm" disabled={busy || !(v >= 1)} onClick={() => decide([r], 'apply')}>{tab === 'pending' ? 'اعتمد' : 'ثبّت'}</button>
                          {tab === 'pending' && <button className="btn btn-sm btn-ghost" disabled={busy} onClick={() => decide([r], 'keep')}>سيبه {r.quantity}</button>}
                        </td>
                      )}
                    </tr>
                  )
                })}
              </tbody>
            </table>
          </div>
        </>
      )}
    </section>
  )
}
