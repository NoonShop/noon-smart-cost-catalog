// Reading Noon catalog files (xlsx / csv) and mapping their columns to catalog fields.

export const FIELDS = [
  { key: 'sku', label: 'SKU (Noon)', required: true },
  { key: 'partner_sku', label: 'Partner SKU' },
  { key: 'product_name', label: 'اسم المنتج' },
  { key: 'barcode', label: 'الباركود' },
  { key: 'noon_price', label: 'سعر Noon' },
  { key: 'category', label: 'التصنيف' },
  { key: 'noon_url', label: 'رابط المنتج' },
]

// Header guesses, best first. Exact names win over "contains".
const GUESSES = {
  sku: [/^sku$/i, /^noon[ _-]?sku$/i, /^child[ _-]?sku$/i, /(^|[ _-])sku$/i],
  partner_sku: [/^partner[ _-]?sku$/i, /^psku$/i, /partner.*sku/i],
  product_name: [/^title$/i, /^product[ _-]?name$/i, /^name$/i, /title|name|اسم/i],
  barcode: [/^barcode$/i, /^gtin$/i, /^ean$/i, /^partner[ _-]?barcode$/i, /barcode|باركود/i],
  noon_price: [/^price$/i, /^sale[ _-]?price$/i, /^offer[ _-]?price$/i, /price|سعر/i],
  category: [/^category$/i, /^family$/i, /category|family|تصنيف/i],
  noon_url: [/^url$/i, /^link$/i, /url|link|رابط/i],
}

function cellText(v) {
  if (v === null || v === undefined) return ''
  if (v instanceof Date) return v.toISOString()
  if (typeof v === 'number') return Number.isInteger(v) ? v.toFixed(0) : String(v)
  return String(v).trim()
}

export async function readTable(file) {
  // the Excel / CSV readers load only when a file is actually read (keeps the first page light)
  const name = file.name.toLowerCase()
  let data
  if (name.endsWith('.csv')) {
    const { default: Papa } = await import('papaparse')
    data = await new Promise((resolve, reject) =>
      Papa.parse(file, { skipEmptyLines: 'greedy', complete: (r) => resolve(r.data), error: reject }))
  } else if (name.endsWith('.xlsx')) {
    const { readSheet } = await import('read-excel-file/browser')
    data = await readSheet(file)
  } else {
    throw new Error('نوع الملف غير مدعوم — استخدم .xlsx أو .csv')
  }
  const all = data.map((row) => row.map(cellText))
  const headerIndex = all.findIndex((row) => row.some((c) => c !== ''))
  if (headerIndex < 0) throw new Error('الملف فاضي')
  const headers = all[headerIndex].map((h, i) => (h || `عمود ${i + 1}`).replace(/^﻿/, ''))
  const rows = []
  for (let i = headerIndex + 1; i < all.length; i++) {
    if (all[i].every((c) => c === '')) continue
    rows.push({ rowNo: i + 1, cells: all[i] })
  }
  return { headers, rows }
}

export function guessMapping(headers, saved) {
  if (saved && Object.values(saved).every((h) => headers.includes(h))) return { ...saved }
  const used = new Set()
  const out = {}
  for (const f of FIELDS) {
    for (const re of GUESSES[f.key]) {
      const h = headers.find((x) => re.test(x.trim()) && !used.has(x))
      if (h) { out[f.key] = h; used.add(h); break }
    }
  }
  return out
}

export function buildRows(table, mapping) {
  const idx = Object.fromEntries(Object.entries(mapping).filter(([, h]) => h).map(([k, h]) => [k, table.headers.indexOf(h)]))
  return table.rows.map((r) => {
    const o = { row_no: r.rowNo }
    for (const [k, i] of Object.entries(idx)) o[k] = r.cells[i] ?? ''
    return o
  })
}

export function analyzeRows(rows) {
  const seen = new Map()
  let missingSku = 0
  let missingBarcode = 0
  let sciBarcodes = 0
  let priceErrors = 0
  for (const r of rows) {
    if (/^\s*#/.test(r.noon_price || '')) priceErrors++
    const sku = (r.sku || '').trim().toUpperCase()
    if (!sku) missingSku++
    else seen.set(sku, (seen.get(sku) || 0) + 1)
    if (!r.barcode) missingBarcode++
    else if (/^[0-9.]+e\+?[0-9]+$/i.test(r.barcode)) sciBarcodes++
  }
  const duplicates = [...seen].filter(([, n]) => n > 1).map(([s]) => s)
  const repeatedRows = [...seen].reduce((a, [, n]) => a + (n > 1 ? n - 1 : 0), 0)
  return { withSku: rows.length - missingSku, missingSku, missingBarcode, sciBarcodes, duplicates, repeatedRows, priceErrors }
}
