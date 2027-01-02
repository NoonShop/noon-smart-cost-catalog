import { lazy, Suspense, useEffect, useState } from 'react'
import { auth, myProfile, arrivedByInvite, navCounts, getWorkHours, hrAccess, myAccounts } from '@api'
import { setWorkCalendar } from './lib/team.js'
import { installListCapture } from './lib/productNav.js'

installListCapture()
import { scrollBack } from './lib/scrollBack.js'
import { Loading, ErrorBox, can } from './ui.jsx'
import AuthScreen, { SetPassword } from './pages/AuthScreen.jsx'
import Dashboard from './pages/Dashboard.jsx'
import TopBar from './pages/TopBar.jsx'
import AccountSwitch, { AccountJump, NoAccount } from './pages/AccountSwitch.jsx'
import AllAccounts from './pages/AllAccounts.jsx'
import AccountKpis from './pages/AccountKpis.jsx'
import NoonRecon from './pages/NoonRecon.jsx'
import PriceCalc from './pages/PriceCalc.jsx'
import './shell.css'
const Catalog = lazy(() => import('./pages/Catalog.jsx'))   // loaded the first time the page opens
const Product = lazy(() => import('./pages/Product.jsx'))   // loaded the first time the page opens
const Review = lazy(() => import('./pages/Review.jsx'))   // loaded the first time the page opens
const Import = lazy(() => import('./pages/Import.jsx'))   // loaded the first time the page opens
const Exports = lazy(() => import('./pages/Exports.jsx'))   // loaded the first time the page opens
const Settings = lazy(() => import('./pages/Settings.jsx'))
const NoonTools = lazy(() => import('./pages/NoonTools.jsx'))   // loaded the first time the page opens
const TeamTasks = lazy(() => import('./pages/TeamTasks.jsx'))
const ProfitTools = lazy(() => import('./pages/ProfitTools.jsx'))
const ProductsCheck = lazy(() => import('./pages/ProductsCheck.jsx'))
const Monitor = lazy(() => import('./pages/Monitor.jsx'))
const MyPc = lazy(() => import('./pages/MyPc.jsx'))   // «جهازي»
const NotificationBell = lazy(() => import('./pages/NotificationBell.jsx'))
const HrApp = lazy(() => import('./hr/HrApp.jsx'))   // شؤون الموظفين
import { isApp } from './lib/app.js'
const EmployeeShell = lazy(() => import('./pages/EmployeeShell.jsx'))   // واجهة الموظف (BeCare)

// grouped like the redesign: the number beside a link comes from nav_counts (red = money is being lost)
const NAV = [
  { path: '', label: 'لوحة المتابعة', icon: '◧' },
  { group: 'المنتجات', path: 'catalog', label: 'الكتالوج', icon: '▤', count: 'catalog' },
  { group: 'المنتجات', path: 'check', label: 'فحص المنتجات', icon: '✓', count: 'losing', bad: true },
  { group: 'المنتجات', path: 'review', label: 'مراجعة التكلفة', icon: '⚑', count: 'review' },
  { group: 'نون', path: 'noon-tools', label: 'قرارات المخزون', icon: '◫' },
  { group: 'نون', path: 'profit', label: 'الربح والأسعار', icon: '٪', count: 'offers_losing', bad: true },
  { group: 'نون', path: 'account-kpis', label: 'متابعة الحساب', icon: '▥', admin: true },
  { group: 'نون', path: 'noon-recon', label: 'مطابقة نون', icon: '⇄', admin: true },
  { group: 'الفريق', path: 'team', label: 'مهام الفريق', icon: '☑', count: 'team' },
  { group: 'الفريق', path: 'monitor', label: 'متابعة الأجهزة', icon: '◉', count: 'monitor_alerts', bad: true, perms: ['monitor_view_all', 'monitor_view_group', 'monitor_manage'] },
  { group: 'شؤون الموظفين', path: 'hr', label: 'شؤون الموظفين', icon: '☷', hr: 'manage' },
  { group: 'شؤون الموظفين', path: 'hr/me', label: 'صفحتي', icon: '◔', hr: 'self' },
  { group: 'البيانات', path: 'import', label: 'استيراد كتالوج Noon', icon: '⇪', perm: 'import' },
  { group: 'البيانات', path: 'exports', label: 'التقارير والتصدير', icon: '⇩' },
  { group: 'البيانات', path: 'settings', label: 'الإعدادات', icon: '⚙' },
]
const nfmt = new Intl.NumberFormat('en-US')

// the sidebar numbers: on load, then every 5 minutes
function useNavCounts(enabled) {
  const [c, setC] = useState(null)
  useEffect(() => {
    if (!enabled) return undefined
    let live = true
    const load = () => navCounts().then((v) => { if (live) setC(v) }).catch(() => {})
    load()
    const t = setInterval(load, 5 * 60 * 1000)
    return () => { live = false; clearInterval(t) }
  }, [enabled])
  return c
}

// Every page comes back where it was left: each step in the browser's history gets a number, its height is noted
// while the person scrolls, and going back (or forward, or reloading) to that step puts the window back there.
// A new step (a link, a menu item) starts at the top. The pages keep their own filters (lib/kept.js).
const SCROLL = 'scroll.v1:'
const stepOf = () => (window.history.state && Number.isInteger(window.history.state.step) ? window.history.state.step : null)
function newStep() {
  let n = 0
  try { n = Number(sessionStorage.getItem('scroll.v1.next') || 0) + 1; sessionStorage.setItem('scroll.v1.next', String(n)) } catch { n = Date.now() }
  try { window.history.replaceState({ ...(window.history.state || {}), step: n }, '') } catch { /* sandboxed */ }
  return n
}
const savedY = (step) => { try { return Number(sessionStorage.getItem(SCROLL + step) || 0) } catch { return 0 } }

function useHashRoute() {
  const read = () => window.location.hash.replace(/^#\/?/, '')
  const [route, setRoute] = useState(read)
  useEffect(() => {
    try { window.history.scrollRestoration = 'manual' } catch { /* old browsers */ }   // we put the place back ourselves
    let step = stepOf()
    let restoring = null      // while a place is being put back, the page's own early heights aren't news
    const restore = (s) => {
      restoring?.()
      let finished = false
      const token = () => cancel()
      const cancel = scrollBack(savedY(s), { onDone: () => { finished = true; if (restoring === token) restoring = null } })
      restoring = finished ? null : token
    }
    if (step === null) step = newStep()
    else restore(step)        // a reload: back to where it was
    let queued = false
    const onScroll = () => {
      if (queued) return
      queued = true
      requestAnimationFrame(() => {
        queued = false
        if (restoring) return
        try { sessionStorage.setItem(SCROLL + step, String(Math.round(window.scrollY))) } catch { /* full */ }
      })
    }
    const on = () => {
      setRoute(read())
      const s = stepOf()
      if (s === null) { restoring?.(); restoring = null; step = newStep(); window.scrollTo(0, 0) }   // somewhere new
      else { step = s; restore(s) }                                                                  // back / forward
    }
    window.addEventListener('scroll', onScroll, { passive: true })
    window.addEventListener('hashchange', on)
    return () => { window.removeEventListener('hashchange', on); window.removeEventListener('scroll', onScroll); restoring?.() }
  }, [])
  return route
}

export default function App() {
  const [session, setSession] = useState(undefined)
  const [recovery, setRecovery] = useState(false)
  const [welcome, setWelcome] = useState(arrivedByInvite)
  const [profile, setProfile] = useState(undefined)
  const [profileError, setProfileError] = useState(null)
  const route = useHashRoute()
  const counts = useNavCounts(!!profile?.active)
  const [hr, setHr] = useState(undefined)   // {manage, payroll, employee_id} (undefined = لسه بيحمّل): هل يشوف شؤون الموظفين وصفحته
  useEffect(() => { if (profile?.active) hrAccess().then(setHr).catch(() => setHr(null)) }, [profile])
  // the Noon accounts this person has (0137: شوب too only when given) — opens the first one if the open one isn't theirs
  const [noAccount, setNoAccount] = useState(false)
  useEffect(() => {
    if (profile?.active && profile.role !== 'admin') myAccounts().then((r) => setNoAccount(!!r.none)).catch(() => {})
  }, [profile])

  useEffect(() => {
    auth.session().then(setSession).catch(() => setSession(null))
    return auth.onChange((event, s) => {
      if (event === 'PASSWORD_RECOVERY') setRecovery(true)
      setSession(s)
    })
  }, [])

  useEffect(() => {
    if (!session) { setProfile(undefined); return }
    setProfileError(null)
    myProfile(session.user.id).then((p) => {
      // the company's work calendar for the team's deadlines (a missing one keeps the default: Sat–Thu 9–5)
      if (p?.active) getWorkHours().then(setWorkCalendar).catch(() => {})
      setProfile(p)
    }).catch(setProfileError)
  }, [session])

  if (session === undefined) return <div className="center-page"><Loading /></div>
  if (recovery && session) return <SetPassword onDone={() => setRecovery(false)} />
  if (welcome && session) {
    return <SetPassword title="أهلًا بيك في Noon Smart Cost Catalog"
      intro="اتعملك حساب بدعوة من المدير. اختار كلمة مرور علشان تدخل بيها بعد كده."
      onDone={() => { setWelcome(false); window.location.hash = '#/' }} />
  }
  if (!session) return <AuthScreen />
  if (profileError) return <div className="center-page"><ErrorBox error={profileError} /></div>
  if (profile === undefined) return <div className="center-page"><Loading /></div>
  if (!profile || !profile.active) return <Pending email={session.user.email} />

  const [path, query = ''] = route.split('?')
  const [section, ...rest] = path.split('/')
  const param = decodeURIComponent(rest.join('/'))
  // «@storeco/…»: a link of another Noon account (0134)
  if (section.startsWith('@')) return <AccountJump code={section.slice(1)} to={[rest.join('/'), query].filter(Boolean).join('?')} />

  // تطبيق BeCare = شؤون الموظفين بس، مهما كانت صلاحية الحساب على الموقع:
  // الموظف بيشوف حاجته هو، والمدير ومسؤول الـ HR بيشوفوا قسم شؤون الموظفين كله. الموقع الكامل من المتصفح.
  if (isApp()) {
    if (hr === undefined) return <div className="center-page"><Loading /></div>
    const manage = !!hr?.manage
    const own = /^(me|my-attendance|my-pay|my-tasks|my-services|my-file|request|app)$/.test(param)
    const to = section === 'team' ? 'my-tasks' : section === 'hr' && (manage || own) ? param : manage ? '' : 'me'
    const outside = !['', 'hr', 'team'].includes(section)
    return <Suspense fallback={<div className="center-page"><Loading /></div>}>
      <EmployeeShell app manage={manage} payroll={!!hr?.payroll} linked={!!hr?.employee_id} profile={profile} route={outside ? '-' : to ? `hr/${to}` : 'hr'}>
        {outside ? <div className="hr-app"><div className="page narrow form-page"><div className="card"><h2>الصفحة دي على الموقع</h2>
          <div className="muted">التطبيق لشؤون الموظفين بس. افتح الموقع من المتصفح عشان توصل للصفحة دي.</div><a className="btn primary" style={{ alignSelf: 'flex-start' }} href="#/hr">الرئيسية</a></div></div></div>
          : <HrApp param={to} query={section === 'hr' && to === param ? query : ''} profile={profile} />}
      </EmployeeShell>
    </Suspense>
  }

  // الموظف العادي (من غير شغل على الكتالوج ولا إدارة): واجهة BeCare بصفحته بس
  if (profile.role === 'viewer' && hr === undefined) return <div className="center-page"><Loading /></div>
  if (profile.role === 'viewer' && hr?.employee_id && !hr?.manage) {
    const self = section === 'hr' && /^(me|my-attendance|my-pay|my-services|my-file|request|app)(\/|$)/.test(param || 'me')
    const epage = section === 'team' ? noAccount ? <NoAccount /> : <TeamTasks key={query} tab={param || 'mine'} query={query} profile={profile} />
      : <HrApp param={self ? param || 'me' : 'me'} query={self ? query : ''} profile={profile} />
    return <Suspense fallback={<div className="center-page"><Loading /></div>}><EmployeeShell profile={profile} route={self || section === 'team' ? path : 'hr/me'}>{epage}</EmployeeShell></Suspense>
  }
  let page
  // no Noon account given yet: everything but شؤون الموظفين and the settings says so
  if (noAccount && !['hr', 'settings', 'my-pc'].includes(section)) page = <NoAccount />
  else switch (section) {
    case 'catalog': page = <Catalog key={query} initialFilter={query} />; break
    case 'product': page = <Product sku={param} profile={profile} />; break
    case 'all-accounts': page = profile.role === 'admin' ? <AllAccounts /> : <Dashboard profile={profile} />; break
    case 'account-kpis': page = profile.role === 'admin' ? <AccountKpis /> : <Dashboard profile={profile} />; break
    case 'noon-recon': page = profile.role === 'admin' ? <NoonRecon /> : <Dashboard profile={profile} />; break
    case 'check': page = <ProductsCheck />; break
    case 'review': page = <Review profile={profile} />; break
    case 'noon-tools': page = <NoonTools tab={param || 'overview'} profile={profile} />; break
    case 'profit': page = <ProfitTools tab={param} profile={profile} />; break
    case 'team': page = <TeamTasks key={query} tab={param || 'mine'} query={query} profile={profile} />; break
    case 'import': page = <Import profile={profile} />; break
    case 'exports': page = <Exports profile={profile} />; break
    case 'monitor': page = <Monitor param={param} query={query} profile={profile} />; break
    case 'my-pc': page = <MyPc />; break
    case 'settings': page = <Settings key={param} tab={param} profile={profile} />; break
    case 'hr': page = <HrApp param={param} query={query} profile={profile} />; break
    default: page = profile.role === 'viewer' && hr?.employee_id && !hr?.manage
      ? <HrApp param="me" query="" profile={profile} />   // موظف من غير شغل على الكتالوج: صفحته على طول
      : <Dashboard profile={profile} />
  }
  const hrSelf = /^(me|my-|request$)/.test(param)
  const active = section === 'product' ? 'catalog' : section === 'hr' ? (hrSelf || !hr?.manage ? 'hr/me' : 'hr') : section
  const nav = NAV.filter((n) => (!n.admin || profile.role === 'admin') && (!n.perm || can(profile, n.perm)) && (!n.perms || n.perms.some((x) => can(profile, x)))
    && (!n.hr || (n.hr === 'manage' ? hr?.manage : hr?.employee_id)))

  return (
    <div className="shell">
      <aside className="sidebar">
        <div className="brand">
          <span className="brand-mark">N</span>
          <div>
            <div className="brand-name">Noon Smart Cost Catalog</div>
            <div className="brand-sub">كتالوج تكاليف Noon</div>
          </div>
        </div>
        <nav>
          {nav.map((n, i) => {
            const v = n.count && counts ? counts[n.count] : null
            return (
              <div key={n.path} className="nav-wrap">
                {n.group && n.group !== nav[i - 1]?.group && <div className="nav-group">{n.group}</div>}
                <a href={`#/${n.path}`} className={active === n.path ? 'nav-item active' : 'nav-item'}>
                  <span className="nav-icon" aria-hidden="true">{n.icon}</span>{n.label}
                  {v > 0 && <span className={`nav-count ${n.bad ? 'bad' : ''}`}>{nfmt.format(v)}</span>}
                </a>
              </div>
            )
          })}
        </nav>
      </aside>
      <div className="main-col">
        <TopBar route={route} pages={nav} counts={counts} profile={profile}
          accounts={nav.some((n) => n.path === 'catalog') && <AccountSwitch admin={profile.role === 'admin'} allOpen={section === 'all-accounts'} />}
          bell={<Suspense fallback={null}><NotificationBell profile={profile} top /></Suspense>} />
        <main className="content"><Suspense fallback={<Loading />}>{page}</Suspense></main>
      </div>
      {nav.some((n) => n.path === 'catalog') && <PriceCalc />}
    </div>
  )
}

function Pending({ email }) {
  return (
    <div className="center-page">
      <div className="card auth-card">
        <h1>حسابك في انتظار التفعيل</h1>
        <p>سجلت بالبريد <b dir="ltr">{email}</b>. مدير النظام لازم يفعّل حسابك ويحدد صلاحيتك قبل ما تقدر تشوف البيانات.</p>
        <div className="row-gap">
          <button className="btn" onClick={() => window.location.reload()}>تحقق مرة أخرى</button>
          <button className="btn btn-ghost" onClick={() => auth.signOut()}>تسجيل الخروج</button>
        </div>
      </div>
    </div>
  )
}
