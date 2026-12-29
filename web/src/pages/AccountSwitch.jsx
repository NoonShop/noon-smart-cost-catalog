// Which Noon account the site is on (شوب، ستوركو، ميجا…). Shown only to someone with more than one account.
// Switching starts every page over on the chosen account; Odoo, HR and notifications are the same on all of them.
import { useEffect, useRef, useState } from 'react'
import { myAccounts, setAccount, currentAccount } from '@api'
import './AccountSwitch.css'

// each account's colour (a dot beside its name, so the open account is recognised at a glance)
const COLORS = { shop: '#EFC000', storeco: '#1D9E75', mega: '#7F77DD' }
export const accountColor = (code) => COLORS[code] || '#878787'

// The top bar's account picker (owner's choice, 2026-12-29): the open account's name with its colour; a click opens
// the list (and «الكل مع بعض» for the manager). Shown only to someone with more than one account.
export default function AccountSwitch({ admin = false, allOpen = false }) {
  const [list, setList] = useState(null)
  const [open, setOpen] = useState(false)
  const [busy, setBusy] = useState(false)
  const box = useRef(null)
  const cur = currentAccount()
  useEffect(() => {
    myAccounts().then((r) => setList(r.list)).catch(() => setList(null))
  }, [])
  useEffect(() => {
    document.body.dataset.account = cur.code
  }, [cur.code])
  useEffect(() => {
    if (!open) return undefined
    const close = (e) => { if (box.current && !box.current.contains(e.target)) setOpen(false) }
    const esc = (e) => { if (e.key === 'Escape') setOpen(false) }
    document.addEventListener('mousedown', close)
    document.addEventListener('keydown', esc)
    return () => { document.removeEventListener('mousedown', close); document.removeEventListener('keydown', esc) }
  }, [open])
  // shown with two accounts or more, and with one that isn't شوب (so nobody wonders which account this is)
  if (!list || !list.length || (list.length < 2 && list[0].code === 'shop')) return null
  const pick = (a) => {
    setOpen(false)
    if (a.code !== cur.code) { setBusy(true); setAccount(a).catch(() => setBusy(false)) } else if (allOpen) window.location.hash = '#/'
  }
  return (
    <div className="nacct" ref={box}>
      <button type="button" className="nacct-chip" aria-haspopup="menu" aria-expanded={open} disabled={busy}
        title="حساب نون اللي شغال عليه" onClick={() => setOpen(!open)}>
        {allOpen ? <><i className="nacct-all-ico" aria-hidden="true">▦</i>الكل مع بعض</>
          : <><span className="nacct-dot" style={{ background: accountColor(cur.code) }} aria-hidden="true" />{cur.name_ar}</>}
        <span className="nacct-caret" aria-hidden="true">▾</span>
      </button>
      {open && (
        <div className="nacct-menu" role="menu" aria-label="حسابات نون">
          {list.map((a) => {
            const on = a.code === cur.code && !allOpen
            return (
              <button key={a.code} type="button" role="menuitemradio" aria-checked={on} disabled={!a.ready}
                className={on ? 'nacct-item on' : 'nacct-item'} title={a.ready ? '' : 'الحساب ده لسه بيتجهز'} onClick={() => pick(a)}>
                <span className="nacct-dot" style={{ background: accountColor(a.code) }} aria-hidden="true" />{a.name_ar}
                {on && <span className="nacct-check" aria-hidden="true">✓</span>}
              </button>
            )
          })}
          {admin && <>
            <div className="nacct-sep" role="separator" />
            <button type="button" role="menuitemradio" aria-checked={allOpen} className={allOpen ? 'nacct-item on' : 'nacct-item'}
              onClick={() => { setOpen(false); window.location.hash = '#/all-accounts' }}>
              <i className="nacct-all-ico" aria-hidden="true">▦</i>الكل مع بعض
              {allOpen && <span className="nacct-check" aria-hidden="true">✓</span>}
            </button>
          </>}
        </div>
      )}
    </div>
  )
}

// a link of another Noon account («@storeco/product/X», from a notification or its e-mail): open that account, then
// the page. An account this person doesn't have: the page on the account that is open.
export function AccountJump({ code, to }) {
  useEffect(() => {
    const cur = currentAccount()
    if (code === cur.code) { window.location.replace(`#/${to}`); return }
    myAccounts().then((r) => {
      const a = r.list.find((x) => x.code === code && x.ready)
      if (a) setAccount(a, to)
      else window.location.replace(`#/${to}`)
    }).catch(() => window.location.replace(`#/${to}`))
  }, [code, to])
  return <div className="center-page"><p className="muted">بيفتح الحساب…</p></div>
}

// nobody gave this person a Noon account yet: a word instead of empty pages
export function NoAccount() {
  return (
    <div className="center-page"><div className="card" style={{ maxWidth: 460, textAlign: 'center' }}>
      <h2>مفيش حساب نون متاح ليك</h2>
      <p className="muted">المدير لسه ماحددلكش أنهي حساب (شوب، ستوركو، ميجا) تشتغل عليه. كلّمه يعلّملك الحساب من الإعدادات ← المستخدمين.</p>
    </div></div>
  )
}
