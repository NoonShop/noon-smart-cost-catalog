import { useEffect, useState } from 'react'
import { skusForBarcode } from '@api'

// Search boxes on the lists match the SKU and the name; typing a barcode (digits) also finds the products that
// carry that barcode, even when the list itself has no barcode column. One small lookup, after typing stops.
const looksLikeBarcode = (s) => /^\d{5,}$/.test(s)

/** The SKUs (upper case) whose barcode contains the typed digits, or null while not a barcode / not known yet. */
export function useBarcodeSkus(q) {
  const s = String(q || '').replace(/\s+/g, '')
  const [found, setFound] = useState(null)
  useEffect(() => {
    if (!looksLikeBarcode(s)) { setFound(null); return undefined }
    let alive = true
    const t = setTimeout(() => {
      skusForBarcode(s).then((r) => alive && setFound({ s, set: new Set(r.map((x) => String(x).toUpperCase())) })).catch(() => {})
    }, 250)
    return () => { alive = false; clearTimeout(t) }
  }, [s])
  return found && found.s === s ? found.set : null
}

/** Does this row match the search: any of the texts, or (for a barcode) its SKU is one of the barcode's SKUs. */
export function matches(q, codes, sku, ...texts) {
  const s = String(q || '').trim().toLowerCase()
  if (!s) return true
  if ([sku, ...texts].some((v) => String(v || '').toLowerCase().includes(s))) return true
  return !!(codes && sku && codes.has(String(sku).toUpperCase()))
}
