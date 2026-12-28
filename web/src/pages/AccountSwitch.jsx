// Which Noon account the site is on (شوب، ستوركو، ميجا…). Shown only to someone with more than one account.
// Switching starts every page over on the chosen account; Odoo, HR and notifications are the same on all of them.
import { useEffect, useState } from 'react'
import { myAccounts, setAccount, currentAccount } from '@api'
import './AccountSwitch.css'

export default function AccountSwitch({ admin = false, allOpen = false }) {
  const [list, setList] = useState(null)
  const [busy, setBusy] = useState(false)
  const cur = currentAccount()
  useEffect(() => {
    myAccounts().then((r) => setList(r.list)).catch(() => setList(null))
  }, [])
  useEffect(() => {
    document.body.dataset.account = cur.code
  }, [cur.code])
  if (!list || list.length < 2) return null
  return (
    <div className="nacct" role="group" aria-label="حساب نون">
      <span className="nacct-label">حساب نون</span>
      <div className="nacct-opts">
        {list.map((a) => (
          <button key={a.code} type="button" disabled={busy || !a.ready}
            className={a.code === cur.code && !allOpen ? 'nacct-opt on' : 'nacct-opt'} aria-pressed={a.code === cur.code && !allOpen}
            title={a.ready ? `افتح حساب ${a.name_ar}` : 'الحساب ده لسه بيتجهز'}
            onClick={() => {
              if (a.code !== cur.code) { setBusy(true); setAccount(a).catch(() => setBusy(false)) } else if (allOpen) window.location.hash = '#/'
            }}>
            {a.name_ar}
          </button>
        ))}
        {admin && (
          <button type="button" className={allOpen ? 'nacct-opt on' : 'nacct-opt'} aria-pressed={allOpen}
            title="أرقام كل الحسابات جنب بعض" onClick={() => { window.location.hash = '#/all-accounts' }}>الكل</button>
        )}
      </div>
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
