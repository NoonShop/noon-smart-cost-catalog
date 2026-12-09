import { useEffect, useState } from 'react'
import { salesForPeriod } from '@api'

// The period of a sales column. 30 days is what the database already gives every product; any other period is read
// for the products on screen. Judgements (fast / slow, the check's rules) always stay on their own 30 days.
export const PERIODS = [
  { key: '30', label: '30 يوم', days: 30 }, { key: '60', label: '60 يوم', days: 60 }, { key: '90', label: '90 يوم', days: 90 },
  { key: '365', label: 'سنة', days: 365 }, { key: 'custom', label: 'فترة تختارها' },
]
export const DEFAULT_PERIOD = { key: '30', days: 30 }
const short = (d) => (d ? new Date(`${d}T00:00:00Z`).toLocaleDateString('ar-EG', { day: 'numeric', month: 'short', timeZone: 'UTC' }) : '')
export const periodLabel = (p) => (p.key === 'custom' ? `${short(p.from)} ← ${short(p.to)}` : PERIODS.find((x) => x.key === p.key)?.label || '30 يوم')
export const isDefault = (p) => p.key === '30'

export function SalesPeriodPicker({ value, onChange, id = 'sales-period' }) {
  const today = new Date().toISOString().slice(0, 10)
  const back = (n) => new Date(Date.now() - n * 864e5).toISOString().slice(0, 10)
  return (
    <span className="period-pick">
      <label htmlFor={id}>فترة المبيعات</label>
      <select id={id} value={value.key} onChange={(e) => {
        const k = e.target.value
        const per = PERIODS.find((x) => x.key === k)
        onChange(k === 'custom' ? { key: k, from: value.from || back(60), to: value.to || back(1) } : { key: k, days: per.days })
      }}>
        {PERIODS.map((p) => <option key={p.key} value={p.key}>{p.label}</option>)}
      </select>
      {value.key === 'custom' && (
        <>
          <input type="date" aria-label="من" value={value.from} max={value.to || today} onChange={(e) => onChange({ ...value, from: e.target.value })} />
          <input type="date" aria-label="لـ" value={value.to} min={value.from} max={today} onChange={(e) => onChange({ ...value, to: e.target.value })} />
        </>
      )}
    </span>
  )
}

/** Units for a period for these SKUs: null while it's the default 30 days (use the row's own numbers). */
export function useSalesForPeriod(skus, period) {
  const [state, setState] = useState({ data: null, loading: false, error: null })
  const key = `${skus.join(',')}|${period.key}|${period.days || ''}|${period.from || ''}|${period.to || ''}`
  useEffect(() => {
    if (isDefault(period) || !skus.length || (period.key === 'custom' && (!period.from || !period.to || period.from > period.to))) {
      setState({ data: null, loading: false, error: null }); return undefined
    }
    let live = true
    setState((s) => ({ ...s, loading: true, error: null }))
    salesForPeriod(skus, period).then((d) => live && setState({ data: d, loading: false, error: null }))
      .catch((error) => live && setState({ data: null, loading: false, error }))
    return () => { live = false }
  }, [key]) // eslint-disable-line react-hooks/exhaustive-deps
  return state
}
export const unitsOf = (data, sku) => (data ? Number(data.rows?.[String(sku).toUpperCase()]?.units ?? 0) : null)
