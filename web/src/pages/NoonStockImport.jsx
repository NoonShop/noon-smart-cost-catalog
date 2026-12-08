import { useMemo, useState } from 'react'
import { readTable } from '../lib/importer.js'
import { errorText } from '../lib/format.js'

const guess = (headers, re) => { const i = headers.findIndex((h) => re.test(h)); return i < 0 ? '' : String(i) }

// «رفع تقرير المخزون من نون»: read a Noon report (CSV / Excel) on this device, pick the SKU column and which rows to keep,
// then put those products in a new task. Nothing is uploaded.
export default function NoonStockImport({ onClose, onUse }) {
  const [table, setTable] = useState(null)
  const [err, setErr] = useState(null)
  const [busy, setBusy] = useState(false)
  const [skuCol, setSkuCol] = useState('')
  const [qtyCol, setQtyCol] = useState('')
  const [reasonCol, setReasonCol] = useState('')
  const [fCol, setFCol] = useState('')
  const [keep, setKeep] = useState(new Set())

  async function read(file) {
    if (!file) return
    setBusy(true); setErr(null)
    try {
      const t = await readTable(file)
      setTable(t)
      setSkuCol(guess(t.headers, /partner.?sku|^sku$|sku/i))
      setQtyCol(guess(t.headers, /qty|quantity|stock|الكمية|المخزون/i))
      const st = guess(t.headers, /status|live|active|reason|الحالة/i)
      setFCol(st); setReasonCol(st); setKeep(new Set())
    } catch (e) { setErr(e); setTable(null) } finally { setBusy(false) }
  }
  const values = useMemo(() => {
    if (!table || fCol === '') return []
    const m = new Map()
    for (const r of table.rows) { const v = r.cells[+fCol] || '(فاضي)'; m.set(v, (m.get(v) || 0) + 1) }
    return [...m.entries()].sort((a, b) => b[1] - a[1]).slice(0, 40)
  }, [table, fCol])
  const items = useMemo(() => {
    if (!table || skuCol === '') return []
    const seen = new Set()
    return table.rows.filter((r) => fCol === '' || keep.size === 0 || keep.has(r.cells[+fCol] || '(فاضي)'))
      .map((r) => ({ sku: (r.cells[+skuCol] || '').trim(), qty: qtyCol === '' ? null : r.cells[+qtyCol] || null, reason: reasonCol === '' ? null : r.cells[+reasonCol] || null }))
      .filter((x) => x.sku && !seen.has(x.sku.toUpperCase()) && seen.add(x.sku.toUpperCase()))
  }, [table, skuCol, qtyCol, reasonCol, fCol, keep])
  const col = (label, v, set, optional = true) => (
    <label className="field">{label}
      <select value={v} onChange={(e) => set(e.target.value)}>
        {optional && <option value="">—</option>}
        {table.headers.map((h, i) => <option key={h + i} value={i}>{h}</option>)}
      </select>
    </label>
  )
  const toggle = (v) => { const n = new Set(keep); if (n.has(v)) n.delete(v); else n.add(v); setKeep(n) }

  return (
    <div className="pop-panel csv-panel">
      <div className="section-head">
        <h2>تقرير المخزون من نون</h2>
        <button type="button" className="btn btn-sm btn-ghost" onClick={onClose} aria-label="اقفل">✕</button>
      </div>
      <p className="muted small">ارفع ملف CSV أو Excel من نون، وحدد الأعمدة والصفوف اللي عايزها، وهحطهم في مهمة جديدة. الملف بيتقري على جهازك ومش بيترفع في أي حتة.</p>
      <input type="file" accept=".csv,.xlsx" onChange={(e) => read(e.target.files?.[0])} disabled={busy} aria-label="ملف تقرير نون" />
      {busy && <p className="muted small">بقرا الملف…</p>}
      {err && <div className="alert alert-bad">{errorText(err)}</div>}
      {table && (
        <>
          <p className="small">{table.rows.length} صف في الملف.</p>
          <div className="csv-cols">
            {col('عمود الـ SKU', skuCol, setSkuCol, false)}
            {col('عمود الكمية (اختياري)', qtyCol, setQtyCol)}
            {col('عمود السبب (اختياري)', reasonCol, setReasonCol)}
            {col('فلتر بعمود (اختياري)', fCol, (v) => { setFCol(v); setKeep(new Set()) })}
          </div>
          {fCol !== '' && (
            <div className="csv-values">
              <span className="small muted">خلّي الصفوف اللي قيمتها (لو مااخترتش حاجة، كل الصفوف):</span>
              <div className="chips">
                {values.map(([v, c]) => (
                  <button key={v} type="button" className={keep.has(v) ? 'chip active' : 'chip'} onClick={() => toggle(v)}>{v} <span className="chip-n">{c}</span></button>
                ))}
              </div>
            </div>
          )}
          <div className="row-gap">
            <button type="button" className="btn btn-primary" disabled={!items.length} onClick={() => onUse(items.slice(0, 500))}>
              حط {items.length > 500 ? 'أول 500' : items.length} منتج في مهمة
            </button>
            {items.length > 0 && <span className="muted small" dir="ltr">{items.slice(0, 4).map((x) => x.sku).join(' · ')}{items.length > 4 ? ' …' : ''}</span>}
          </div>
        </>
      )}
    </div>
  )
}
