// «اللي قبله / اللي بعده» on the product page (owner's choice, 2026-12-29): the list you came from, in its order,
// with where you are in it («12 من 41»); opened from outside a list (the search…) → the catalog, by SKU.
// Keyboard: Alt+↑ the one before, Alt+↓ the one after.
import { useEffect, useState } from 'react'
import { catalogNeighbors } from '@api'
import { listFor } from '../lib/productNav.js'
import { go } from '../ui.jsx'

const open = (sku) => go(`product/${encodeURIComponent(sku)}`)

export function useProductNav(sku) {
  const [nav, setNav] = useState(() => listFor(sku))
  useEffect(() => {
    const l = listFor(sku)
    if (l) { setNav(l); return undefined }
    let live = true
    setNav(null)
    catalogNeighbors(sku).then((n) => { if (live) setNav({ ...n, label: 'الكتالوج', back: '#/catalog' }) }).catch(() => {})
    return () => { live = false }
  }, [sku])
  useEffect(() => {
    if (!nav) return undefined
    const on = (e) => {
      if (!e.altKey || e.ctrlKey || e.metaKey) return
      if (e.key === 'ArrowUp' && nav.prev) { e.preventDefault(); open(nav.prev) }
      if (e.key === 'ArrowDown' && nav.next) { e.preventDefault(); open(nav.next) }
    }
    window.addEventListener('keydown', on)
    return () => window.removeEventListener('keydown', on)
  }, [nav])
  return nav
}

export default function ProductNav({ nav, compact = false }) {
  if (!nav || (!nav.prev && !nav.next)) return null
  const where = nav.skus ? `${nav.i + 1} من ${nav.skus.length}` : null
  return (
    <div className={compact ? 'pnav compact' : 'pnav'} role="group" aria-label="المنتج اللي قبله واللي بعده">
      <button type="button" disabled={!nav.prev} onClick={() => open(nav.prev)}
        title={nav.prev ? `اللي قبله: ${nav.prev} (Alt+↑)` : 'ده أول منتج'} aria-label="المنتج اللي قبله">
        <span aria-hidden="true">›</span>{!compact && ' اللي قبله'}
      </button>
      {where && <span className="pnav-where" title={nav.label ? `في «${nav.label}»` : ''}>{where}</span>}
      <button type="button" disabled={!nav.next} onClick={() => open(nav.next)}
        title={nav.next ? `اللي بعده: ${nav.next} (Alt+↓)` : 'ده آخر منتج'} aria-label="المنتج اللي بعده">
        {!compact && 'اللي بعده '}<span aria-hidden="true">‹</span>
      </button>
    </div>
  )
}
