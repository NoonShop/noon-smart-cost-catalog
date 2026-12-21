// واجهة الموظف (BeCare): صفحته بس — حضوره، طلباته، مرتبه، ومهامه لو في فريق.
// على الموبايل شريط تحت زي التطبيقات، وعلى الكمبيوتر تبويبات فوق.
import { Suspense, lazy, useEffect, useState } from 'react'
import { auth, teamSectionsInfo } from '@api'
import { Loading } from '../ui.jsx'
import './employee-shell.css'
const NotificationBell = lazy(() => import('./NotificationBell.jsx'))

const I = {
  home: <path d="M3 11.5 12 4l9 7.5V20a1 1 0 0 1-1 1h-5v-6h-6v6H4a1 1 0 0 1-1-1z" />,
  clock: <><circle cx="12" cy="12" r="8.5" /><path d="M12 7.5V12l3 2" /></>,
  plus: <><circle cx="12" cy="12" r="9" /><path d="M12 8v8M8 12h8" /></>,
  wallet: <><rect x="3" y="6" width="18" height="13" rx="2.5" /><path d="M16 12.5h2M3 9.5h18" /></>,
  tasks: <><rect x="4" y="4" width="16" height="16" rx="3" /><path d="m8 12 3 3 5-6" /></>,
  phone: <><rect x="7" y="2.5" width="10" height="19" rx="2.5" /><path d="M11 18.5h2" /></>,
}
const Icon = ({ n }) => <svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">{I[n]}</svg>

export default function EmployeeShell({ profile, route, children }) {
  const [worker, setWorker] = useState(false)
  const [menu, setMenu] = useState(false)
  useEffect(() => {
    teamSectionsInfo().then((d) => setWorker(!!(d?.me?.works_in || []).length || (d?.team || []).some((p) => p.id === profile.id && p.can_work))).catch(() => {})
  }, [profile.id])
  const tabs = [
    ['hr/me', 'صفحتي', 'home'], ['hr/my-attendance', 'حضوري', 'clock'], ['hr/request', 'طلب جديد', 'plus'], ['hr/my-pay', 'مرتبي', 'wallet'],
    ...(worker ? [['team/mine', 'مهامي', 'tasks']] : []), ['hr/app', 'التطبيق', 'phone'],
  ]
  const r = route.split('?')[0]
  const active = tabs.find(([p]) => r === p || (p === 'team/mine' && r.startsWith('team')))?.[0] || (r === 'hr' || r === '' ? 'hr/me' : null)
  const first = (profile.full_name || '').trim().split(/\s+/)[0]
  return (
    <div className="es">
      <header className="es-top">
        <a href="#/hr/me" className="es-brand"><img src="/icon-192.png" alt="" width="34" height="34" /><span>BeCare</span></a>
        <div className="es-right">
          <Suspense fallback={null}><NotificationBell profile={profile} /></Suspense>
          <div className="es-me">
            <button type="button" className="es-avatar" onClick={() => setMenu(!menu)} aria-expanded={menu} aria-label="حسابي">{first.slice(0, 1) || '؟'}</button>
            {menu && (
              <div className="es-menu" role="menu">
                <div className="es-menu-name">{profile.full_name}</div>
                <div className="es-menu-mail" dir="ltr">{profile.email}</div>
                <button type="button" role="menuitem" onClick={() => auth.signOut()}>تسجيل الخروج</button>
              </div>
            )}
          </div>
        </div>
      </header>
      <nav className="es-tabs" aria-label="صفحاتي">
        {tabs.map(([p, l, ic]) => (
          <a key={p} href={`#/${p}`} className={`${active === p ? 'on' : ''}${p === 'hr/request' ? ' es-cta' : ''}`} aria-current={active === p ? 'page' : undefined}>
            <Icon n={ic} /><span>{l}</span>
          </a>
        ))}
      </nav>
      <main className="es-main"><Suspense fallback={<Loading />}>{children}</Suspense></main>
    </div>
  )
}
