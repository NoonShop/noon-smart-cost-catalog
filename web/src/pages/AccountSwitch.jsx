// Which Noon account the site is on (شوب، ستوركو، ميجا…). Shown only to someone with more than one account.
// Switching starts every page over on the chosen account; Odoo, HR and notifications are the same on all of them.
import { useEffect, useState } from 'react'
import { myAccounts, setAccount, currentAccount } from '@api'
import './AccountSwitch.css'

export default function AccountSwitch() {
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
            className={a.code === cur.code ? 'nacct-opt on' : 'nacct-opt'} aria-pressed={a.code === cur.code}
            title={a.ready ? `افتح حساب ${a.name_ar}` : 'الحساب ده لسه بيتجهز'}
            onClick={() => { if (a.code !== cur.code) { setBusy(true); setAccount(a).catch(() => setBusy(false)) } }}>
            {a.name_ar}
          </button>
        ))}
      </div>
    </div>
  )
}
