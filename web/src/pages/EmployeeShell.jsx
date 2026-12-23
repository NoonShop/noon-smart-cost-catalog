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
  people: <><circle cx="9" cy="8.5" r="3.5" /><path d="M2.5 19.5c.6-3.4 3.2-5 6.5-5s5.9 1.6 6.5 5M16 5.4a3.3 3.3 0 0 1 0 6.3M18 14.9c2 .6 3.2 2.1 3.6 4.6" /></>,
  more: <><circle cx="5.5" cy="12" r="1.4" /><circle cx="12" cy="12" r="1.4" /><circle cx="18.5" cy="12" r="1.4" /></>,
  phone: <><rect x="7" y="2.5" width="10" height="19" rx="2.5" /><path d="M11 18.5h2" /></>,
}
const Icon = ({ n }) => <svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">{I[n]}</svg>

// app: جوه تطبيق BeCare. الموظف: صفحاته، والمهام من كارت «شغلي»، والإشعارات من قايمة الحساب.
// المدير والـ HR (manage): قسم شؤون الموظفين كله؛ الأهم في الشريط والباقي في «المزيد».
export default function EmployeeShell({ profile, route, children, app = false, manage = false, payroll = false, linked = true }) {
  const [worker, setWorker] = useState(false)
  const [menu, setMenu] = useState(false)
  const [more, setMore] = useState(false)
  useEffect(() => { setMore(false); setMenu(false) }, [route])
  useEffect(() => {
    if (app) return
    teamSectionsInfo().then((d) => setWorker(!!(d?.me?.works_in || []).length || (d?.team || []).some((p) => p.id === profile.id && p.can_work))).catch(() => {})
  }, [profile.id, app])
  const boss = app && manage
  const tabs = boss ? [['hr', 'الرئيسية', 'home'], ['hr/attendance', 'الحضور', 'clock'], ['hr/requests', 'الطلبات', 'tasks'], ['hr/employees', 'الموظفين', 'people']] : [
    ['hr/me', 'صفحتي', 'home'], ['hr/my-attendance', 'حضوري', 'clock'], ['hr/request', 'طلب جديد', 'plus'], ['hr/my-pay', 'مرتبي', 'wallet'],
    ...(worker ? [['team/mine', 'مهامي', 'tasks']] : []), ...(app ? [] : [['hr/app', 'التطبيق', 'phone']]),
  ]
  const moreGroups = !boss ? [] : [
    ['شؤون الموظفين', [...(payroll ? [['hr/payroll', 'المرتبات']] : []), ['hr/calendar', 'مين موجود'], ['hr/announcements', 'الإعلانات'], ['hr/leave-year', 'رصيد السنة'], ['hr/assets', 'العهد'], ['hr/onboarding', 'موظفين جداد'], ['hr/recruitment', 'التوظيف'], ['hr/reports', 'التقارير'], ['hr/forms', 'النماذج والخطابات'], ['hr/shifts', 'الورديات'],
      ['hr/rules', 'القواعد'], ['hr/devices', 'أجهزة البصمة'], ['hr/audit', 'سجل التعديلات']]],
    ...(linked ? [['بتاعتي أنا', [['hr/me', 'صفحتي'], ['hr/my-attendance', 'حضوري'], ['hr/request', 'طلب جديد'], ['hr/my-pay', 'مرتبي'], ['hr/my-tasks', 'مهامي']]]] : []),
  ]
  const r = route.split('?')[0]
  const active = boss ? (/^hr\/employee(\/|$)/.test(r) ? 'hr/employees' : tabs.find(([p]) => r === p)?.[0] || null) : tabs.find(([p]) => r === p || (p === 'team/mine' && r.startsWith('team')))?.[0] || (r === 'hr' || r === '' || r === 'hr/my-tasks' ? 'hr/me' : null)
  const first = (profile.full_name || '').trim().split(/\s+/)[0]
  return (
    <div className="es">
      <header className="es-top">
        <a href={boss ? '#/hr' : '#/hr/me'} className="es-brand"><img src="/icon-192.png" alt="" width="34" height="34" /><span>BeCare</span></a>
        <div className="es-right">
          <Suspense fallback={null}><NotificationBell profile={profile} app={app} /></Suspense>
          <div className="es-me">
            <button type="button" className="es-avatar" onClick={() => setMenu(!menu)} aria-expanded={menu} aria-label="حسابي">{first.slice(0, 1) || '؟'}</button>
            {menu && (
              <div className="es-menu" role="menu">
                <div className="es-menu-name">{profile.full_name}</div>
                <div className="es-menu-mail" dir="ltr">{profile.email}</div>
                {app && <a role="menuitem" href="#/hr/app" onClick={() => setMenu(false)}>إشعارات الموبايل</a>}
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
        {boss && <button type="button" className={!active && r !== '-' ? 'on' : ''} aria-expanded={more} onClick={() => setMore(!more)}><Icon n="more" /><span>المزيد</span></button>}
      </nav>
      {more && (
        <div className="es-sheet-bg" onClick={() => setMore(false)}>
          <div className="es-sheet" role="dialog" aria-label="المزيد" onClick={(e) => e.stopPropagation()}>
            {moreGroups.map(([g, list]) => (
              <div key={g}><div className="es-sheet-h">{g}</div>
                <div className="es-sheet-grid">{list.map(([p, l]) => <a key={p} href={`#/${p}`} className={r === p ? 'on' : ''} onClick={() => setMore(false)}>{l}</a>)}</div></div>
            ))}
          </div>
        </div>
      )}
      <main className="es-main"><Suspense fallback={<Loading />}>{children}</Suspense></main>
    </div>
  )
}
