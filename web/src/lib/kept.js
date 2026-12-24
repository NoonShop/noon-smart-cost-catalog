import { useEffect, useRef, useState } from 'react'

// A page's own choices (filters, search, sort, tab, period) kept for the visit: open a product, come back, and the
// page is as it was. Like useState, but the value is remembered per page address in this tab (sessionStorage), so it
// also survives a reload. Plain values only (text, numbers, true/false, plain objects and lists).
const PREFIX = 'kept.v1:'
const mem = new Map()
const here = () => window.location.hash.replace(/^#\/?/, '')

function read(k) {
  if (mem.has(k)) return mem.get(k)
  try {
    const v = sessionStorage.getItem(PREFIX + k)
    if (v !== null) { const x = JSON.parse(v); mem.set(k, x); return x }
  } catch { /* storage off or broken value: start fresh */ }
  return undefined
}
function write(k, v) {
  mem.set(k, v)
  try { sessionStorage.setItem(PREFIX + k, JSON.stringify(v)) } catch { /* full or off: memory still has it */ }
}

/** useState that the page gets back when the person returns to it. `name` = unique within the page. */
export function useKept(name, init) {
  const key = useRef(`${here()}|${name}`).current
  const [v, setV] = useState(() => {
    const s = read(key)
    return s !== undefined ? s : typeof init === 'function' ? init() : init
  })
  useEffect(() => { write(key, v) }, [key, v])
  return [v, setV]
}
