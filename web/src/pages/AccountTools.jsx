// أدوات الحساب (الصلاحيات، الاسم والإيميل وكلمة السر، المسح): بتستخدمها صفحة الموظف في شؤون الموظفين وصفحة الإعدادات
import { Fragment, useEffect, useState } from 'react'
import { manageUser, myAccounts, accountAccess, setAccountAccess } from '@api'
import { PERMISSIONS, DEFAULT_EDITOR_PERMISSIONS } from '../lib/format.js'
import './Settings.css'

export const ROLE_HINT = {
  admin: 'كل حاجة، ومنها إدارة المستخدمين والإعدادات',
  editor: 'الصلاحيات اللي تختارها له بس',
  viewer: 'عرض وتصدير بس',
}

/** Checkboxes for the editor permissions. */
export function PermissionPicker({ value, onChange, disabled }) {
  const toggle = (k) => onChange(value.includes(k) ? value.filter((x) => x !== k) : [...value, k])
  return (
    <div className="perm-picker">
      {PERMISSIONS.map(([k, label, group], i) => (
        <Fragment key={k}>
          {group !== PERMISSIONS[i - 1]?.[2] && <div className="perm-group">{group}</div>}
          <label className="perm-item">
            <input type="checkbox" checked={value.includes(k)} onChange={() => toggle(k)} disabled={disabled} /> {label}
          </label>
        </Fragment>
      ))}
      <div className="row-gap">
        <button type="button" className="btn btn-link btn-sm" disabled={disabled} onClick={() => onChange([...new Set([...value, ...DEFAULT_EDITOR_PERMISSIONS])])}>تحديد الكل</button>
        <button type="button" className="btn btn-link btn-sm" disabled={disabled} onClick={() => onChange([])}>إلغاء الكل</button>
      </div>
    </div>
  )
}

/** Which Noon accounts (besides شوب, open to all) this user works on. Admins see every account; nothing to pick. */
export function NoonAccountsPicker({ userId, role, onError, onDone }) {
  const [all, setAll] = useState(null)
  const [mine, setMine] = useState([])
  const [saved, setSaved] = useState([])
  const [busy, setBusy] = useState(false)
  useEffect(() => {
    Promise.all([myAccounts(), accountAccess()]).then(([r, acc]) => {
      setAll(r.list.filter((a) => a.code !== 'shop'))
      const v = acc.filter((x) => x.profile_id === userId).map((x) => x.account_code).sort()
      setMine(v); setSaved(v)
    }).catch(() => setAll([]))
  }, [userId])
  if (!all || !all.length) return null
  if (role === 'admin') return <div className="muted small">حسابات نون: المدير بيشوف كل الحسابات.</div>
  const changed = JSON.stringify([...mine].sort()) !== JSON.stringify(saved)
  return (
    <fieldset className="noon-accts">
      <legend className="small">حسابات نون اللي بيشتغل عليها</legend>
      <label className="perm-item"><input type="checkbox" checked disabled /> شوب</label>
      {all.map((a) => (
        <label key={a.code} className="perm-item">
          <input type="checkbox" checked={mine.includes(a.code)} disabled={busy}
            onChange={() => setMine(mine.includes(a.code) ? mine.filter((x) => x !== a.code) : [...mine, a.code])} /> {a.name_ar}
        </label>
      ))}
      {changed && <button type="button" className="btn btn-sm btn-primary" disabled={busy} onClick={async () => {
        setBusy(true)
        try { await setAccountAccess(userId, mine); setSaved([...mine].sort()); onDone?.('اتحفظت الحسابات') }
        catch (e) { onError?.(e) } finally { setBusy(false) }
      }}>احفظ الحسابات</button>}
    </fieldset>
  )
}

function makePassword() {
  const abc = 'abcdefghjkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789'
  const r = crypto.getRandomValues(new Uint32Array(10))
  return Array.from(r, (n) => abc[n % abc.length]).join('')
}

// The admin edits one account: name and email, a new password (someone forgot theirs and no email goes out),
// and — for a switched-off account only — deleting it.
export function AccountEditor({ u, self, onDone, onDeleted, onError }) {
  const [name, setName] = useState(u.full_name || '')
  const [email, setEmail] = useState(u.email)
  const [pw, setPw] = useState('')
  const [showPw, setShowPw] = useState(false)
  const [busy, setBusy] = useState('')
  const [sure, setSure] = useState(false)
  async function run(kind, fn) {
    setBusy(kind)
    try { const r = await fn(); return r } catch (e) { onError(e); return null } finally { setBusy('') }
  }
  const changed = name.trim() !== (u.full_name || '') || email.trim().toLowerCase() !== u.email
  return (
    <div className="acct-edit">
      <div className="small"><b>حساب {u.full_name || u.email}</b></div>
      <form className="acct-grid" onSubmit={async (e) => {
        e.preventDefault()
        const r = await run('edit', () => manageUser(u.id, 'edit', { full_name: name, email }))
        if (r) onDone(r.message)
      }}>
        <label>الاسم<input value={name} onChange={(e) => setName(e.target.value)} aria-label="اسم المستخدم" /></label>
        <label>البريد (اسم الدخول)<input dir="ltr" type="email" value={email} onChange={(e) => setEmail(e.target.value)} aria-label="بريد المستخدم" /></label>
        <div className="acct-act"><button className="btn btn-primary btn-sm" disabled={!changed || !!busy}>{busy === 'edit' ? 'بيحفظ…' : 'حفظ البيانات'}</button></div>
      </form>
      <form className="acct-grid" onSubmit={async (e) => {
        e.preventDefault()
        const r = await run('pw', () => manageUser(u.id, 'set_password', { password: pw }))
        if (r) { onDone(r.message); setShowPw(true) }
      }}>
        <label>كلمة مرور جديدة
          <span className="acct-pw">
            <input dir="ltr" type={showPw ? 'text' : 'password'} value={pw} minLength={8} onChange={(e) => setPw(e.target.value)}
              placeholder="8 حروف أو أرقام على الأقل" aria-label="كلمة مرور جديدة" autoComplete="new-password" />
            <button type="button" className="btn btn-link btn-sm" onClick={() => setShowPw(!showPw)}>{showPw ? 'إخفاء' : 'إظهار'}</button>
            <button type="button" className="btn btn-link btn-sm" onClick={() => { setPw(makePassword()); setShowPw(true) }}>اقترح واحدة</button>
          </span>
        </label>
        <div className="acct-act"><button className="btn btn-sm" disabled={pw.length < 8 || !!busy}>{busy === 'pw' ? 'بيغيّر…' : 'غيّر كلمة المرور'}</button></div>
      </form>
      <p className="muted small">بعد ما تغيّر كلمة المرور ابعتهاله بنفسك (واتساب مثلاً) — الإيميل مش بيتبعت تلقائي.</p>
      {!self && (u.active
        ? <p className="muted small">عشان تمسح الحساب: أوقفه الأول.</p>
        : <div className="acct-del">
            {!sure
              ? <button type="button" className="btn btn-sm btn-danger" onClick={() => setSure(true)}>مسح الحساب</button>
              : <>
                  <span className="small">هيتمسح {u.email} نهائي. متأكد؟</span>
                  <button type="button" className="btn btn-sm btn-danger" disabled={!!busy} onClick={async () => {
                    const r = await run('del', () => manageUser(u.id, 'delete'))
                    if (r) onDeleted(r.message); else setSure(false)
                  }}>{busy === 'del' ? 'بيمسح…' : 'أيوه امسحه'}</button>
                  <button type="button" className="btn btn-sm" onClick={() => setSure(false)}>لأ</button>
                </>}
          </div>)}
    </div>
  )
}

