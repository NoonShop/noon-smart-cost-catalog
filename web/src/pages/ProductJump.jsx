import { useEffect, useRef, useState } from 'react'
import { searchProducts } from '@api'
import { plain } from '../lib/format.js'
import { go } from '../ui.jsx'

// A search box at the top of every product page: type a SKU, barcode or name and open another product
// without going back to the catalog. One exact match opens on Enter; several (a barcode on many SKUs) are listed to pick from.
export default function ProductJump({ current }) {
  const [q, setQ] = useState('')
  const [res, setRes] = useState(null)       // null = closed
  const [busy, setBusy] = useState(false)
  const [hi, setHi] = useState(0)
  const box = useRef(null)
  const seq = useRef(0)

  useEffect(() => { setQ(''); setRes(null) }, [current])
  useEffect(() => {
    const t = q.trim()
    if (t.length < 2) { setRes(null); return undefined }
    const n = ++seq.current
    const timer = setTimeout(async () => {
      setBusy(true)
      try {
        const { rows, count } = await searchProducts({ q: t }, { pageSize: 12 })
        if (n === seq.current) { setRes({ rows, count, q: t }); setHi(0) }
      } catch (e) { if (n === seq.current) setRes({ rows: [], count: 0, q: t, error: e.message }) }
      finally { if (n === seq.current) setBusy(false) }
    }, 250)
    return () => clearTimeout(timer)
  }, [q])
  useEffect(() => {
    const close = (e) => { if (box.current && !box.current.contains(e.target)) setRes(null) }
    document.addEventListener('mousedown', close)
    return () => document.removeEventListener('mousedown', close)
  }, [])

  const open = (sku) => { setRes(null); setQ(''); go(`product/${encodeURIComponent(sku)}`) }
  const rows = res?.rows || []
  const exact = rows.filter((p) => [p.sku, p.partner_sku, p.barcode].some((v) => v && v.toLowerCase() === res.q.toLowerCase()))
  const onKey = (e) => {
    if (e.key === 'Escape') { setRes(null); return }
    if (!rows.length) return
    if (e.key === 'ArrowDown') { e.preventDefault(); setHi((hi + 1) % rows.length) }
    if (e.key === 'ArrowUp') { e.preventDefault(); setHi((hi - 1 + rows.length) % rows.length) }
    if (e.key === 'Enter') { e.preventDefault(); open(exact.length === 1 ? exact[0].sku : rows[hi].sku) }
  }

  return (
    <div className="pjump" ref={box}>
      <input type="search" value={q} onChange={(e) => setQ(e.target.value)} onKeyDown={onKey}
        placeholder="افتح منتج تاني: SKU أو باركود أو اسم…" aria-label="بحث عن منتج" autoComplete="off" />
      {busy && <span className="pjump-busy muted small">بيدور…</span>}
      {res && (
        <div className="pjump-list" role="listbox">
          {res.error && <div className="pjump-empty bad-text">{res.error}</div>}
          {!res.error && !rows.length && <div className="pjump-empty muted">مفيش منتج بالبحث ده.</div>}
          {exact.length > 1 && <div className="pjump-hint">«{res.q}» عليه {exact.length} منتجات — اختار واحد:</div>}
          {rows.map((p, i) => (
            <button type="button" key={p.id} role="option" aria-selected={i === hi}
              className={`pjump-item ${i === hi ? 'hi' : ''} ${p.sku === current ? 'cur' : ''}`}
              onMouseEnter={() => setHi(i)} onClick={() => open(p.sku)}>
              <span className="pjump-name">{p.product_name || p.sku}{p.sku === current && <span className="muted small"> (المفتوح دلوقتي)</span>}</span>
              <span className="pjump-meta small muted">
                <span dir="ltr">{p.sku}</span>{p.barcode && <> · <span dir="ltr">{p.barcode}</span></>} · {p.quantity} قطعة
                {p.final_cost !== null && p.final_cost !== undefined && <> · تكلفة {plain(p.final_cost)}</>}
              </span>
            </button>
          ))}
          {res.count > rows.length && <div className="pjump-empty muted small">فيه {res.count} نتيجة — اكتب أكتر عشان تضيّق البحث.</div>}
        </div>
      )}
    </div>
  )
}
