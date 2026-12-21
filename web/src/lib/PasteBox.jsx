import { useEffect, useRef, useState } from 'react'

// A paste box that keeps its own text while you type and hands it to the page after a short pause (or when you leave
// the box): the page under it can hold thousands of rows, and redrawing them on every key made typing hang.
export default function PasteBox({ value, onChange, placeholder, rows = 5, wait = 350, ...rest }) {
  const [draft, setDraft] = useState(value)
  const sent = useRef(value)
  const timer = useRef(null)
  useEffect(() => { if (value !== sent.current) { sent.current = value; setDraft(value) } }, [value])   // set from outside
  useEffect(() => () => clearTimeout(timer.current), [])
  const send = (v) => { clearTimeout(timer.current); if (v !== sent.current) { sent.current = v; onChange(v) } }
  return (
    <textarea {...rest} value={draft} rows={rows} dir="ltr" placeholder={placeholder}
      onChange={(e) => { const v = e.target.value; setDraft(v); clearTimeout(timer.current); timer.current = setTimeout(() => send(v), wait) }}
      onBlur={(e) => send(e.target.value)} />
  )
}
