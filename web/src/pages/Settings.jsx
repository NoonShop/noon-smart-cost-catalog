import { useState } from 'react'
import { buyers, addBuyer, updateBuyer, accessLog, companyPeople, linkBuyer } from '@api'
import { ROLE, PERMISSIONS, dateTime } from '../lib/format.js'
import { useLoad, Loading, ErrorBox, go } from '../ui.jsx'
import PricingSettings from './PricingSettings.jsx'
import CheckRules from './CheckRules.jsx'
import TeamSections from './TeamSections.jsx'
import NotifySettings from './NotifySettings.jsx'
import SystemHealth from './SystemHealth.jsx'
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
  const teams = [...new Map(people.filter((p) => p.team_id && p.active).map((p) => [p.team_code || String(p.team_id), p.team_name])).entries()]
  if (!teams.some(([k]) => k === 'noon')) teams.unshift(['noon', 'نون'])
  const members = people.filter((p) => p.active && (p.team_code || String(p.team_id)) === team)
  const buyerOf = (empId) => list.find((b) => b.employee_id === empId)
  const free = people.filter((p) => p.active && !list.some((b) => b.employee_id === p.id))

  return (
    <section className="card">
      <h2>المشترين</h2>
      <p className="muted">المشترين هم موظفين الفريق. أي موظف تضيفه لفريق من <a href="#/hr/employees">شؤون الموظفين ← الموظفين</a> بيظهر هنا تحت فريقه، ولو في فريق نون وليه «اسمه في Odoo» بيبقى مشتري نون: التكلفة بتتحسب من طلبات الشراء اللي باسمه في حقل «Buyers» في Odoo.</p>
      {loading && <Loading />}
      <ErrorBox error={error || err} />
      {data && <>
        <div className="chips" role="tablist">
          {teams.map(([k, n]) => <button key={k} className={team === k ? 'chip active' : 'chip'} onClick={() => setTeam(k)}>{n} ({people.filter((p) => p.active && (p.team_code || String(p.team_id)) === k).length})</button>)}
        </div>
        <table className="table table-compact" aria-label="موظفين الفريق">
          <thead><tr><th>الموظف</th><th>اسمه في Odoo</th>{team === 'noon' && <th>مشتري نون</th>}</tr></thead>
          <tbody>
            {members.map((p) => {
              const b = buyerOf(p.id)
              return (
                <tr key={p.id}>
                  <td><a href={`#/hr/employee/${p.id}`}>{p.full_name}</a>{p.code ? <small className="muted"> · {p.code}</small> : null}</td>
                  <td dir="auto">{p.odoo_name || <span className="muted">لسه — اكتبه من صفحة الموظف أو اربطه بمشتري تحت</span>}</td>
                  {team === 'noon' && <td>{!b ? <span className="muted">—</span> : b.odoo_user_id ? <span className="badge badge-ok">مربوط بـ Odoo #{b.odoo_user_id}</span> : <span className="badge badge-warn">هيتربط في أول تحديث</span>}</td>}
                </tr>
              )
            })}
          </tbody>
        </table>
        {members.length === 0 && <p className="muted">مفيش موظفين في الفريق ده لسه.</p>}
        {team !== 'noon' && <p className="muted small">حساب التكلفة من المشترين لسه لفريق نون بس.</p>}

        {team === 'noon' && <>
          <h3>أسماء المشترين في Odoo</h3>
          <p className="muted small">اربط كل اسم بالموظف بتاعه. الربط برقم Odoo بيفضل زي ما هو، والموظف بيتنقل لفريق نون لو مالوش فريق.</p>
          <table className="table table-compact" aria-label="أسماء المشترين">
            <thead><tr><th>الاسم في Odoo</th><th>مستخدم Odoo</th><th>الحالة</th><th>الموظف</th>{isAdmin && <th></th>}</tr></thead>
            <tbody>
              {list.map((b) => {
                const emp = people.find((p) => p.id === b.employee_id)
                return (
                  <tr key={b.id}>
                    <td>{b.display_name_ar}</td>
                    <td>{b.odoo_user_id ? <>{b.odoo_display_name || '—'} <small className="muted">#{b.odoo_user_id}</small></> : <span className="muted">لم يُربط بعد</span>}</td>
                    <td>{b.active ? <span className="badge badge-ok">مفعّل</span> : <span className="badge badge-muted">موقوف</span>}{emp && emp.team_code !== 'noon' ? <div className="small warn-text">الموظف مش في فريق نون</div> : null}</td>
                    <td>
                      {emp ? <>{emp.full_name}{canLink && <button className="btn btn-link btn-sm" onClick={() => act(() => linkBuyer(b.id, null))}>فك الربط</button>}</>
                        : canLink ? (
                          <select aria-label={`اربط ${b.display_name_ar} بموظف`} value="" onChange={(e) => e.target.value && act(() => linkBuyer(b.id, e.target.value))}>
                            <option value="">اربطه بموظف…</option>
                            {free.map((p) => <option key={p.id} value={p.id}>{p.full_name}{p.team_name ? ` (${p.team_name})` : ''}</option>)}
                          </select>
                        ) : <span className="muted">مش مربوط</span>}
                    </td>
                    {isAdmin && <td>{b.employee_id ? <span className="muted small">من صفحة الموظف</span> : <button className="btn btn-sm btn-ghost" onClick={() => act(() => updateBuyer(b.id, { active: !b.active }))}>{b.active ? 'إيقاف' : 'تفعيل'}</button>}</td>}
                  </tr>
                )
              })}
            </tbody>
          </table>
          {isAdmin && (
            <form className="row-gap mt" onSubmit={(e) => { e.preventDefault(); if (name.trim()) act(async () => { await addBuyer(name.trim()); setName('') }) }}>
              <input placeholder="اسم مشتري جديد (زي ما هو في Odoo)" value={name} onChange={(e) => setName(e.target.value)} aria-label="اسم مشتري جديد" />
              <button className="btn">إضافة</button>
            </form>
          )}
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
