import { useEffect, useRef, useState } from 'react'
import { searchProducts } from '@api'
import { plain } from '../lib/format.js'
import { go } from '../ui.jsx'

const timeFmt = new Intl.DateTimeFormat('ar-EG-u-nu-latn', { hour: 'numeric', minute: '2-digit', timeZone: 'Africa/Cairo' })

// The bar on top of every page: where you are, one search for products and pages (Ctrl+K), Noon's last sync, you.
export default function TopBar({ crumb, pages, counts, profile }) {
  const at = counts?.noon_at ? new Date(counts.noon_at) : null
  const fresh = at && Date.now() - at.getTime() < 26 * 3600 * 1000
  const name = profile.full_name || profile.email || ''
  const initials = name.trim().split(/\s+/).slice(0, 2).map((w) => w[0]).join('')
  return (
    <header className="topbar">
      <div className="tb-crumb">
        {crumb.group && <span className="muted">{crumb.group} / </span>}<b>{crumb.label}</b>
      </div>
      <GlobalSearch pages={pages} />
      {at && (
        <span className={`tb-sync ${fresh ? 'ok' : 'warn'}`} title={fresh ? 'آخر مزامنة كاملة مع نون' : 'آخر مزامنة ناجحة مع نون من أكتر من يوم'}>
          <i aria-hidden="true" />مزامنة نون {timeFmt.format(at)}
        </span>
      )}
      <span className="tb-av" title={name}>{initials || '؟'}</span>
    </header>
  )
}

function GlobalSearch({ pages }) {
  const [q, setQ] = useState('')
  const [open, setOpen] = useState(false)
  const [prods, setProds] = useState({ rows: [], count: 0, busy: false })
  const [hi, setHi] = useState(0)
  const box = useRef(null)
  const input = useRef(null)
  const seq = useRef(0)

  useEffect(() => {   // Ctrl+K / Cmd+K anywhere
    const on = (e) => {
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'k') { e.preventDefault(); input.current?.focus(); setOpen(true) }
    }
    const close = (e) => { if (box.current && !box.current.contains(e.target)) setOpen(false) }
    window.addEventListener('keydown', on)
    document.addEventListener('mousedown', close)
    return () => { window.removeEventListener('keydown', on); document.removeEventListener('mousedown', close) }
  }, [])
  useEffect(() => {
    const t = q.trim()
    if (t.length < 2) { setProds({ rows: [], count: 0, busy: false }); return undefined }
    const n = ++seq.current
    setProds((p) => ({ ...p, busy: true }))
    const timer = setTimeout(async () => {
      try {
        const { rows, count } = await searchProducts({ q: t }, { pageSize: 8 })
        if (n === seq.current) { setProds({ rows, count, busy: false }); setHi(0) }
      } catch { if (n === seq.current) setProds({ rows: [], count: 0, busy: false }) }
    }, 250)
    return () => clearTimeout(timer)
  }, [q])

  const t = q.trim()
  const pageHits = t ? pages.filter((p) => p.label.includes(t)) : []
  const items = [
    ...pageHits.map((p) => ({ key: 'p' + p.path, kind: 'page', label: p.label, icon: p.icon, to: p.path })),
    ...prods.rows.map((p) => ({ key: 's' + p.id, kind: 'product', label: p.product_name || p.sku, p, to: `product/${encodeURIComponent(p.sku)}` })),
  ]
  const pick = (it) => { setOpen(false); setQ(''); input.current?.blur(); go(it.to) }
  const onKey = (e) => {
    if (e.key === 'Escape') { setOpen(false); input.current?.blur(); return }
    if (!items.length) return
    if (e.key === 'ArrowDown') { e.preventDefault(); setHi((hi + 1) % items.length) }
    if (e.key === 'ArrowUp') { e.preventDefault(); setHi((hi - 1 + items.length) % items.length) }
    if (e.key === 'Enter') { e.preventDefault(); pick(items[Math.min(hi, items.length - 1)]) }
  }
  const show = open && t.length > 0

  return (
    <div className="tb-search" ref={box}>
      <span className="tb-ico" aria-hidden="true">⌕</span>
      <input ref={input} type="search" value={q} placeholder="ابحث عن منتج (SKU، باركود، اسم) أو صفحة…" aria-label="بحث في الموقع"
        autoComplete="off" onFocus={() => setOpen(true)} onChange={(e) => { setQ(e.target.value); setOpen(true); setHi(0) }} onKeyDown={onKey} />
      <kbd className="tb-kbd">Ctrl K</kbd>
      {show && (
        <div className="tb-list" role="listbox">
          {pageHits.length > 0 && <div className="tb-sec">صفحات</div>}
          {items.map((it, i) => (
            <div key={it.key}>
              {it.kind === 'product' && i === pageHits.length && <div className="tb-sec">منتجات {prods.count > prods.rows.length && <span className="muted">({prods.count})</span>}</div>}
              <button type="button" role="option" aria-selected={i === hi} className={`tb-item ${i === hi ? 'hi' : ''}`}
                onMouseEnter={() => setHi(i)} onClick={() => pick(it)}>
                {it.kind === 'page'
                  ? <><span className="tb-pi" aria-hidden="true">{it.icon}</span><span>{it.label}</span></>
                  : <span className="tb-prod"><span className="tb-pname">{it.label}</span>
                      <span className="small muted"><span dir="ltr">{it.p.sku}</span>{it.p.barcode && <> · <span dir="ltr">{it.p.barcode}</span></>}
                        {it.p.final_cost !== null && it.p.final_cost !== undefined && <> · تكلفة {plain(it.p.final_cost)}</>}</span></span>}
              </button>
            </div>
          ))}
          {prods.busy && <div className="tb-empty muted small">بيدور في المنتجات…</div>}
          {!prods.busy && !items.length && <div className="tb-empty muted">{t.length < 2 ? 'اكتب حرفين على الأقل للبحث في المنتجات' : 'مفيش نتيجة'}</div>}
        </div>
      )}
    </div>
  )
}
