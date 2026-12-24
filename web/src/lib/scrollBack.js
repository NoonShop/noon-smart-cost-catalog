// Put the window back at a remembered height after coming back to a list. The list may still be growing (rows,
// pictures, numbers loading) when the page shows, so this keeps trying for a few seconds until the page is tall enough
// and the position holds — and stops as soon as the person scrolls or clicks themselves.
export function scrollBack(y, { tries = 40, every = 100, onDone } = {}) {
  if (!y) { onDone?.(); return () => {} }
  let n = 0
  let stopped = false
  const stop = () => { stopped = true }
  const events = ['wheel', 'touchstart', 'keydown', 'mousedown']
  events.forEach((e) => window.addEventListener(e, stop, { passive: true, once: true }))
  let over = false
  const done = () => { if (over) return; over = true; events.forEach((e) => window.removeEventListener(e, stop)); onDone?.() }
  const step = () => {
    if (stopped) return done()
    const max = document.documentElement.scrollHeight - window.innerHeight
    window.scrollTo(0, Math.min(y, max))
    n += 1
    if ((max >= y && Math.abs(window.scrollY - y) < 4 && n > 3) || n >= tries) return done()
    setTimeout(step, every)
  }
  requestAnimationFrame(step)
  return () => { stopped = true; done() }
}
