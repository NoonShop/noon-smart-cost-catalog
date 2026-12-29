// «اللي قبله / اللي بعده» on the product page (owner, 2026-12-29): the products of the list you opened the product
// from, in the order you saw them (its filter, its sort). Taken from the page itself when a product is clicked —
// every row or link to a product carries its SKU (data-sku, or a #/product/… link). Kept per tab (sessionStorage).
const KEY = 'noon.prodnav.v1'

const skuOf = (el) => {
  if (el.dataset && el.dataset.sku) return el.dataset.sku
  const h = el.getAttribute && el.getAttribute('href')
  if (h && h.startsWith('#/product/')) return decodeURIComponent(h.slice(10).split(/[?#]/)[0])
  return ''
}

export function captureList(target) {
  const root = target.closest('main.content')
  if (!root || root.querySelector('.prod-head')) return   // a click on a product page keeps the list you came with
  const hit = target.closest('[data-sku], a[href^="#/product/"]')
  if (!hit) return
  const seen = new Set()
  const skus = []
  root.querySelectorAll('[data-sku], a[href^="#/product/"]').forEach((el) => {
    const s = skuOf(el)
    if (s && !seen.has(s)) { seen.add(s); skus.push(s) }
  })
  const title = root.querySelector('h1')?.textContent?.trim() || ''
  const tab = root.querySelector('[role=tab][aria-selected=true], .page-tabs .active, .tabs .active')?.textContent?.trim() || ''
  const label = [title, tab].filter(Boolean).join(' ← ')
  try { sessionStorage.setItem(KEY, JSON.stringify({ skus, label, back: window.location.hash || '#/' })) } catch { /* private mode */ }
}

export function listFor(sku) {
  try {
    const v = JSON.parse(sessionStorage.getItem(KEY) || 'null')
    if (!v || !Array.isArray(v.skus)) return null
    const i = v.skus.indexOf(sku)
    if (i < 0) return null
    return { ...v, i, prev: v.skus[i - 1] || null, next: v.skus[i + 1] || null }
  } catch { return null }
}

let installed = false
// once, from the app: every click (or Enter) on a product in a list remembers that list
export function installListCapture() {
  if (installed) return
  installed = true
  document.addEventListener('click', (e) => captureList(e.target), true)
  document.addEventListener('keydown', (e) => { if (e.key === 'Enter' && e.target instanceof Element) captureList(e.target) }, true)
}
