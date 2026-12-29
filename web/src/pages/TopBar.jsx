import { useEffect, useRef, useState } from 'react'
import { searchProducts, auth } from '@api'
import { plain, ROLE } from '../lib/format.js'
import { go } from '../ui.jsx'

const timeFmt = new Intl.DateTimeFormat('ar-EG-u-nu-latn', { hour: 'numeric', minute: '2-digit', timeZone: 'Africa/Cairo' })

// The bar on top of every page.
// Right: what a page puts there once you scroll (the product page: name, price, profit) — #tb-slot.
// Then the Noon account picker (شوب، ستوركو، ميجا…) for whoever has more than one.
// Middle: one search for products and pages (Ctrl+K) — hidden while the page's own search box is on screen.
// Left: Noon's last sync (hidden once you scroll, to make room), the notifications bell, and you (always: your info, settings, sign out).
export default function TopBar({ route, pages, counts, profile, accounts = null, bell = null }) {
  const at = counts?.noon_at ? new Date(counts.noon_at) : null
  const fresh = at && Date.now() - at.getTime() < 26 * 3600 * 1000
  const scrolled = useScrolled()
  const pageSearch = usePageSearchVisible(route)
  const [force, setForce] = useState(false)   // Ctrl+K brings the box even while the page's own search shows
  useEffect(() => {
    const on = (e) => { if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'k') { e.preventDefault(); setForce(true) } }
    window.addEventListener('keydown', on)
    return () => window.removeEventListener('keydown', on)
  }, [])
  useEffect(() => { setForce(false) }, [route])
  return (
    <header className={`topbar ${scrolled ? 'scrolled' : ''}`}>
      <div id="tb-slot" className="tb-slot" />
      {accounts}
      {(!pageSearch || force) && <GlobalSearch pages={pages} autoFocus={force} onDone={() => setForce(false)} />}
      {at && !scrolled && (
        <span className={`tb-sync ${fresh ? 'ok' : 'warn'}`} title={fresh ? 'آخر مزامنة كاملة مع نون' : 'آخر مزامنة ناجحة مع نون من أكتر من يوم'}>
          <i aria-hidden="true" />مزامنة نون {timeFmt.format(at)}
        </span>
      )}
      {bell}
      <UserMenu profile={profile} />
    </header>
  )
}

function useScrolled() {
  const [s, setS] = useState(false)
  useEffect(() => {
    const on = () => setS(window.scrollY > 40)
    on()
    window.addEventListener('scroll', on, { passive: true })
    return () => window.removeEventListener('scroll', on)
  }, [])
  return s
}

// true while a search box of the page itself is on screen (the catalog's quick filter, the product page's box…)
function usePageSearchVisible(route) {
  const [vis, setVis] = useState(false)
  useEffect(() => {
    let io = null; let el = null
    const find = () => {
      const next = document.querySelector('main.content input[type=search]')
      if (next === el) return
      if (io) io.disconnect()
      el = next
      if (!el || typeof IntersectionObserver === 'undefined') { setVis(false); return }
      io = new IntersectionObserver(([e]) => setVis(e.isIntersecting), { rootMargin: '-56px 0px 0px 0px' })
      io.observe(el)
    }
    find()
    const main = document.querySelector('main.content')
    const mo = main ? new MutationObserver(find) : null
    if (mo) mo.observe(main, { childList: true, subtree: true })
    return () => { if (io) io.disconnect(); if (mo) mo.disconnect() }
  }, [route])
  return vis
}

function UserMenu({ profile }) {
  const [open, setOpen] = useState(false)
  const box = useRef(null)
  const name = profile.full_name || profile.email || ''
  const initials = name.trim().split(/\s+/).slice(0, 2).map((w) => w[0]).join('').toUpperCase()
  useEffect(() => {
    if (!open) return undefined
    const close = (e) => { if (box.current && !box.current.contains(e.target)) setOpen(false) }
    const esc = (e) => { if (e.key === 'Escape') setOpen(false) }
    document.addEventListener('mousedown', close); document.addEventListener('keydown', esc)
    return () => { document.removeEventListener('mousedown', close); document.removeEventListener('keydown', esc) }
  }, [open])
  const goTo = (path) => { setOpen(false); go(path) }
  return (
    <div className="tb-user" ref={box}>
      <button type="button" className="tb-av" aria-haspopup="menu" aria-expanded={open} title={name} onClick={() => setOpen(!open)}>{initials || '؟'}</button>
      {open && (
        <div className="tb-menu" role="menu">
          <div className="tb-me">
            <span className="tb-av big" aria-hidden="true">{initials || '؟'}</span>
            <div><b>{profile.full_name || '—'}</b><span className="muted small" dir="ltr">{profile.email}</span><span className="tb-role">{ROLE[profile.role] || profile.role}</span></div>
          </div>
          <button type="button" role="menuitem" onClick={() => goTo('team/mine')}>☑ شغلي ومهامي</button>
          <button type="button" role="menuitem" onClick={() => goTo('settings')}>⚙ الإعدادات</button>
          {profile.role === 'admin' && <button type="button" role="menuitem" onClick={() => goTo('settings/users')}>👥 المستخدمين والصلاحيات</button>}
          <button type="button" role="menuitem" onClick={() => goTo('settings/health')}>● حالة النظام والمزامنة</button>
          <hr />
          <button type="button" role="menuitem" className="tb-out" onClick={() => auth.signOut()}>⎋ تسجيل الخروج</button>
        </div>
      )}
    </div>
  )
}

function GlobalSearch({ pages, autoFocus, onDone }) {
  const [q, setQ] = useState('')
  const [open, setOpen] = useState(false)
  const [prods, setProds] = useState({ rows: [], count: 0, busy: false })
  const [hi, setHi] = useState(0)
  const box = useRef(null)
  const input = useRef(null)
  const seq = useRef(0)

  useEffect(() => { if (autoFocus) { input.current?.focus(); setOpen(true) } }, [autoFocus])
  useEffect(() => {   // Ctrl+K / Cmd+K anywhere
    const on = (e) => {
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'k') { e.preventDefault(); input.current?.focus(); setOpen(true) }
    }
    const close = (e) => { if (box.current && !box.current.contains(e.target)) { setOpen(false); onDone?.() } }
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
  const pick = (it) => { setOpen(false); setQ(''); input.current?.blur(); onDone?.(); go(it.to) }
  const onKey = (e) => {
    if (e.key === 'Escape') { setOpen(false); input.current?.blur(); onDone?.(); return }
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
