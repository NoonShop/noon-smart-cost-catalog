import { useState } from 'react'
import { buyers, addBuyer, updateBuyer, accessLog, companyPeople, linkBuyer, profiles, myAccounts, accountAccess, setAccountAccess } from '@api'
import { ROLE, PERMISSIONS, dateTime } from '../lib/format.js'
import { useLoad, Loading, ErrorBox, go } from '../ui.jsx'
import PricingSettings from './PricingSettings.jsx'
import CheckRules from './CheckRules.jsx'
import TeamSections from './TeamSections.jsx'
import NotifySettings from './NotifySettings.jsx'
import SystemHealth from './SystemHealth.jsx'
import { accountColor } from './AccountSwitch.jsx'
import './Settings.css'

export default function Settings({ profile, tab }) {
  const isAdmin = profile.role === 'admin'
  const tabs = [['pricing', 'التسعير'], ['buyers', 'المشترين'], ['team', 'أقسام الفريق'], ['notify', 'الإشعارات'], ['health', 'صحة النظام'],
    isAdmin ? ['users', 'المستخدمين'] : ['access', 'صلاحياتك']]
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
      {active === 'buyers' && <Buyers isAdmin={isAdmin} canLink={isAdmin || (profile.permissions || []).includes('hr_manage')} />}
      {active === 'team' && <TeamSections />}
      {active === 'notify' && <NotifySettings />}
      {active === 'health' && <SystemHealth profile={profile} />}
      {active === 'users' && <UsersMoved />}
      {active === 'access' && <MyAccess profile={profile} />}
    </>
  )
}

function Buyers({ isAdmin, canLink }) {
  const { data, error, loading, reload } = useLoad(() => Promise.all([buyers(), companyPeople().catch(() => [])]), [])
  const [name, setName] = useState('')
  const [err, setErr] = useState(null)
  const [team, setTeam] = useState('noon')

  async function act(fn) {
    setErr(null)
    try { await fn(); reload() } catch (e) { setErr(e) }
  }
  const [list, people] = data || [[], []]
  const key = (p) => p.team_code || String(p.team_id)
  const free = people.filter((p) => p.active && !list.some((b) => b.employee_id === p.id))
  // نون: كل أسماء المشترين (تبع فريق نون زي ما هي) + موظفين نون اللي لسه مالهمش اسم مشتري
  const noonExtra = free.filter((p) => key(p) === 'noon')
  const teams = [['noon', 'نون', list.length + noonExtra.length],
    ...[...new Map(people.filter((p) => p.team_id && p.active && key(p) !== 'noon').map((p) => [key(p), p.team_name])).entries()]
      .map(([k, n]) => [k, n, people.filter((p) => p.active && key(p) === k).length])]

  return (
    <section className="card">
      <h2>المشترين</h2>
      <p className="muted">التكلفة من Odoo بقت متوسط سعر الشراء في آخر 3 شهور، موزون بالكمية، من أي مشتري (الطلبات اللي 20 قطعة أو أقل بتتساب لو فيه غيرها). الأسماء دي بتظهر في المشترين بتوع كل تكلفة، وبتربط كل اسم بالموظف بتاعه من عمود «الموظف»؛ مش بتغيّر حاجة في حساب التكلفة. وأي موظف جديد تحطه في فريق من <a href="#/hr/employees">شؤون الموظفين</a> بيظهر هنا تحت فريقه.</p>
      {loading && <Loading />}
      <ErrorBox error={error || err} />
      {data && <>
        <div className="chips" role="tablist">
          {teams.map(([k, n, c]) => <button key={k} className={team === k ? 'chip active' : 'chip'} onClick={() => setTeam(k)}>{n} ({c})</button>)}
        </div>
        {team === 'noon' ? <>
          <table className="table table-compact" aria-label="مشترين نون">
            <thead><tr><th>الاسم في Odoo</th><th>مستخدم Odoo</th><th>الموظف</th><th>الحالة</th>{isAdmin && <th></th>}</tr></thead>
            <tbody>
              {list.map((b) => {
                const emp = people.find((p) => p.id === b.employee_id)
                return (
                  <tr key={b.id}>
                    <td>{b.display_name_ar}</td>
                    <td>{b.odoo_user_id ? <>{b.odoo_display_name || '—'} <small className="muted">#{b.odoo_user_id}</small></> : <span className="muted">لم يُربط بعد</span>}</td>
                    <td>
                      {emp ? <><a href={`#/hr/employee/${emp.id}`}>{emp.full_name}</a>{canLink && <button className="btn btn-link btn-sm" onClick={() => act(() => linkBuyer(b.id, null))}>فك الربط</button>}
                          {emp.team_code !== 'noon' ? <div className="small warn-text">الموظف ده مش في فريق نون</div> : null}</>
                        : canLink ? (
                          <select aria-label={`اربط ${b.display_name_ar} بموظف`} value="" onChange={(e) => e.target.value && act(() => linkBuyer(b.id, e.target.value))}>
                            <option value="">اربطه بموظف…</option>
                            {free.map((p) => <option key={p.id} value={p.id}>{p.full_name}{p.team_name ? ` (${p.team_name})` : ''}</option>)}
                          </select>
                        ) : <span className="muted">مش مربوط لسه</span>}
                    </td>
                    <td>{b.active ? <span className="badge badge-ok">مفعّل</span> : <span className="badge badge-muted">موقوف</span>}</td>
                    {isAdmin && <td>{b.employee_id ? <span className="muted small">من صفحة الموظف</span> : <button className="btn btn-sm btn-ghost" onClick={() => act(() => updateBuyer(b.id, { active: !b.active }))}>{b.active ? 'إيقاف' : 'تفعيل'}</button>}</td>}
                  </tr>
                )
              })}
              {noonExtra.map((p) => (
                <tr key={p.id}>
                  <td dir="auto">{p.odoo_name || <span className="muted">لسه مالوش اسم في Odoo</span>}</td>
                  <td><span className="muted">—</span></td>
                  <td><a href={`#/hr/employee/${p.id}`}>{p.full_name}</a></td>
                  <td><span className="badge badge-muted">مش مشتري لسه</span></td>
                  {isAdmin && <td></td>}
                </tr>
              ))}
            </tbody>
          </table>
          {isAdmin && (
            <form className="row-gap mt" onSubmit={(e) => { e.preventDefault(); if (name.trim()) act(async () => { await addBuyer(name.trim()); setName('') }) }}>
              <input placeholder="اسم مشتري جديد (زي ما هو في Odoo)" value={name} onChange={(e) => setName(e.target.value)} aria-label="اسم مشتري جديد" />
              <button className="btn">إضافة</button>
            </form>
          )}
        </> : <>
          <table className="table table-compact" aria-label="موظفين الفريق">
            <thead><tr><th>الموظف</th><th>اسمه في Odoo</th></tr></thead>
            <tbody>
              {people.filter((p) => p.active && key(p) === team).map((p) => (
                <tr key={p.id}><td><a href={`#/hr/employee/${p.id}`}>{p.full_name}</a></td><td dir="auto">{p.odoo_name || '—'}</td></tr>
              ))}
            </tbody>
          </table>
        </>}
      </>}
    </section>
  )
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

// المستخدمين بقوا هم الموظفين: بيتداروا من شؤون الموظفين ← الموظفين. هنا السجل بس.
function UsersMoved() {
  const log = useLoad(() => accessLog(30), [])
  return (
    <section className="card">
      <h2>المستخدمين = الموظفين</h2>
      <p>كل مستخدم على الموقع هو موظف. الدعوة والصلاحيات وكلمة السر والإيقاف بقوا كلهم من صفحة الموظف في شؤون الموظفين.</p>
      <button className="btn btn-primary" onClick={() => go('hr/employees')}>افتح الموظفين</button>
      <NoonAccountsTable />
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

// Which Noon accounts each user opens (0137: شوب too — only those given it; the manager sees them all).
// Same setting as on the employee's page — here all users at once.
function NoonAccountsTable() {
  const { data, error, loading, reload } = useLoad(async () => {
    const [people, acc, access] = await Promise.all([profiles(), myAccounts(), accountAccess()])
    return { people, accounts: acc.list, access }
  }, [])
  const [busy, setBusy] = useState(null)
  const [err, setErr] = useState(null)
  if (loading && !data) return <Loading />
  if (error) return <ErrorBox error={error} onRetry={reload} />
  if (!data.accounts.length) return null
  const users = data.people.filter((p) => p.active)
  const has = (id, code) => data.access.some((x) => x.profile_id === id && x.account_code === code)
  async function toggle(u, code) {
    const now = data.access.filter((x) => x.profile_id === u.id).map((x) => x.account_code)
    const next = now.includes(code) ? now.filter((c) => c !== code) : [...now, code]
    setBusy(u.id + code); setErr(null)
    try { await setAccountAccess(u.id, next); await reload() } catch (x) { setErr(x) } finally { setBusy(null) }
  }
  return (
    <div className="noon-acct-table">
      <h3>حسابات نون لكل مستخدم</h3>
      <p className="muted small">علّم الحسابات اللي كل واحد يفتحها — شوب كمان. اللي مالوش ولا حساب مش هيشوف الكتالوج ولا مهام الفريق (شؤون الموظفين بتفضل عادي). المدير بيشوف كل الحسابات. التغيير بيتحفظ على طول، وبيبان للمستخدم لما يفتح الموقع تاني.</p>
      <ErrorBox error={err} />
      <table className="table table-compact">
        <thead>
          <tr>
            <th>المستخدم</th>
            {data.accounts.map((a) => <th key={a.code}><span className="nacct-dot" style={{ background: accountColor(a.code) }} /> {a.name_ar}</th>)}
          </tr>
        </thead>
        <tbody>
          {users.map((u) => {
            const none = u.role !== 'admin' && !data.access.some((x) => x.profile_id === u.id)
            return (
              <tr key={u.id}>
                <td>{u.full_name || u.email}
                  {u.role === 'admin' && <small className="muted"> · مدير</small>}
                  {u.role === 'viewer' && <small className="muted"> · موظف</small>}
                  {none && <small className="t-warn"> · مالوش حساب</small>}
                </td>
                {data.accounts.map((a) => (
                  <td key={a.code}>
                    <input type="checkbox" aria-label={`${u.full_name || u.email}: ${a.name_ar}`}
                      checked={u.role === 'admin' || has(u.id, a.code)} disabled={u.role === 'admin' || busy !== null}
                      onChange={() => toggle(u, a.code)} />
                  </td>
                ))}
              </tr>
            )
          })}
        </tbody>
      </table>
    </div>
  )
}
