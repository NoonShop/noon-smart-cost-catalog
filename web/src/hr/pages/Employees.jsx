import React, { useEffect, useState } from 'react';
import { supabase, audit } from '../lib/supabase.js';
import { Modal, toast } from '../components/ui.jsx';
import { money, timeLabel, WEEKDAYS } from '../lib/format.js';
import { addDays } from '../lib/engine.js';
import { teamName, scheduleOf, setSchedule } from '../lib/data.js';
import { EmployeeDeductions } from '../components/Deductions.jsx';
import { AllowancesEditor } from '../components/PayExtras.jsx';
import { exportEmployees, ImportModal } from '../components/EmployeesSheet.jsx';
import { missingOf } from '../lib/info.js';
import { listUsers, setUserAccess, inviteUser } from '@api';
import { ROLE, DEFAULT_EDITOR_PERMISSIONS } from '../../lib/format.js';
import { PermissionPicker, AccountEditor, NoonAccountsPicker, ROLE_HINT } from '../../pages/AccountTools.jsx';

const blank = { code: '', full_name: '', phone: '', email: '', team_id: '', odoo_name: '', department: '', job_title: '', profile_id: '', shift_id: '', base_salary: 0,
  annual_leave_days: '', opening_leave_used: 0, device_user_id: '', device_sn: '', hire_date: '', custom_start: '', custom_end: '', custom_grace: '', custom_work_days: null, custom_past_midnight: false, active: true };

export function DaysPicker({ value, onChange }) {
  const v = value || [];
  return (
    <div className="pills">{WEEKDAYS.map((n, i) => (
      <button type="button" key={i} className={`pill ${v.includes(i) ? 'on' : ''}`} onClick={() => onChange(v.includes(i) ? v.filter((x) => x !== i) : [...v, i].sort())}>{n}</button>
    ))}</div>
  );
}

export function EmployeeForm({ emp, ctx, me, onClose, reload, link }) {
  const [f, setF] = useState({ ...blank, ...emp, shift_id: emp?.shift_id || ctx.shifts[0]?.id || '' });
  const [pw, setPw] = useState('');
  const [busy, setBusy] = useState(false);
  const set = (k) => (e) => setF({ ...f, [k]: e.target.type === 'checkbox' ? e.target.checked : e.target.value });
  const has95 = ctx.employees.some((e) => 'pay_type' in e);
  const salaryChanged = emp?.id && Number(f.base_salary || 0) !== Number(emp.base_salary || 0);
  const [salaryFrom, setSalaryFrom] = useState(ctx.today);
  const SCHED = ['shift_id', 'custom_start', 'custom_end', 'custom_grace', 'custom_work_days', 'custom_past_midnight'];
  const norm = (o, k) => { const v = o?.[k]; return v === '' || v == null || v === false || (Array.isArray(v) && !v.length) ? '' : k.endsWith('start') || k.endsWith('end') ? String(v).slice(0, 5) : JSON.stringify(k === 'custom_grace' ? +v : v); };
  const has119 = ctx.employees.some((e) => 'custom_past_midnight' in e);
  const schedChanged = has119 && emp?.id && SCHED.some((k) => norm(f, k) !== norm(emp, k));
  const [schedFrom, setSchedFrom] = useState(ctx.today);
  async function save() {
    if (!f.code || !f.full_name) return toast('الكود والاسم مطلوبين');
    setBusy(true);
    const nul = (x) => (x === '' || x == null ? null : x);
    const row = {
      code: f.code.trim(), full_name: f.full_name.trim(), phone: nul(f.phone?.trim()), email: nul(f.email?.trim().toLowerCase()),
      team_id: nul(f.team_id), odoo_name: nul(f.odoo_name?.trim()), needs_review: false,
      department: nul(f.department), job_title: nul(f.job_title), shift_id: nul(f.shift_id),
      base_salary: +f.base_salary || 0, annual_leave_days: nul(f.annual_leave_days), opening_leave_used: +f.opening_leave_used || 0,
      device_user_id: nul(f.device_user_id?.trim()) || f.code.trim(), device_sn: nul(f.device_sn), hire_date: nul(f.hire_date),
      custom_start: nul(f.custom_start), custom_end: nul(f.custom_end), custom_grace: nul(f.custom_grace),
      custom_work_days: f.custom_work_days?.length ? f.custom_work_days : null, active: f.active,
      ...(ctx.settings.deductions !== undefined ? { insured_wage: nul(f.insured_wage), deduction_overrides: f.deduction_overrides || {} } : {}),
      ...(has95 ? { pay_type: f.pay_type || 'monthly', daily_rate: nul(f.daily_rate), hourly_rate: nul(f.hourly_rate),
        allowances: (f.allowances || []).filter((a) => a.name?.trim() && Number(a.amount)).map((a) => ({ name: a.name.trim(), amount: +a.amount, taxable: a.taxable !== false })) } : {}),
    };
    if (has119) row.custom_past_midnight = !!f.custom_past_midnight;
    // المواعيد الجديدة من اليوم اللي اخترته، واللي قبله بيفضل بالمواعيد القديمة
    if (schedChanged) {
      const { error: e0 } = await setSchedule([emp.id], schedFrom || ctx.today, null, Object.fromEntries(SCHED.map((k) => [k, row[k]])));
      if (e0) { setBusy(false); return toast(e0.message); }
    }
    let id = emp?.id;
    const q = id ? supabase.from('hr_employees').update(row).eq('id', id).select().single() : supabase.from('hr_employees').insert(row).select().single();
    const { data, error } = await q;
    if (error) { setBusy(false); return toast(/duplicate|متسجل/.test(error.message) ? 'فيه موظف تاني بنفس الكود أو الموبايل أو الإيميل أو اسم Odoo، أو رقم البصمة ده متربط بموظف تاني على نفس الجهاز' : error.message); }
    id = data.id;
    await audit(me.id, id === emp?.id ? 'employee_update' : 'employee_create', { id, code: row.code });
    // سجل المرتب: الموظف الجديد من أول ما اتعين، والتغيير من التاريخ اللي اخترته
    if (has95 && (!emp?.id || salaryChanged)) {
      const eff = emp?.id ? salaryFrom : (row.hire_date || '2000-01-01');
      if (emp?.id && !(ctx.salaryChanges || []).some((c) => c.employee_id === id)) {
        await supabase.from('hr_salary_changes').insert({ employee_id: id, effective_from: emp.hire_date || '2000-01-01', base_salary: Number(emp.base_salary || 0), note: 'المرتب القديم', created_by: me.id });
      }
      const { error: e2 } = await supabase.from('hr_salary_changes').upsert({ employee_id: id, effective_from: eff, base_salary: row.base_salary, created_by: me.id }, { onConflict: 'employee_id,effective_from' });
      if (e2) toast(e2.message);
    }
    if (pw) {
      const ok = await setPassword(id, pw);
      if (!ok) { setBusy(false); return; }
    }
    setBusy(false); toast('اتحفظ'); await reload(); onClose();
  }
  return (
    <Modal title={emp ? `تعديل ${emp.full_name}` : 'موظف جديد'} onClose={onClose}>
      <div className="grid2">
        <label className="f">الكود<input value={f.code} onChange={set('code')} /></label>
        <label className="f">الاسم<input value={f.full_name} onChange={set('full_name')} /></label>
        <label className="f">الموبايل<input value={f.phone || ''} onChange={set('phone')} inputMode="tel" /></label>
        <label className="f">الإيميل<input value={f.email || ''} onChange={set('email')} type="email" /></label>
        <label className="f">الفريق<select value={f.team_id || ''} onChange={set('team_id')}>
          <option value="">من غير فريق</option>{(ctx.teams || []).filter((t) => t.active || t.id === f.team_id).map((t) => <option key={t.id} value={t.id}>{t.name}</option>)}
        </select>{!ctx.teams?.length && <span className="amber small">الفرق لسه ما اتعملتش: شغّل تحديث قاعدة البيانات 0092</span>}</label>
        <label className="f">اسمه في Odoo<input value={f.odoo_name || ''} onChange={set('odoo_name')} placeholder="زي ما هو في Odoo بالظبط" dir="auto" />
          {ctx.teams?.find((t) => t.id === +f.team_id)?.code === 'noon' && <span className="muted small">موظف نون: طلبات الشراء اللي باسمه بتتحسب في تكلفة منتجات نون</span>}</label>
        <label className="f">القسم<input value={f.department || ''} onChange={set('department')} /></label>
        <label className="f">الوظيفة<input value={f.job_title || ''} onChange={set('job_title')} /></label>
        <label className="f">رقمه على جهاز البصمة<input value={f.device_user_id || ''} onChange={set('device_user_id')} placeholder="لو فاضي = الكود" /></label>
        {ctx.devices.length > 0 && <label className="f">بيبصم على جهاز<select value={f.device_sn || ''} onChange={set('device_sn')}>
          <option value="">أي جهاز</option>{ctx.devices.map((d) => <option key={d.serial} value={d.serial}>{d.name || `جهاز ${d.serial}`}</option>)}
        </select></label>}
        <label className="f">تاريخ التعيين<input type="date" value={f.hire_date || ''} onChange={set('hire_date')} /></label>
        {has95 && <label className="f">نوع المرتب<select value={f.pay_type || 'monthly'} onChange={set('pay_type')}>
          <option value="monthly">شهري ثابت</option><option value="daily">باليوم</option><option value="hourly">بالساعة</option>
        </select></label>}
        {(f.pay_type || 'monthly') === 'monthly' && <label className="f">المرتب الأساسي<input type="number" value={f.base_salary} onChange={set('base_salary')} />
          {salaryChanged && <span className="small amber">المرتب الجديد من يوم <input type="date" value={salaryFrom} onChange={(e) => setSalaryFrom(e.target.value)} style={{ width: 150 }} /> — الشهور اللي قبلها بتفضل بالمرتب القديم</span>}</label>}
        {f.pay_type === 'daily' && <label className="f">اليومية<input type="number" value={f.daily_rate ?? ''} onChange={set('daily_rate')} /><span className="muted small">بياخد عن كل يوم حضر فيه أو إجازة مدفوعة</span></label>}
        {f.pay_type === 'hourly' && <label className="f">سعر الساعة<input type="number" value={f.hourly_rate ?? ''} onChange={set('hourly_rate')} /><span className="muted small">بيتحسب من ساعات البصمة (حضور ← انصراف)</span></label>}
        <label className="f">رصيد الإجازات السنوي<input type="number" value={f.annual_leave_days ?? ''} onChange={set('annual_leave_days')} placeholder="الافتراضي من القواعد" /></label>
        <label className="f">اتاخد قبل السيستم (السنة دي)<input type="number" value={f.opening_leave_used} onChange={set('opening_leave_used')} /></label>
      </div>
      <h3>المواعيد</h3>
      <label className="f">الوردية<select value={f.shift_id || ''} onChange={set('shift_id')}>
        <option value="">من غير وردية</option>{ctx.shifts.map((s) => <option key={s.id} value={s.id}>{s.name} ({s.start_time.slice(0, 5)} – {s.end_time.slice(0, 5)})</option>)}
      </select></label>
      <div className="muted small">لو الموظف ده مواعيده مختلفة عن الوردية، اكتبها هنا (الفاضي بياخد من الوردية):</div>
      <div className="grid3">
        <label className="f">بيبدأ<input type="time" value={f.custom_start || ''} onChange={set('custom_start')} /></label>
        <label className="f">بيخلص<input type="time" value={f.custom_end || ''} onChange={set('custom_end')} /></label>
        <label className="f">السماح (دقيقة)<input type="number" value={f.custom_grace ?? ''} onChange={set('custom_grace')} /></label>
      </div>
      <div className="stack" style={{ gap: 6 }}><span className="muted small">أيام شغل خاصة (فاضي = أيام الوردية)</span>
        <DaysPicker value={f.custom_work_days} onChange={(v) => setF({ ...f, custom_work_days: v })} /></div>
      {has119 && <label className="check"><input type="checkbox" checked={!!f.custom_past_midnight} onChange={set('custom_past_midnight')} /> ممكن يتأخر لبعد نص الليل (بصمته لحد الساعة اللي في القواعد = انصراف اليوم اللي قبله)</label>}
      {schedChanged && <label className="f amber" style={{ maxWidth: 320 }}>المواعيد الجديدة من يوم<input type="date" value={schedFrom} onChange={(e) => setSchedFrom(e.target.value)} /><span className="small">الأيام اللي قبله بتفضل بمواعيده القديمة</span></label>}
      {has95 && <>
        <h3>البدلات الثابتة</h3>
        <AllowancesEditor value={f.allowances} onChange={(v) => setF({ ...f, allowances: v })} />
      </>}
      {ctx.settings.deductions !== undefined && <>
        <h3>الاستقطاعات</h3>
        <EmployeeDeductions rules={ctx.settings.deductions} emp={emp} value={f.deduction_overrides} insured={f.insured_wage}
          onChange={(v) => setF({ ...f, deduction_overrides: v })} onInsured={(v) => setF({ ...f, insured_wage: v })} />
      </>}
      <h3>حسابه على الموقع</h3>
      {f.profile_id
        ? (me.role === 'admin' ? <AccountAdmin emp={emp} me={me} reload={reload} onDeleted={onClose} /> : <AccountLine emp={emp} link={link} reload={reload} />)
        : <>
            <div className="muted small">لسه مالوش حساب. يا إما تكتبله كلمة سر تحت (يدخل بالكود أو الموبايل)، يا إما تبعتله دعوة على إيميله يختار منها كلمة السر.</div>
            {me.role === 'admin' && emp?.id && <InviteBox emp={emp} reload={reload} />}
          </>}
      <label className="f">{f.profile_id ? 'كلمة سر جديدة لحسابه (سيبها فاضية لو مش هتغيرها)' : 'اعمله حساب بكلمة السر دي (يدخل بالكود أو الموبايل)'}<input value={pw} onChange={(e) => setPw(e.target.value)} placeholder="6 حروف أو أكتر" /></label>
      <label className="check"><input type="checkbox" checked={f.active} onChange={set('active')} /> شغال (لو اتشال، مش هيظهر ومش هيقدر يدخل)</label>
      <button className="btn primary" disabled={busy} onClick={save}>{busy ? 'بيحفظ…' : 'احفظ'}</button>
    </Modal>
  );
}

const ROLE_AR = { admin: 'مدير', editor: 'محرر', viewer: 'موظف' };
// حالة حسابه: مفعّل ولا مستني، والـ HR يفعّل حساب الموظف العادي من هنا (المدير والمحرر من الإعدادات)
function AccountLine({ emp, link, reload }) {
  const [busy, setBusy] = useState(false);
  if (!link) return <div className="muted small">ليه حساب على الموقع.</div>;
  async function toggle() {
    setBusy(true);
    const { error } = await supabase.rpc('hr_set_account_active', { p_employee: emp.id, p_active: !link.account_active });
    setBusy(false);
    if (error) return toast(error.message);
    toast(link.account_active ? 'اتوقف الحساب' : 'اتفعّل الحساب'); reload();
  }
  return (
    <div className="between" style={{ flexWrap: 'wrap', gap: 8 }}>
      <span>
        {link.account_active ? <span className="chip c-green">مفعّل</span> : <span className="chip c-amber">مستني تفعيل</span>}
        <span className="muted small"> · {ROLE_AR[link.role] || link.role}{link.role === 'viewer' ? ' (بيشوف صفحته بس)' : ''}</span>
      </span>
      <span style={{ display: 'flex', gap: 8 }}>
        {link.role === 'viewer' && <button type="button" className="btn sm" disabled={busy} onClick={toggle}>{link.account_active ? 'وقّف الحساب' : 'فعّل الحساب'}</button>}
        <a className="btn sm" href="#/settings/users">الصلاحيات</a>
      </span>
    </div>
  );
}

// المدير: صلاحية الموظف على الموقع (مدير / محرر وصلاحياته / موظف)، والتفعيل، والإيميل وكلمة السر والمسح
function AccountAdmin({ emp, me, reload, onDeleted }) {
  const [u, setU] = useState(null);
  const [role, setRole] = useState('viewer'); const [perms, setPerms] = useState([]); const [busy, setBusy] = useState(false);
  const [n, setN] = useState(0);
  useEffect(() => {
    listUsers().then((list) => {
      const x = (list || []).find((y) => y.id === emp.profile_id) || null;
      setU(x); if (x) { setRole(x.role); setPerms(x.permissions || []); }
    }).catch((e) => toast(e.message));
  }, [emp.profile_id, n]);
  if (!u) return <div className="muted small">بيحمّل الحساب…</div>;
  const self = u.id === me.id;
  const changed = role !== u.role || (role === 'editor' && JSON.stringify([...perms].sort()) !== JSON.stringify([...(u.permissions || [])].sort()));
  async function save(active = u.active) {
    setBusy(true);
    try { await setUserAccess(u.id, role, active, role === 'editor' ? perms : null); toast('اتحفظت الصلاحية'); setN((x) => x + 1); reload(); }
    catch (e) { toast(e.message); } finally { setBusy(false); }
  }
  return (
    <div className="stack" style={{ gap: 8 }}>
      <div className="between" style={{ flexWrap: 'wrap', gap: 8 }}>
        <span>{u.active ? <span className="chip c-green">مفعّل</span> : <span className="chip c-amber">مستني تفعيل</span>}
          <span className="muted small" dir="ltr"> {u.email}</span></span>
        {!self && <button type="button" className="btn sm" disabled={busy} onClick={() => save(!u.active)}>{u.active ? 'وقّف الحساب' : 'فعّل الحساب'}</button>}
      </div>
      <label className="f">بيشوف إيه على الموقع
        <select value={role} disabled={self} onChange={(e) => { setRole(e.target.value); if (e.target.value === 'editor' && !perms.length) setPerms([...DEFAULT_EDITOR_PERMISSIONS]); }}>
          {Object.entries(ROLE).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
        </select>
        <span className="muted small">{role === 'viewer' ? 'صفحته في شؤون الموظفين، وعرض وتصدير بس' : ROLE_HINT[role]}</span>
      </label>
      {role === 'editor' && <PermissionPicker value={perms} onChange={setPerms} disabled={self} />}
      {changed && <button type="button" className="btn primary" style={{ alignSelf: 'flex-start' }} disabled={busy || (role === 'editor' && !perms.length)} onClick={() => save()}>احفظ الصلاحية</button>}
      {u.role !== 'viewer' && <NoonAccountsPicker userId={u.id} role={u.role} onDone={(m) => toast(m)} onError={(e) => toast(e.message)} />}
      <details><summary className="small">الإيميل وكلمة السر ومسح الحساب</summary>
        <AccountEditor u={u} self={self} onDone={(m) => { toast(m); setN((x) => x + 1); reload(); }} onDeleted={(m) => { toast(m); reload(); onDeleted(); }} onError={(e) => toast(e.message)} />
      </details>
    </div>
  );
}

// المدير يبعت دعوة على إيميل الموظف؛ أول ما يقبلها حسابه بيتربط بالموظف ده لوحده (نفس الإيميل)
function InviteBox({ emp, reload }) {
  const [busy, setBusy] = useState(false); const [res, setRes] = useState(null);
  if (!emp.email) return <div className="muted small">عشان تبعتله دعوة اكتب إيميله فوق واحفظ.</div>;
  async function send() {
    setBusy(true);
    try { const r = await inviteUser({ email: emp.email, fullName: emp.full_name, role: 'viewer', permissions: [] }); setRes(r); reload(); }
    catch (e) { toast(e.message); } finally { setBusy(false); }
  }
  return (
    <div className="stack" style={{ gap: 6 }}>
      <button type="button" className="btn" style={{ alignSelf: 'flex-start' }} disabled={busy} onClick={send}>{busy ? 'بيبعت…' : `ابعت دعوة على ${emp.email}`}</button>
      {res && <div className="small">{res.message}{res.link ? <input readOnly dir="ltr" className="in" value={res.link} onFocus={(e) => e.target.select()} /> : null}</div>}
    </div>
  );
}

export function useLinks(isManager) {
  const [links, setLinks] = useState({});
  const [n, setN] = useState(0);
  useEffect(() => {
    if (!isManager) return;
    supabase.rpc('hr_employee_links').then(({ data }) => setLinks(Object.fromEntries((data || []).map((l) => [l.employee_id, l]))));
  }, [isManager, n]);
  return [links, () => setN((x) => x + 1)];
}

function Teams({ ctx, me, reload, onClose }) {
  const [name, setName] = useState('');
  async function add() {
    const { error } = await supabase.from('hr_teams').insert({ name: name.trim(), sort: (ctx.teams?.length || 0) + 1 });
    if (error) return toast(error.message.includes('duplicate') ? 'الفريق ده موجود' : error.message);
    await audit(me.id, 'team_add', { name }); setName(''); reload();
  }
  async function patch(t, row) {
    const { error } = await supabase.from('hr_teams').update(row).eq('id', t.id);
    if (error) return toast(error.message); reload();
  }
  return (
    <Modal title="الفرق" onClose={onClose}>
      <div className="muted small">كل موظف تبع فريق. فريق «نون»: اللي ليهم اسم في Odoo بيبقوا مشترين نون لوحدهم.</div>
      {(ctx.teams || []).map((t) => (
        <div key={t.id} className="between">
          <input className="in" defaultValue={t.name} onBlur={(e) => e.target.value.trim() && e.target.value !== t.name && patch(t, { name: e.target.value.trim() })} />
          <span className="muted small">{ctx.employees.filter((e) => e.team_id === t.id && e.active).length} موظف</span>
          <button className="btn sm" onClick={() => patch(t, { active: !t.active })}>{t.active ? 'وقّفه' : 'رجّعه'}</button>
        </div>
      ))}
      <div style={{ display: 'flex', gap: 8 }}>
        <input className="in" placeholder="اسم فريق جديد" value={name} onChange={(e) => setName(e.target.value)} />
        <button className="btn primary" disabled={name.trim().length < 2} onClick={add}>ضيف</button>
      </div>
    </Modal>
  );
}

export async function setPassword(employee_id, password) {
  const { data, error } = await supabase.functions.invoke('hr-user', { body: { employee_id, password } });
  if (error || !data?.ok) {
    let msg = data?.message;
    try { if (!msg && error?.context) msg = (await error.context.json()).message; } catch { /* ignore */ }
    toast(msg || 'حصلت مشكلة في عمل الدخول'); return false;
  }
  if (data.email) toast(`اتعمل الحساب. يدخل بالكود أو الموبايل، أو بـ ${data.email}`);
  return true;
}

function BulkSchedule({ ids, ctx, me, onClose, reload }) {
  const [shift, setShift] = useState(ctx.shifts[0]?.id || '');
  const [mode, setMode] = useState('shift');
  const [st, setSt] = useState('09:00'); const [en, setEn] = useState('17:00'); const [gr, setGr] = useState(15);
  const [days, setDays] = useState(null); const [night, setNight] = useState(false);
  const [from, setFrom] = useState(ctx.today); const [to, setTo] = useState('');
  const [order, setOrder] = useState(ctx.shifts.slice(0, 2).map((s) => s.id)); const [every, setEvery] = useState(7);
  // الورديات المتغيرة: كل موظف بياخد الورديات بالترتيب، كل وردية عدد أيام، لحد التاريخ
  async function rotate() {
    if (order.length < 2) return toast('اختار ورديتين على الأقل');
    if (!to || to < from) return toast('اختار لحد يوم إيه');
    const list = []; for (let d = from, i = 0; d <= to; d = addDays(d, +every), i++) { const end = addDays(d, +every - 1); list.push([d, end > to ? to : end, order[i % order.length]]); }
    if (list.length > 60) return toast('المدة طويلة أوي، قللها');
    for (const [a, b, s] of list) { const { error } = await setSchedule(ids, a, b, { shift_id: s }); if (error) return toast(error.message); }
    await audit(me.id, 'bulk_rotation', { ids, from, to, order, every });
    toast(`اتوزعت الورديات على ${ids.length} موظف`); await reload(); onClose();
  }
  async function apply() {
    if (mode === 'rotate') return rotate();
    const row = mode === 'shift' ? { shift_id: shift || null, custom_start: null, custom_end: null, custom_grace: null, custom_work_days: null }
      : { custom_start: st, custom_end: en, custom_grace: +gr, custom_work_days: days?.length ? days : null, custom_past_midnight: night };
    const { error } = await setSchedule(ids, from, to, row);
    if (error) return toast(error.message);
    await audit(me.id, 'bulk_schedule', { ids, row });
    toast(`اتطبق على ${ids.length} موظف`); await reload(); onClose();
  }
  return (
    <Modal title={`مواعيد ${ids.length} موظف`} onClose={onClose}>
      <div className="pills"><button className={`pill ${mode === 'shift' ? 'on' : ''}`} onClick={() => setMode('shift')}>وردية جاهزة</button><button className={`pill ${mode === 'custom' ? 'on' : ''}`} onClick={() => setMode('custom')}>مواعيد خاصة</button><button className={`pill ${mode === 'rotate' ? 'on' : ''}`} onClick={() => setMode('rotate')}>ورديات متغيرة</button></div>
      {mode === 'rotate' ? (
        <>
          <div className="muted small">اختار الورديات بالترتيب: كل واحدة بتمشي عدد الأيام ده، وبعدها اللي بعدها، لحد التاريخ.</div>
          <div className="pills">{ctx.shifts.map((s) => { const i = order.indexOf(s.id); return <button key={s.id} className={`pill ${i >= 0 ? 'on' : ''}`} onClick={() => setOrder(i >= 0 ? order.filter((x) => x !== s.id) : [...order, s.id])}>{i >= 0 ? `${i + 1}. ` : ''}{s.name}</button>; })}</div>
          <label className="f" style={{ maxWidth: 200 }}>كل وردية كام يوم<input type="number" min="1" value={every} onChange={(e) => setEvery(Math.max(1, +e.target.value || 1))} /></label>
        </>
      ) : mode === 'shift' ? (
        <label className="f">الوردية<select value={shift} onChange={(e) => setShift(e.target.value)}>{ctx.shifts.map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}</select></label>
      ) : (
        <>
          <div className="grid3">
            <label className="f">بيبدأ<input type="time" value={st} onChange={(e) => setSt(e.target.value)} /></label>
            <label className="f">بيخلص<input type="time" value={en} onChange={(e) => setEn(e.target.value)} /></label>
            <label className="f">السماح<input type="number" value={gr} onChange={(e) => setGr(e.target.value)} /></label>
          </div>
          <span className="muted small">أيام الشغل (فاضي = أيام الوردية)</span><DaysPicker value={days} onChange={setDays} />
          <label className="check"><input type="checkbox" checked={night} onChange={(e) => setNight(e.target.checked)} /> ممكن يتأخروا لبعد نص الليل</label>
        </>
      )}
      <div className="grid2">
        <label className="f">من يوم<input type="date" value={from} onChange={(e) => setFrom(e.target.value)} /></label>
        <label className="f">لحد يوم{mode === 'rotate' ? '' : ' (فاضي = على طول)'}<input type="date" value={to} min={from} onChange={(e) => setTo(e.target.value)} /></label>
      </div>
      <div className="muted small">{mode === 'rotate' || to ? 'بعد آخر يوم بيرجعوا لمواعيدهم الأصلية لوحدهم.' : 'الأيام اللي قبل اليوم ده بتفضل بمواعيدهم القديمة.'}</div>
      <button className="btn primary" onClick={apply}>طبّق على الكل</button>
    </Modal>
  );
}

export default function Employees({ me, ctx, reload, query }) {
  const [imp, setImp] = useState(false);
  const [q, setQ] = useState(''); const [edit, setEdit] = useState(null); const [sel, setSel] = useState([]); const [bulk, setBulk] = useState(false);
  const [showOld, setShowOld] = useState(false); const [team, setTeam] = useState(query?.get('f') === 'missing' ? 'missing' : ''); const [teams, setTeams] = useState(false);
  const [links, reloadLinks] = useLinks(true);
  const reloadAll = async () => { await reload(); reloadLinks(); };
  const fresh = ctx.employees.filter((e) => e.needs_review && e.active);
  const list = ctx.employees.filter((e) => (showOld || e.active)
    && (team === '' || (team === 'new' ? e.needs_review : team === 'missing' ? missingOf(ctx, e).missing.length > 0 : team === 'none' ? !e.team_id : e.team_id === +team))
    && (!q || [e.full_name, e.code, e.phone, e.email, e.department, e.odoo_name, teamName(ctx, e.team_id)].join(' ').toLowerCase().includes(q.toLowerCase())));
  const toggle = (id) => setSel(sel.includes(id) ? sel.filter((x) => x !== id) : [...sel, id]);
  return (
    <div className="page">
      <div className="between">
        <h1>الموظفين ({ctx.employees.filter((e) => e.active).length})</h1>
        <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
          {sel.length > 0 && <button className="btn" onClick={() => setBulk(true)}>حدد مواعيد {sel.length} موظف</button>}
          <button className="btn" onClick={() => exportEmployees(ctx, list)}>صدّر Excel</button>
          <button className="btn" onClick={() => setImp(true)}>كمّل البيانات من Excel</button>
          <button className="btn" onClick={() => setTeams(true)}>الفرق</button>
          <button className="btn primary" onClick={() => setEdit({})}>+ موظف جديد</button>
        </div>
      </div>
      {fresh.length > 0 && <div className="card" style={{ borderInlineStart: '4px solid #E8B931' }}>
        <div className="between"><span><b>{fresh.length} حساب جديد</b> <span className="muted">ناس عملوا حساب على الموقع أو اتعملهم دعوة: كمّل بياناتهم (الكود والفريق والمواعيد).</span></span>
          <button className="btn sm" onClick={() => setTeam('new')}>اعرضهم</button></div></div>}
      <div className="pills">
        <button className={`pill ${team === '' ? 'on' : ''}`} onClick={() => setTeam('')}>الكل</button>
        {(ctx.teams || []).filter((t) => t.active).map((t) => <button key={t.id} className={`pill ${team === String(t.id) ? 'on' : ''}`} onClick={() => setTeam(String(t.id))}>{t.name} ({ctx.employees.filter((e) => e.active && e.team_id === t.id).length})</button>)}
        <button className={`pill ${team === 'none' ? 'on' : ''}`} onClick={() => setTeam('none')}>من غير فريق</button>
        <button className={`pill ${team === 'missing' ? 'on' : ''}`} onClick={() => setTeam('missing')}>ملفهم ناقص ({ctx.employees.filter((e) => e.active && missingOf(ctx, e).missing.length).length})</button>
        {fresh.length > 0 && <button className={`pill ${team === 'new' ? 'on' : ''}`} onClick={() => setTeam('new')}>جداد ({fresh.length})</button>}
      </div>
      <div className="between"><input className="in" style={{ maxWidth: 360 }} placeholder="دوّر بالاسم أو الكود أو الموبايل" value={q} onChange={(e) => setQ(e.target.value)} />
        <label className="check"><input type="checkbox" checked={showOld} onChange={(e) => setShowOld(e.target.checked)} /> اعرض اللي سابوا</label></div>
      <div className="card flat scroll">
        <table className="t">
          <thead><tr><th scope="col"><input type="checkbox" aria-label="اختار الكل" checked={sel.length === list.length && list.length > 0} onChange={(e) => setSel(e.target.checked ? list.map((x) => x.id) : [])} /></th>
            <th scope="col">الاسم</th><th scope="col">الكود</th><th scope="col">الفريق</th><th scope="col">المواعيد</th><th scope="col">المرتب</th><th scope="col">الدخول</th><th scope="col"></th></tr></thead>
          <tbody>{list.map((e) => {
            const sch = scheduleOf(ctx, e, ctx.today);
            const temp = (ctx.assignments || []).some((a) => a.employee_id === e.id && !a.is_history && a.from_date <= ctx.today && a.to_date >= ctx.today);
            const custom = e.custom_start || e.custom_end || e.custom_grace != null || e.custom_work_days;
            return (
              <tr key={e.id} className={e.active ? '' : 'hl'}>
                <td><input type="checkbox" aria-label={`اختار ${e.full_name}`} checked={sel.includes(e.id)} onChange={() => toggle(e.id)} /></td>
                <th scope="row"><a href={`#/hr/employee/${e.id}`} className="bold">{e.full_name}</a>{!e.active && <span className="chip c-gray" style={{ marginInlineStart: 6 }}>ساب</span>}{e.needs_review && e.active && <span className="chip c-amber" style={{ marginInlineStart: 6 }}>جديد</span>}{team === 'missing' && <div className="amber small" style={{ whiteSpace: 'normal', fontWeight: 400 }}>ناقص: {missingOf(ctx, e).missing.join('، ')}</div>}</th>
                <td>{e.code || <span className="amber">مالوش كود</span>}{e.device_user_id && e.device_user_id !== e.code ? <span className="muted"> · بصمة {e.device_user_id}</span> : ''}{e.device_sn ? <span className="muted"> · {ctx.devices.find((d) => d.serial === e.device_sn)?.name || e.device_sn}</span> : ''}</td>
                <td>{teamName(ctx, e.team_id) || '—'}{e.odoo_name ? <div className="muted small" dir="auto">Odoo: {e.odoo_name}</div> : null}</td>
                <td>{timeLabel(sch.start)} – {timeLabel(sch.end)}{sch.season || temp ? <span className="chip c-amber" style={{ marginInlineStart: 6 }}>{sch.season || 'مؤقت'}</span> : custom ? <span className="chip c-blue" style={{ marginInlineStart: 6 }}>خاص</span> : ''}</td>
                <td>{e.pay_type === 'daily' ? `${money(e.daily_rate)} / يوم` : e.pay_type === 'hourly' ? `${money(e.hourly_rate)} / ساعة` : money(e.base_salary)}</td>
                <td>{!e.profile_id ? <span className="chip c-gray">مالوش حساب</span>
                  : links[e.id] && !links[e.id].account_active ? <span className="chip c-amber">مستني تفعيل</span>
                  : <span className="chip c-green">{links[e.id]?.role === 'admin' ? 'مدير' : links[e.id]?.role === 'editor' ? 'محرر' : 'ليه حساب'}</span>}</td>
                <td><button className="btn sm" onClick={() => setEdit(e)}>تعديل</button></td>
              </tr>
            );
          })}</tbody>
        </table>
        {list.length === 0 && <div className="empty">مفيش موظفين لسه. دوس «+ موظف جديد».</div>}
      </div>
      {edit && <EmployeeForm emp={edit.id ? edit : null} ctx={ctx} me={me} reload={reloadAll} link={links[edit.id]} onClose={() => setEdit(null)} />}
      {imp && <ImportModal ctx={ctx} reload={reload} onClose={() => setImp(false)} />}
      {teams && <Teams ctx={ctx} me={me} reload={reload} onClose={() => setTeams(false)} />}
      {bulk && <BulkSchedule ids={sel} ctx={ctx} me={me} reload={reload} onClose={() => { setBulk(false); setSel([]); }} />}
    </div>
  );
}
