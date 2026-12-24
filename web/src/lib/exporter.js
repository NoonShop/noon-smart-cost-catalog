// Excel / CSV downloads. Same rows for both formats; the Excel file also gets a "Filters" sheet
// with the filters that were applied, who exported and when.
import {
  STATUS, CHANGE_TYPE, DISCOUNT_TYPE, PRICE_SOURCE, PROBLEM, BUY_BOX, NOON_FIELD, noonValue,
} from './format.js'
import { GROWTH, STAG } from './movement.js'
import { barcodesForSkus } from '@api'

export const n = (v) => (v === null || v === undefined || v === '' ? null : Number(v))
export const d = (v) => (v ? new Date(v) : null)
export const t = (v) => (v === null || v === undefined ? null : String(v))

const costSource = (p) => (p.cost_locked ? 'يدوي (مثبت)'
  : p.match_status === 'matched_outside_team' ? 'Odoo — خارج الفريق'
  : p.unit_price !== null && p.unit_price !== undefined ? 'Odoo' : null)

// SKU is always the first column with the header "SKU" so the file can be re-imported.
export const PRODUCT_COLUMNS = [
  ['SKU', (p) => t(p.sku)],
  ['Partner SKU', (p) => t(p.partner_sku)],
  ['Product Name', (p) => t(p.product_name)],
  ['Barcode', (p) => t(p.barcode)],
  ['Category', (p) => t(p.category)],
  ['Noon URL', (p) => t(p.noon_url)],
  ['Current Noon Price', (p) => n(p.noon_price)],
  ['Noon Price Source', (p) => t(PRICE_SOURCE[p.noon_price_source])],
  ['Unit Price', (p) => n(p.unit_price)],
  ['Cost Source', (p) => t(costSource(p))],
  ['UoM', (p) => t(p.uom_name)],
  ['Quantity', (p) => n(p.quantity)],
  ['Gross Cost', (p) => n(p.gross_cost)],
  ['Discount', (p) => n(p.discount_value)],
  ['Discount Type', (p) => t(DISCOUNT_TYPE[p.discount_type])],
  ['Final Cost', (p) => n(p.final_cost)],
  ['Source PO', (p) => t(p.cost_source_po)],
  ['Vendor', (p) => t(p.cost_vendor_name)],
  ['Buyer', (p) => t(p.cost_buyer_name)],
  ['PO Quantity', (p) => n(p.cost_po_qty)],
  ['Order Date', (p) => d(p.cost_order_date)],
  ['Odoo Product', (p) => t(p.odoo_product_ref)],
  ['Cost Updated At', (p) => d(p.cost_updated_at)],
  ['Matching Status', (p) => t(STATUS[p.match_status]?.label || p.match_status)],
  ['Review Reason', (p) => t(p.review_reason)],
  ['Problems', (p) => t((p.problems || []).map((k) => PROBLEM[k] || k).join('، ') || null)],
  ['Added At', (p) => d(p.created_at)],
  ['On Noon', (p) => t(p.noon_listed === null || p.noon_listed === undefined ? 'لا' : p.noon_listed ? 'نعم' : 'اختفى من الكتالوج')],
  ['Noon Active Price', (p) => n(p.noon_active_price)],
  ['Noon Sale Price', (p) => n(p.noon_sale_price)],
  ['Units (30 days)', (p) => n(p.units_30)],
  ['Units (previous 30 days)', (p) => n(p.units_prev_30)],
  ['Revenue (30 days)', (p) => n(p.revenue_30)],
  ['Visitors (30 days)', (p) => n(p.visitors_30)],
  ['Last Sale Day', (p) => d(p.last_sale_day)],
  ['Buy Box %', (p) => n(p.buy_box_pct)],
  ['Buy Box', (p) => t(p.noon_listed == null ? null : BUY_BOX[p.buy_box_state])],
  ['FBN Stock', (p) => n(p.stock_qty)],
  ['Live on Noon', (p) => t(p.noon_live === null || p.noon_live === undefined ? null : p.noon_live ? 'Live' : 'مش Live')],
  ['Noon Problem', (p) => t(p.noon_issues)],
  ['Noon Checked At', (p) => d(p.noon_checked_at)],
  ['Pricing Category', (p) => t(p.price_category)],
  ['Price for Target Profit', (p) => n(p.price_base)],
  ['Suggested Display Price', (p) => n(p.price_display)],
  ['Price Used for Profit', (p) => n(p.price_current)],
  ['Profit % at Current Price', (p) => (p.price_margin_now == null ? null : Math.round(Number(p.price_margin_now) * 10000) / 100)],
  ['Profit SAR at Current Price', (p) => (p.price_profit_now == null ? null : Math.round(Number(p.price_profit_now) * 100) / 100)],
  ['Growth', (p) => t(GROWTH[p.growth_status]?.label)],
  ['Growth %', (p) => n(p.growth_pct)],
  ['Below Usual', (p) => t(p.below_usual ? 'نعم' : null)],
  ['Stagnation', (p) => t(STAG[p.stag_status]?.label)],
  ['Last Inbound to Noon', (p) => d(p.last_in_day)],
  ['Days Since Inbound', (p) => n(p.days_since_in)],
  ['Stock Covers (days)', (p) => n(p.cover_days)],
  ['Suggested Action', (p) => t(p.movement_action)],
]

// A product's Noon history (product page, reports)
export const NOON_CHANGES_COLUMNS = [
  ['SKU', (c) => t(c.sku)],
  ['Product Name', (c) => t(c.product_name)],
  ['Day', (c) => d(c.day)],
  ['Item', (c) => t(NOON_FIELD[c.field] || c.field)],
  ['From', (c) => t(noonValue(c.field, c.old_value))],
  ['To', (c) => t(noonValue(c.field, c.new_value))],
]

export const COST_HISTORY_COLUMNS = [
  ['SKU', (h) => t(h.sku)],
  ['Update Date', (h) => d(h.created_at)],
  ['Change Type', (h) => t(CHANGE_TYPE[h.change_type])],
  ['Previous Unit Price', (h) => n(h.previous_unit_price)],
  ['New Unit Price', (h) => n(h.new_unit_price)],
  ['Quantity', (h) => n(h.quantity)],
  ['Discount', (h) => n(h.discount_value)],
  ['Discount Type', (h) => t(DISCOUNT_TYPE[h.discount_type])],
  ['Previous Final Cost', (h) => n(h.previous_final_cost)],
  ['New Final Cost', (h) => n(h.new_final_cost)],
  ['Source Purchase Order', (h) => t(h.source_po)],
  ['Vendor', (h) => t(h.vendor_name)],
  ['Buyer Name', (h) => t(h.buyer_name)],
  ['Order Date', (h) => d(h.order_date)],
  ['Odoo Product Reference', (h) => t(h.odoo_product_ref)],
  ['UoM', (h) => t(h.uom_name)],
  ['Note', (h) => t(h.note)],
]

function sheetRows(rows, cols) {
  const header = cols.map(([h]) => ({ value: h, fontWeight: 'bold' }))
  return [header, ...rows.map((r) => cols.map(([, get]) => get(r)))]
}

function filtersSheet(filters, title) {
  const lines = [[{ value: 'التقرير', fontWeight: 'bold' }, title],
    [{ value: 'وقت التصدير', fontWeight: 'bold' }, new Date()]]
  for (const [label, value] of filters) lines.push([{ value: label, fontWeight: 'bold' }, String(value)])
  if (!filters.length) lines.push([{ value: 'الفلاتر', fontWeight: 'bold' }, 'بدون فلاتر (كل البيانات)'])
  return lines
}

const stamp = () => new Date().toISOString().slice(0, 10)

// Every sheet that has a SKU column gets the product's barcode right beside it: the row's own barcode when it has
// one, otherwise looked up from the catalog. A sheet that already has a barcode column gets it moved next to the SKU.
const isSku = (h) => /^sku$/i.test(String(h).trim())
const isBarcode = (h) => /باركود|barcode/i.test(String(h))
export async function withBarcode(columns, rows) {
  const si = columns.findIndex(([h]) => isSku(h))
  if (si < 0) return columns
  const bi = columns.findIndex(([h]) => isBarcode(h))
  if (bi >= 0) {
    if (bi === si + 1) return columns
    const cols = columns.filter((_, i) => i !== bi)
    cols.splice(cols.findIndex(([h]) => isSku(h)) + 1, 0, columns[bi])
    return cols
  }
  const getSku = columns[si][1]
  const skus = [...new Set(rows.map((r) => getSku(r)).filter(Boolean).map(String))]
  let map = new Map()
  try { map = await barcodesForSkus(skus) } catch { /* the sheet still downloads, the column stays empty */ }
  const col = ['الباركود', (r) => {
    if (r && r.barcode) return String(r.barcode).trim()
    const k = getSku(r)
    return k ? map.get(String(k).toUpperCase()) ?? null : null
  }]
  const cols = [...columns]
  cols.splice(si + 1, 0, col)
  return cols
}

export async function downloadExcel({ fileName, title, columns: cols0, rows, filters = [] }) {
  const columns = await withBarcode(cols0, rows)
  const { default: writeExcelFile } = await import('write-excel-file/browser')   // loads only when exporting
  await writeExcelFile([
    { data: sheetRows(rows, columns), sheet: 'Data', columns: columns.map(() => ({ width: 18 })),
      dateFormat: 'yyyy-mm-dd hh:mm', stickyRowsCount: 1 },
    { data: filtersSheet(filters, title), sheet: 'Filters', columns: [{ width: 22 }, { width: 50 }],
      dateFormat: 'yyyy-mm-dd hh:mm' },
  ]).toFile(`${fileName}-${stamp()}.xlsx`)
}

function csvCell(v) {
  if (v === null || v === undefined) return ''
  const s = v instanceof Date ? v.toISOString().replace('T', ' ').slice(0, 16) : String(v)
  return /[",\n\r]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s
}

export function toCsv(rows, columns) {
  const lines = [columns.map(([h]) => csvCell(h)).join(',')]
  for (const r of rows) lines.push(columns.map(([, get]) => csvCell(get(r))).join(','))
  return '﻿' + lines.join('\r\n')      // BOM so Excel shows Arabic correctly
}

export async function downloadCsv({ fileName, columns: cols0, rows }) {
  const columns = await withBarcode(cols0, rows)
  const blob = new Blob([toCsv(rows, columns)], { type: 'text/csv;charset=utf-8' })
  const a = document.createElement('a')
  a.href = URL.createObjectURL(blob)
  a.download = `${fileName}-${stamp()}.csv`
  document.body.appendChild(a)
  a.click()
  setTimeout(() => { URL.revokeObjectURL(a.href); a.remove() }, 1000)
}

export async function download(format, opts) {
  if (format === 'csv') await downloadCsv(opts)
  else await downloadExcel(opts)
}
