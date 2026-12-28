// شؤون الموظفين جوه الموقع: كل الصفحات تحت #/hr/...
// اللي معاه صلاحية hr_manage بيشوف كل الصفحات، والموظف المربوط بحسابه بيشوف صفحته وحضوره ومرتبه ويقدّم طلبات.
import React, { useRef, Suspense, lazy, useCallback, useEffect, useState } from 'react';
import { navGroups } from './lib/menu.js';
import { loadContext } from './lib/data.js';
import { Toaster, Loading, ErrorBox } from './components/ui.jsx';
import EmpHome from './pages/EmpHome.jsx';
import NewRequest from './pages/NewRequest.jsx';
import MyAttendance from './pages/MyAttendance.jsx';
import MyTasks from './pages/MyTasks.jsx';
import MyPay from './pages/MyPay.jsx';
import HrDashboard from './pages/HrDashboard.jsx';
import Employees from './pages/Employees.jsx';
import EmployeeDetail from './pages/EmployeeDetail.jsx';
import Attendance from './pages/Attendance.jsx';
import Requests from './pages/Requests.jsx';
import Payroll from './pages/Payroll.jsx';
import Shifts from './pages/Shifts.jsx';
import Rules from './pages/Rules.jsx';
import Devices from './pages/Devices.jsx';
import Forms from './pages/Forms.jsx';
import Reports from './pages/Reports.jsx';
import LeaveYear from './pages/LeaveYear.jsx';
import TeamCalendar from './pages/TeamCalendar.jsx';
import Announcements from './pages/Announcements.jsx';
import Assets from './pages/Assets.jsx';
import Onboarding from './pages/Onboarding.jsx';
import Recruitment from './pages/Recruitment.jsx';
import Services from './pages/Services.jsx';
import MyServices from './pages/MyServices.jsx';
import MyFile from './pages/MyFile.jsx';
import Complaints from './pages/Complaints.jsx';
import Policies from './pages/Policies.jsx';
import Reviews from './pages/Reviews.jsx';
import Trainings from './pages/Trainings.jsx';
import OrgChart from './pages/OrgChart.jsx';
import AuditLog from './pages/AuditLog.jsx';
import AppSetup from './components/AppSetup.jsx';
import './hr.css';


const EVERY = 3 * 60000;

// أول تحميل: لو طوّل بيقول كده وبيدّي زرار، بدل ما الصفحة تبان واقفة
function FirstLoad() {
  const [slow, setSlow] = useState(false);
  useEffect(() => { const t = setTimeout(() => setSlow(true), 10000); return () => clearTimeout(t); }, []);
  return <><Loading />{slow && <div className="empty">التحميل بياخد وقت أطول من العادي. <button className="btn" onClick={() => window.location.reload()}>حدّث الصفحة</button></div>}</>;
}

export default function HrApp({ param = '', query = '', profile }) {
  const [ctx, setCtx] = useState(null);
  const [error, setError] = useState(null);
  const seq = useRef(0); const busy = useRef(0); const at = useRef(0); const last = useRef(null);
  // quiet: تحديث من ورا. لو فشل بيسيب اللي معروض، ولو حد حفظ حاجة في النص، تحميله هو اللي بيكسب
  const reload = useCallback(async (quiet = false) => {
    const silent = quiet === true; if (silent && busy.current) return null;
    const n = ++seq.current; busy.current++;
    try {
      if (!silent) setError(null);
      const c = await loadContext(null, silent ? last.current : null); c.loadedAt = Date.now(); at.current = c.loadedAt;
      if (n === seq.current) { last.current = c; setCtx(c); setError(null); } return c;
    } catch (e) { if (!silent) setError(e); return null; } finally { busy.current--; }
  }, []);
  useEffect(() => { reload(); }, [reload]);
  // الرئيسية والحضور بيتحدثوا لوحدهم كل 3 دقايق، ولما ترجع للصفحة. وهي مقفولة أو في الخلفية: لأ
  const live = ['', 'attendance'].includes(param.split('/')[0]);
  useEffect(() => {
    if (!live) return undefined;
    const go = () => { if (document.visibilityState === 'visible' && at.current && Date.now() - at.current >= EVERY - 1000) reload(true); };
    const t = setInterval(go, 30000); document.addEventListener('visibilitychange', go);
    return () => { clearInterval(t); document.removeEventListener('visibilitychange', go); };
  }, [live, reload]);

  if (error && !ctx) {
    const noAccess = /JSON object requested|0 rows|PGRST116/.test(String(error.message || error));
    return <div className="hr-app"><div className="page">{noAccess
      ? <div className="card"><h2>مالكش صفحة في شؤون الموظفين</h2><div className="muted">حسابك مش مربوط بموظف. كلم الـ HR يربطه من صفحة الموظفين.</div></div>
      : <><ErrorBox error={error} /><button className="btn" style={{ alignSelf: "flex-start", marginTop: 12 }} onClick={() => reload()}>جرّب تاني</button></>}</div></div>;
  }
  if (!ctx) return <div className="hr-app"><FirstLoad /></div>;

  const isHr = !!ctx.access.manage;
  const canPay = !!ctx.access.payroll;
  const myEmp = ctx.employees.find((e) => e.id === ctx.access.employee_id) || null;
  const [route, sub] = (param || (isHr ? '' : 'me')).split('/');
  const q = new URLSearchParams(query || '');
  const actor = { id: profile.id, full_name: profile.full_name, role: profile.role };   // اللي بيعمل الحاجة (للسجل والموافقات)
  const base = { ctx, reload, isHr, query: q, param: sub || null };

  let page = null;
  const selfPage = ['me', 'my-attendance', 'my-pay', 'my-services', 'my-file'].includes(route) || (route === 'request' && !sub);
  if (selfPage && !myEmp) {
    page = <div className="page"><div className="card"><h2>حسابك مش مربوط بموظف</h2><div className="muted">عشان تشوف حضورك ومرتبك، اربط حسابك بسجلك من صفحة «الموظفين».</div></div></div>;
  } else if (route === 'me') page = <EmpHome {...base} me={myEmp} />;
  else if (route === 'my-attendance') page = <MyAttendance {...base} me={myEmp} />;
  else if (route === 'my-pay') page = <MyPay {...base} me={myEmp} />;
  else if (route === 'my-services') page = <MyServices {...base} me={myEmp} />;
  else if (route === 'my-file') page = <MyFile {...base} me={myEmp} />;
  else if (route === 'my-tasks') page = <MyTasks />;
  else if (route === 'request') page = <NewRequest {...base} me={myEmp} />;
  else if (route === 'app') page = <div className="page narrow form-page"><h1>التطبيق والإشعارات</h1><AppSetup /></div>;
  else if (!isHr) page = <EmpHome {...base} me={myEmp} />;
  else if (route === '') page = <HrDashboard {...base} me={actor} />;
  else if (route === 'employees') page = <Employees {...base} me={actor} />;
  else if (route === 'employee') page = <EmployeeDetail {...base} me={actor} canPay={canPay} />;
  else if (route === 'attendance') page = <Attendance {...base} me={actor} />;
  else if (route === 'requests') page = <Requests {...base} me={actor} />;
  else if (route === 'payroll') page = canPay ? <Payroll {...base} me={actor} /> : <div className="page"><div className="card">المرتبات محتاجة صلاحية «شؤون الموظفين: المرتبات».</div></div>;
  else if (route === 'shifts') page = <Shifts {...base} me={actor} />;
  else if (route === 'leave-year') page = <LeaveYear {...base} me={actor} />;
  else if (route === 'calendar') page = <TeamCalendar {...base} />;
  else if (route === 'announcements') page = <Announcements {...base} me={actor} />;
  else if (route === 'assets') page = <Assets {...base} me={actor} />;
  else if (route === 'onboarding') page = <Onboarding {...base} me={actor} />;
  else if (route === 'recruitment') page = <Recruitment {...base} me={actor} />;
  else if (route === 'services') page = <Services {...base} me={actor} />;
  else if (route === 'org') page = <OrgChart {...base} />;
  else if (route === 'reviews') page = <Reviews {...base} />;
  else if (route === 'training') page = <Trainings {...base} />;
  else if (route === 'policies') page = <Policies {...base} />;
  else if (route === 'complaints') page = <Complaints {...base} />;
  else if (route === 'rules') page = <Rules {...base} me={actor} />;
  else if (route === 'devices') page = <Devices {...base} me={actor} />;
  else if (route === 'forms') page = <Forms {...base} me={actor} />;
  else if (route === 'reports') page = <Reports {...base} me={actor} />;
  else if (route === 'audit') page = <AuditLog {...base} me={actor} />;
  else page = <HrDashboard {...base} me={actor} />;

  const groups = navGroups({ manage: isHr, payroll: canPay, linked: !!myEmp });
  const cur = route === 'employee' ? 'employees' : route;
  const group = groups.find((g) => g.pages.some(([p]) => p === cur)) || groups.find((g) => g.pages.some(([p]) => p === 'requests')) || groups[0];
  const waiting = isHr ? ctx.requests.filter((r) => r.status === 'pending').length + (ctx.appeals || []).filter((a) => a.status === 'pending').length + (ctx.services || []).filter((s) => s.status === 'pending').length : 0;
  const href = (p) => `#/hr${p ? '/' + p : ''}`;
  return (
    <div className="hr-app" dir="rtl">
      {groups.length > 1 && <div className="hr-tabs" role="navigation" aria-label="شؤون الموظفين">
        {groups.map((g) => <a key={g.label} href={href(g.pages[0][0])} className={`${g === group ? 'on' : ''}${g.me ? ' me-first' : ''}`} aria-current={g === group ? 'true' : undefined}>
          {g.label}{waiting > 0 && g.pages.some(([p]) => p === 'requests') && <span className="hr-count">{waiting}</span>}</a>)}
      </div>}
      {group?.pages.length > 1 && <div className="hr-tabs hr-subtabs" role="navigation" aria-label={group.label}>
        {group.pages.map(([p, l]) => <a key={p} href={href(p)} className={cur === p ? 'on' : ''} aria-current={cur === p ? 'page' : undefined}>{l}</a>)}
      </div>}
      {error && <div className="page"><ErrorBox error={error} /></div>}
      {page}
      <Toaster />
    </div>
  );
}
