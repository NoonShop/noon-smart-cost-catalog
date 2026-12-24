// Click-to-sort for every data table on the site (class "table"): click a column header to sort by it,
// click again to flip it. ▲ = ascending, ▼ = descending, ↕ = not sorted by this column.
//
// It works on the rows already on the screen, so every table gets it without changing each page.
// When React redraws a sorted table (new data, a reload), the chosen order is put back.
// Left alone: the catalog (it sorts on the server, see Catalog.jsx), tables marked "no-sort",
// headers with a control in them (checkboxes…), and tables whose rows aren't simple
// (cells spanning columns, detail rows) since sorting would tear those apart.

const MONTHS = ['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر']
const AR_DIGITS = /[٠-٩]/g
const state = new WeakMap()       // table → { col, dir }
const watched = new WeakSet()
// the chosen order is also remembered per page and table (its column names), so coming back to a page keeps it
const SAVED = 'tablesort.v1:'
const sig = (ths) => `${window.location.hash}|${ths.map((th) => th.textContent.replace(/[▲▼↕]/g, '').trim()).join('|')}`
function loadSort(ths) {
  try { const v = JSON.parse(sessionStorage.getItem(SAVED + sig(ths)) || 'null'); return v && Number.isInteger(v.col) && v.col < ths.length ? v : null } catch { return null }
}
function saveSort(ths, st) { try { sessionStorage.setItem(SAVED + sig(ths), JSON.stringify(st)) } catch { /* full */ } }

const EMPTY = new Set(['', '—', '-', '–', '…'])

/** A cell as something to compare: a number, a time, or text (empty → null, always last). */
function valueOf(cell) {
  if (!cell) return null
  if (cell.dataset.sort !== undefined) {
    const n = Number(cell.dataset.sort)
    return cell.dataset.sort === '' ? null : Number.isFinite(n) ? n : cell.dataset.sort
  }
  const t = (cell.textContent || '').replace(AR_DIGITS, (d) => String('٠١٢٣٤٥٦٧٨٩'.indexOf(d))).replace(/\s+/g, ' ').trim()
  if (EMPTY.has(t)) return null
  // dates: ISO (2026-12-13) or the site's Arabic format (13 ديسمبر 2026، 10:30 م)
  const iso = t.match(/^(\d{4})-(\d{2})-(\d{2})(?:[ T](\d{2}):(\d{2}))?/)
  if (iso) return Date.UTC(+iso[1], +iso[2] - 1, +iso[3], +(iso[4] || 0), +(iso[5] || 0))
  const ar = t.match(new RegExp(`^(\\d{1,2}) (${MONTHS.join('|')}) (\\d{4})(?:[،,] ?(\\d{1,2}):(\\d{2}) ?([صم])?)?`))
  if (ar) {
    let h = +(ar[4] || 0)
    if (ar[6] === 'م' && h < 12) h += 12
    if (ar[6] === 'ص' && h === 12) h = 0
    return Date.UTC(+ar[3], MONTHS.indexOf(ar[2]), +ar[1], h, +(ar[5] || 0))
  }
  // numbers: 1,234.50 · -3.2% · 12.00 ر.س · +15% (the first number in the cell)
  const num = t.replace(/[,٬]/g, '').replace('−', '-').match(/^[+-]?\d+(\.\d+)?/)
  if (num) return Number(num[0])
  return t
}

function compare(a, b) {
  if (a === null) return b === null ? 0 : 1
  if (b === null) return -1
  if (typeof a === 'number' && typeof b === 'number') return a - b
  if (typeof a === 'number') return -1    // numbers before words
  if (typeof b === 'number') return 1
  return String(a).localeCompare(String(b), 'ar', { numeric: true, sensitivity: 'base' })
}

function headerCells(table) {
  const rows = table.tHead?.rows
  if (!rows || rows.length !== 1) return null
  const ths = [...rows[0].cells]
  if (ths.some((th) => th.colSpan > 1)) return null
  return ths
}

/** Rows that can be moved one by one: every row has exactly one cell per column. */
function simpleRows(table, width) {
  const body = table.tBodies
  if (body.length !== 1) return null
  const rows = [...body[0].rows]
  if (rows.some((r) => r.cells.length !== width || [...r.cells].some((c) => c.colSpan > 1))) return null
  return rows
}

const eligible = (table) => table.classList.contains('table') && !table.classList.contains('no-sort')
  && !table.querySelector('thead .th-sort') && headerCells(table)

function decorate(table) {
  const ths = eligible(table)
  if (!ths) return
  const ok = !!simpleRows(table, ths.length)
  let restored = false
  if (ok && !state.has(table)) { const sv = loadSort(ths); if (sv) { state.set(table, sv); restored = true } }
  const st = state.get(table)
  ths.forEach((th, i) => {
    const can = ok && !th.querySelector('input, button, select, a') && th.textContent.trim() !== ''
    if (!can) { if (th.dataset.sortable) { delete th.dataset.sortable; delete th.dataset.dir; th.removeAttribute('tabindex'); th.removeAttribute('aria-sort') } return }
    if (th.dataset.sortable !== '1') { th.dataset.sortable = '1'; th.tabIndex = 0; th.title = th.title || 'اضغط للترتيب' }
    const dir = st && st.col === i ? st.dir : ''
    if ((th.dataset.dir || '') !== dir) { if (dir) th.dataset.dir = dir; else delete th.dataset.dir }
    const aria = dir === 'asc' ? 'ascending' : dir === 'desc' ? 'descending' : 'none'
    if (th.getAttribute('aria-sort') !== aria) th.setAttribute('aria-sort', aria)
  })
  if (!watched.has(table)) watch(table)
  if (restored) apply(table)
}

function apply(table) {
  const st = state.get(table)
  const ths = headerCells(table)
  if (!st || !ths) return
  const rows = simpleRows(table, ths.length)
  if (!rows) return
  const keyed = rows.map((r, i) => ({ r, i, v: valueOf(r.cells[st.col]) }))
  keyed.sort((a, b) => {
    const c = compare(a.v, b.v)
    if (a.v === null || b.v === null) return c || a.i - b.i   // empty stays last both ways
    return (st.dir === 'asc' ? c : -c) || a.i - b.i
  })
  if (keyed.every((k, i) => k.r === rows[i])) return
  const body = table.tBodies[0]
  for (const k of keyed) body.appendChild(k.r)
}

function watch(table) {
  watched.add(table)
  let queued = false
  const obs = new MutationObserver(() => {
    if (queued) return
    queued = true
    requestAnimationFrame(() => {
      queued = false
      if (!table.isConnected) { obs.disconnect(); return }
      apply(table); decorate(table)
      obs.takeRecords()     // our own moves aren't news
    })
  })
  obs.observe(table, { childList: true, subtree: true, characterData: true })
}

function onActivate(e) {
  const th = e.target.closest?.('th[data-sortable="1"]')
  if (!th || e.target.closest('input, button, select, a')) return
  if (e.type === 'keydown' && e.key !== 'Enter' && e.key !== ' ') return
  if (e.type === 'keydown') e.preventDefault()
  const table = th.closest('table')
  const col = [...th.parentElement.cells].indexOf(th)
  const st = state.get(table)
  const next = { col, dir: st && st.col === col && st.dir === 'asc' ? 'desc' : 'asc' }
  state.set(table, next)
  const ths = headerCells(table)
  if (ths) saveSort(ths, next)
  apply(table); decorate(table)
}

export function installTableSort(root = document.body) {
  document.addEventListener('click', onActivate)
  document.addEventListener('keydown', onActivate)
  let queued = false
  const scan = () => { queued = false; root.querySelectorAll('table.table').forEach(decorate) }
  new MutationObserver(() => { if (!queued) { queued = true; requestAnimationFrame(scan) } })
    .observe(root, { childList: true, subtree: true })
  scan()
}
