import { Fragment, useState } from 'react'
import { buyers, addBuyer, updateBuyer, listUsers, setUserAccess, inviteUser, accessLog, manageUser } from '@api'
import { ROLE, PERMISSIONS, DEFAULT_EDITOR_PERMISSIONS, dateTime } from '../lib/format.js'
import { useLoad, Loading, ErrorBox, Notice, Empty, go } from '../ui.jsx'
import PricingSettings from './PricingSettings.jsx'
import CheckRules from './CheckRules.jsx'
import TeamSections from './TeamSections.jsx'
import NotifySettings from './NotifySettings.jsx'
import SystemHealth from './SystemHealth.jsx'
import './Settings.css'

export default function Settings({ profile, tab }) {
  const isAdmin = profile.role === 'admin'
  const tabs = [['pricing', 'التسعير'], ['buyers', 'مشترو فريق Noon'], ['team', 'أقسام الفريق'], ['notify', 'الإشعارات'], ['health', 'صحة النظام'],
    isAdmin ? ['users', 'المستخدمون والصلاحيات'] : ['access', 'صلاحياتك']]
  const active = tabs.some(([k]) => k === tab) ? tab : 'pricing'
  return (
    <>
      <header className="page-head"><h1>الإعدادات</h1></header>
      <div className="chips page-tabs settings-tabs" role="tablist">
        {tabs.map(([k, label]) => (
          <button key={k} role="tab" aria-selected={active === k} className={active === k ? 'chip active' : 'chip'}
            onClick={() => go(`settings/${k}`)}>{label}</button>
        ))}
      </div>
      {active === 'pricing' && <><PricingSettings isAdmin={isAdmin} /><CheckRules isAdmin={isAdmin} /></>}
      {active === 'buyers' && <Buyers isAdmin={isAdmin} />}
      {active === 'team' && <TeamSections />}
      {active === 'notify' && <NotifySettings />}
      {active === 'health' && <SystemHealth profile={profile} />}
      {active === 'users' && <Users me={profile} />}
      {active === 'access' && <MyAccess profile={profile} />}
    </>
  )
}

function Buyers({ isAdmin }) {
  const { data, error, loading, reload } = useLoad(() => buyers(), [])
  const [name, setName] = useState('')
  const [err, setErr] = useState(null)

  async function act(fn) {
    setErr(null)
    try { await fn(); reload() } catch (e) { setErr(e) }
  }

  return (
    <section className="card">
      <h2>مشترو فريق Noon</h2>
      <p className="muted"><b>المشترين بييجوا من الموظفين:</b> أي موظف في فريق «نون» وليه «اسمه في Odoo» في <a href="#/hr/employees">شؤون الموظفين ← الموظفين</a> بيبقى مشتري هنا لوحده. الأسماء القديمة اللي مش مربوطة بموظف لسه شغالة لحد ما تكتبها عند الموظف.</p>
      <p className="muted">التكلفة بتتاخد بس من طلبات الشراء اللي فيها واحد من الأسماء دي في حقل «Buyers» في Odoo. الربط بيتم برقم المستخدم في Odoo؛ والاسم الجديد بيترط لوحده في أول تحديث لو له مستخدم في Odoo بنفس الاسم بالظبط.</p>
      {loading && <Loading />}
      <ErrorBox error={error || err} />
      {data && (
        <table className="table table-compact">
          <thead><tr><th>الاسم</th><th>مستخدم Odoo</th><th>الحالة</th>{isAdmin && <th></th>}</tr></thead>
          <tbody>
            {data.map((b) => (
              <tr key={b.id}>
                <td>{b.display_name_ar}{b.employee_id ? <span className="badge badge-ok" style={{ marginInlineStart: 6 }}>موظف</span> : null}</td>
                <td>{b.odoo_user_id ? <>{b.odoo_display_name || '—'} <small className="muted">#{b.odoo_user_id}</small></> : <span className="muted">لم يُربط بعد</span>}</td>
                <td>{b.active ? <span className="badge badge-ok">مفعّل</span> : <span className="badge badge-muted">موقوف</span>}</td>
                {isAdmin && (
                  <td>{b.employee_id ? <span className="muted small">من صفحة الموظف</span> : <button className="btn btn-sm btn-ghost" onClick={() => act(() => updateBuyer(b.id, { active: !b.active }))}>{b.active ? 'إيقاف' : 'تفعيل'}</button>}</td>
                )}
              </tr>
            ))}
          </tbody>
        </table>
      )}
      {isAdmin && (
        <form className="row-gap mt" onSubmit={(e) => { e.preventDefault(); if (name.trim()) act(async () => { await addBuyer(name.trim()); setName('') }) }}>
          <input placeholder="اسم مشتري جديد (زي ما هو في Odoo)" value={name} onChange={(e) => setName(e.target.value)} aria-label="اسم مشتري جديد" />
          <button className="btn">إضافة</button>
        </form>
      )}
    </section>
  )
}

const ROLE_HINT = {
  admin: 'كل حاجة، ومنها إدارة المستخدمين والإعدادات',
  editor: 'الصلاحيات اللي تختارها له بس',
  viewer: 'عرض وتصدير بس',
}
const permLabel = (k) => PERMISSIONS.find(([key]) => key === k)?.[1] || k

function MyAccess({ profile }) {
  const mine = profile.role === 'editor' ? (profile.permissions || []) : []
  return (
    <section className="card">
      <h2>صلاحياتك</h2>
      <p>صلاحيتك: <b>{ROLE[profile.role]}</b></p>
      {profile.role === 'editor' && (mine.length
        ? <ul className="perm-list">{mine.map((k) => <li key={k}>{permLabel(k)}</li>)}</ul>
        : <p className="muted">مفيش صلاحيات تعديل لحد دلوقتي.</p>)}
      <p className="muted small">إدارة المستخدمين والصلاحيات متاحة للمدير فقط.</p>
    </section>
  )
}

/** Checkboxes for the editor permissions. */
function PermissionPicker({ value, onChange, disabled }) {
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

function InviteForm({ onInvited }) {
  const blank = { email: '', fullName: '', role: 'editor', permissions: [...DEFAULT_EDITOR_PERMISSIONS] }
  const [f, setF] = useState(blank)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState(null)
  const [result, setResult] = useState(null)
  const [copied, setCopied] = useState(false)

  async function submit(e) {
    e.preventDefault()
    setBusy(true); setError(null); setResult(null); setCopied(false)
    try {
      const r = await inviteUser({ ...f, permissions: f.role === 'editor' ? f.permissions : [] })
      setResult(r); setF(blank); onInvited()
    } catch (err) { setError(err) } finally { setBusy(false) }
  }

  return (
    <form className="invite-form" onSubmit={submit}>
      <h3>دعوة مستخدم جديد</h3>
      <div className="field-row">
        <label className="field">البريد الإلكتروني
          <input type="email" dir="ltr" value={f.email} onChange={(e) => setF({ ...f, email: e.target.value })} required placeholder="name@example.com" />
        </label>
        <label className="field">الاسم (اختياري)
          <input value={f.fullName} onChange={(e) => setF({ ...f, fullName: e.target.value })} />
        </label>
        <label className="field">الصلاحية
          <select value={f.role} onChange={(e) => setF({ ...f, role: e.target.value })} aria-label="صلاحية المدعو">
            {Object.entries(ROLE).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
          </select>
        </label>
      </div>
      <div className="muted small">{ROLE_HINT[f.role]}</div>
      {f.role === 'editor' && <PermissionPicker value={f.permissions} onChange={(permissions) => setF({ ...f, permissions })} />}
      <ErrorBox error={error} />
      {result && (result.emailed ? <Notice>{result.message}</Notice> : (
        <div className="alert alert-warn invite-link" role="status">
          <div>{result.message}</div>
          <div className="row-gap">
            <input readOnly dir="ltr" value={result.link} onFocus={(e) => e.target.select()} aria-label="لينك الدعوة" />
            <button type="button" className="btn btn-sm" onClick={async () => {
              try { await navigator.clipboard.writeText(result.link); setCopied(true) } catch { /* select manually */ }
            }}>{copied ? 'اتنسخ ✓' : 'نسخ اللينك'}</button>
          </div>
        </div>
      ))}
      <div className="row-gap">
        <button className="btn btn-primary" disabled={busy || (f.role === 'editor' && f.permissions.length === 0)}>
          {busy ? 'جاري الإرسال…' : 'إرسال الدعوة'}
        </button>
        {f.role === 'editor' && f.permissions.length === 0 && <span className="small warn-text">اختار صلاحية واحدة على الأقل</span>}
      </div>
    </form>
  )
}

function Users({ me }) {
  const { data, error, loading, reload } = useLoad(() => listUsers(), [])
  const log = useLoad(() => accessLog(20), [])
  const [err, setErr] = useState(null)
  const [ok, setOk] = useState('')
  const [open, setOpen] = useState(null)          // {id, role}: editor permissions being chosen for this user
  const [perms, setPerms] = useState([])
  const [reinviting, setReinviting] = useState(null)
  const [acct, setAcct] = useState(null)          // id of the account whose details are open for editing

  const refresh = () => { reload(); log.reload() }
  async function save(u, role, active, permissions = null) {
    setErr(null); setOk('')
    try {
      await setUserAccess(u.id, role, active, permissions)
      setOk(`تم تحديث ${u.full_name || u.email}`); setOpen(null); refresh()
    } catch (e) { setErr(e) }
  }
  function changeRole(u, role) {
    if (role === 'editor') {
      // becoming an editor: choose the permissions first, then save both together
      setOpen({ id: u.id, role }); setPerms(u.role === 'editor' ? u.permissions : [...DEFAULT_EDITOR_PERMISSIONS]); return
    }
    setOpen(null); save(u, role, u.active)
  }
  async function reinvite(u) {
    setErr(null); setOk(''); setReinviting(u.id)
    try {
      const r = await inviteUser({ email: u.email, fullName: u.full_name, role: u.role, permissions: u.permissions })
      setOk(r.emailed ? r.message : `${r.message} — اللينك: ${r.link}`); refresh()
    } catch (e) { setErr(e) } finally { setReinviting(null) }
  }

  return (
    <section className="card">
      <h2>المستخدمون والصلاحيات</h2>
      <p className="muted"><b>كل مستخدم هنا هو موظف</b> في <a href="#/hr/employees">شؤون الموظفين</a>: أول ما يتعمله حساب (دعوة أو عمل حساب لنفسه) بيظهر هناك «جديد» عشان تكمّل بياناته (الكود والفريق والبصمة والمواعيد). والصلاحيات بتتظبط من هنا.</p>
      <p className="muted">ادعي أي حد بإيميله، والدعوة بتوصله على الإيميل يدخل منها ويختار كلمة المرور. المدير: كل حاجة. المحرر: الصلاحيات اللي تختارها له. المشاهد: عرض وتصدير بس.</p>
      <InviteForm onInvited={refresh} />

      {loading && <Loading />}
      <ErrorBox error={error || err} />
      {ok && <Notice>{ok}</Notice>}
      {data && data.length === 0 && <Empty>لا يوجد مستخدمون.</Empty>}
      {data && data.length > 0 && (
        <div className="table-wrap">
          <table className="table table-compact users-table">
            <thead><tr><th>الاسم</th><th>البريد</th><th>الحالة</th><th>الصلاحية</th><th>صلاحيات المحرر</th><th></th></tr></thead>
            <tbody>
              {data.map((u) => {
                const self = u.id === me.id
                const pending = !u.accepted && u.invited_at
                return (
                  <FragmentRow key={u.id}>
                    <tr>
                      <td>{u.full_name || '—'}{u.invited_by_name && <div className="muted small">دعوة من {u.invited_by_name}</div>}</td>
                      <td dir="ltr" className="mono">{u.email}</td>
                      <td>
                        {self ? <span className="badge badge-ok">أنت</span>
                          : !u.active ? <span className="badge badge-muted">موقوف</span>
                          : pending ? <span className="badge badge-warn" title={`اتبعتت ${dateTime(u.invited_at)}`}>دعوة لم تُقبل بعد</span>
                          : <span className="badge badge-ok">مفعّل</span>}
                        {u.last_sign_in_at && <div className="muted small">آخر دخول: {dateTime(u.last_sign_in_at)}</div>}
                      </td>
                      <td>
                        <select value={open?.id === u.id ? open.role : u.role} disabled={self} onChange={(e) => changeRole(u, e.target.value)} aria-label={`صلاحية ${u.email}`}>
                          {Object.entries(ROLE).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
                        </select>
                      </td>
                      <td className="perm-cell">
                        {u.role === 'admin' ? <span className="muted small">كل الصلاحيات</span>
                          : u.role === 'viewer' ? <span className="muted small">عرض وتصدير</span>
                          : <>
                              <span className="small">{DEFAULT_EDITOR_PERMISSIONS.every((k) => u.permissions.includes(k))
                                ? ['كل صلاحيات المحرر', ...u.permissions.filter((k) => !DEFAULT_EDITOR_PERMISSIONS.includes(k)).map(permLabel)].join(' + ')
                                : u.permissions.length ? u.permissions.map(permLabel).join('، ') : 'بدون صلاحيات'}</span>
                              <button type="button" className="btn btn-link btn-sm" aria-label={`تعديل صلاحيات ${u.email}`}
                                onClick={() => { setOpen(open?.id === u.id ? null : { id: u.id, role: 'editor' }); setPerms(u.permissions) }}>
                                {open?.id === u.id ? 'إغلاق' : 'تعديل'}
                              </button>
                            </>}
                      </td>
                      <td className="row-actions">
                        {!self && pending && u.active && (
                          <button className="btn btn-sm btn-ghost" disabled={reinviting === u.id} onClick={() => reinvite(u)}>إعادة إرسال الدعوة</button>
                        )}
                        <button className="btn btn-sm btn-ghost" aria-label={`تعديل حساب ${u.email}`}
                          onClick={() => { setAcct(acct === u.id ? null : u.id); setOpen(null) }}>{acct === u.id ? 'إغلاق' : 'تعديل الحساب'}</button>
                        {!self && (
                          <button className={`btn btn-sm ${u.active ? 'btn-ghost' : 'btn-primary'}`} onClick={() => save(u, u.role, !u.active)}>
                            {u.active ? 'إيقاف' : 'تفعيل'}
                          </button>
                        )}
                      </td>
                    </tr>
                    {acct === u.id && (
                      <tr className="details-row">
                        <td colSpan={6}>
                          <AccountEditor u={u} self={self} onDone={(msg) => { setOk(msg); setErr(null); refresh() }}
                            onDeleted={(msg) => { setOk(msg); setErr(null); setAcct(null); refresh() }} onError={(e) => { setErr(e); setOk('') }} />
                        </td>
                      </tr>
                    )}
                    {open?.id === u.id && (
                      <tr className="details-row">
                        <td colSpan={6}>
                          <div className="small"><b>صلاحيات المحرر {u.full_name || u.email}</b></div>
                          <PermissionPicker value={perms} onChange={setPerms} />
                          <div className="row-gap">
                            <button className="btn btn-primary btn-sm" disabled={perms.length === 0}
                              onClick={() => save(u, open.role, u.active, perms)}>حفظ الصلاحيات</button>
                            <button className="btn btn-sm" onClick={() => setOpen(null)}>إلغاء</button>
                          </div>
                        </td>
                      </tr>
                    )}
                  </FragmentRow>
                )
              })}
            </tbody>
          </table>
        </div>
      )}

      {log.data && log.data.length > 0 && (
        <details className="access-log">
          <summary>سجل تغييرات المستخدمين (آخر {log.data.length})</summary>
          <table className="table table-compact">
            <thead><tr><th>التاريخ</th><th>المستخدم</th><th>التغيير</th></tr></thead>
            <tbody>
              {log.data.map((l) => (
                <tr key={l.id}>
                  <td>{dateTime(l.changed_at)}</td>
                  <td dir="ltr" className="mono">{l.email}</td>
                  <td>{describeChange(l)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </details>
      )}
    </section>
  )
}

function makePassword() {
  const abc = 'abcdefghjkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789'
  const r = crypto.getRandomValues(new Uint32Array(10))
  return Array.from(r, (n) => abc[n % abc.length]).join('')
}

// The admin edits one account: name and email, a new password (someone forgot theirs and no email goes out),
// and — for a switched-off account only — deleting it.
function AccountEditor({ u, self, onDone, onDeleted, onError }) {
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

function FragmentRow({ children }) {
  return <>{children}</>
}

function describeChange(l) {
  const n = l.new_value || {}
  const o = l.old_value || {}
  if (n.password) return 'كلمة مرور جديدة من المدير'
  if (n.email !== undefined || n.full_name !== undefined) {
    const p = []
    if (n.email !== undefined && n.email !== o.email) p.push(`البريد: ${o.email} ← ${n.email}`)
    if (n.full_name !== undefined && n.full_name !== o.full_name) p.push(`الاسم: ${o.full_name || '—'} ← ${n.full_name}`)
    if (p.length) return p.join(' — ')
  }
  if (l.action === 'invited' || l.action === 're_invited') {
    return `${l.action === 'invited' ? 'دعوة' : 'إعادة دعوة'} — ${ROLE[n.role] || n.role}` +
      (n.role === 'editor' ? `: ${(n.permissions || []).map(permLabel).join('، ')}` : '')
  }
  const parts = []
  if (o.role !== n.role) parts.push(`الصلاحية: ${ROLE[o.role] || o.role} ← ${ROLE[n.role] || n.role}`)
  if (o.active !== n.active) parts.push(n.active ? 'تفعيل' : 'إيقاف')
  const added = (n.permissions || []).filter((k) => !(o.permissions || []).includes(k))
  const removed = (o.permissions || []).filter((k) => !(n.permissions || []).includes(k))
  if (n.role === 'editor' && added.length) parts.push(`إضافة: ${added.map(permLabel).join('، ')}`)
  if (n.role === 'editor' && removed.length) parts.push(`سحب: ${removed.map(permLabel).join('، ')}`)
  return parts.join(' — ') || 'تحديث'
}
