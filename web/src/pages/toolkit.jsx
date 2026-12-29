import { useState } from 'react'
import { download } from '../lib/exporter.js'
import { go } from '../ui.jsx'
import { saveTeamDraft } from '../lib/team.js'

// Shared bits of the tool pages (قرارات المخزون، الربح والأسعار)
export function ExportButtons({ onExport, busy, disabled = false }) {
  return (
    <div className="export-btns">
      <button type="button" className="btn btn-sm" disabled={!!busy || disabled} onClick={() => onExport('xlsx')}>{busy === 'xlsx' ? 'جاري التجهيز…' : '⇩ Excel'}</button>
      <button type="button" className="btn btn-sm" disabled={!!busy || disabled} onClick={() => onExport('csv')}>{busy === 'csv' ? 'جاري التجهيز…' : '⇩ CSV'}</button>
    </div>
  )
}

export function useExport() {
  const [busy, setBusy] = useState('')
  const [error, setError] = useState(null)
  const run = async (format, opts) => {
    setBusy(format); setError(null)
    try { await download(format, opts) } catch (e) { setError(e) } finally { setBusy('') }
  }
  return { busy, error, run }
}

export const rowLink = (sku) => ({
  'data-sku': sku,
  onClick: () => go(`product/${encodeURIComponent(sku)}`), tabIndex: 0,
  onKeyDown: (e) => e.key === 'Enter' && go(`product/${encodeURIComponent(sku)}`),
})
export const ltr = (v) => <bdi dir="ltr">{v}</bdi>
export const sum = (rows, f) => rows.reduce((a, r) => a + (Number(f(r)) || 0), 0)

// rows you can tick and send to the team as one task (opens «مهمة جديدة» on the tasks page, prefilled)
export function usePicker() {
  const [picked, setPicked] = useState(new Set())
  const toggle = (id) => { const s = new Set(picked); if (s.has(id)) s.delete(id); else s.add(id); setPicked(s) }
  const all = (ids) => setPicked(ids.every((id) => picked.has(id)) ? new Set() : new Set(ids))
  return { picked, toggle, all, clear: () => setPicked(new Set()) }
}
export function sendAsTask(draft) {
  saveTeamDraft(draft)
  go('team/work?draft=1')
}
export function PickCell({ id, picker, label }) {
  return (
    <td onClick={(e) => e.stopPropagation()} onKeyDown={(e) => e.stopPropagation()}>
      <input type="checkbox" checked={picker.picked.has(id)} onChange={() => picker.toggle(id)} aria-label={label} />
    </td>
  )
}
export function PickAll({ ids, picker }) {
  const on = ids.length > 0 && ids.every((id) => picker.picked.has(id))
  return <th><input type="checkbox" checked={on} onChange={() => picker.all(ids)} aria-label="علّم الكل" /></th>
}
