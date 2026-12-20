import React, { useEffect, useState } from 'react';
import { supabase, audit } from '../lib/supabase.js';
import { Modal, toast } from '../components/ui.jsx';
import { money, timeLabel, WEEKDAYS } from '../lib/format.js';
import { scheduleFor } from '../lib/engine.js';

const blank = { code: '', full_name: '', phone: '', email: '', department: '', job_title: '', profile_id: '', shift_id: '', base_salary: 0,
  annual_leave_days: '', opening_leave_used: 0, device_user_id: '', device_sn: '', hire_date: '', custom_start: '', custom_end: '', custom_grace: '', custom_work_days: null, active: true };

export function DaysPicker({ value, onChange }) {
  const v = value || [];
  return (
    <div className="pills">{WEEKDAYS.map((n, i) => (
      <button type="button" key={i} className={`pill ${v.includes(i) ? 'on' : ''}`} onClick={() => onChange(v.includes(i) ? v.filter((x) => x !== i) : [...v, i].sort())}>{n}</button>
    ))}</div>
  );
}

export function EmployeeForm({ emp, ctx, me, onClose, reload }) {
  const [f, setF] = useState({ ...blank, ...emp, shift_id: emp?.shift_id || ctx.shifts[0]?.id || '' });
  const [pw, setPw] = useState('');
  const [accounts, setAccounts] = useState([]);
  useEffect(() => { supabase.rpc('hr_link_candidates').then(({ data }) => setAccounts(data || [])); }, []);
  const [busy, setBusy] = useState(false);
  const set = (k) => (e) => setF({ ...f, [k]: e.target.type === 'checkbox' ? e.target.checked : e.target.value });
  async function save() {
    if (!f.code || !f.full_name) return toast('الكود والاسم مطلوبين');
    setBusy(true);
    const nul = (x) => (x === '' || x == null ? null : x);
    const row = {
      code: f.code.trim(), full_name: f.full_name.trim(), phone: nul(f.phone?.trim()), email: nul(f.email?.trim().toLowerCase()),
      department: nul(f.department), job_title: nul(f.job_title), profile_id: nul(f.profile_id), shift_id: nul(f.shift_id),
      base_salary: +f.base_salary || 0, annual_leave_days: nul(f.annual_leave_days), opening_leave_used: +f.opening_leave_used || 0,
      device_user_id: nul(f.device_user_id?.trim()) || f.code.trim(), device_sn: nul(f.device_sn), hire_date: nul(f.hire_date),
      custom_start: nul(f.custom_start), custom_end: nul(f.custom_end), custom_grace: nul(f.custom_grace),
      custom_work_days: f.custom_work_days?.length ? f.custom_work_days : null, active: f.active,
    };
    let id = emp?.id;
    const q = id ? supabase.from('hr_employees').update(row).eq('id', id).select().single() : supabase.from('hr_employees').insert(row).select().single();
    const { data, error } = await q;
    if (error) { setBusy(false); return toast(error.message.includes('duplicate') ? 'الكود أو الموبايل أو الإيميل متكرر، أو رقم البصمة ده متربط بموظف تاني على نفس الجهاز' : error.message); }
    id = data.id;
    await audit(me.id, id === emp?.id ? 'employee_update' : 'employee_create', { id, code: row.code });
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
        <label className="f">القسم<input value={f.department || ''} onChange={set('department')} /></label>
        <label className="f">الوظيفة<input value={f.job_title || ''} onChange={set('job_title')} /></label>
        <label className="f">رقمه على جهاز البصمة<input value={f.device_user_id || ''} onChange={set('device_user_id')} placeholder="لو فاضي = الكود" /></label>
        {ctx.devices.length > 0 && <label className="f">بيبصم على جهاز<select value={f.device_sn || ''} onChange={set('device_sn')}>
          <option value="">أي جهاز</option>{ctx.devices.map((d) => <option key={d.serial} value={d.serial}>{d.name || `جهاز ${d.serial}`}</option>)}
        </select></label>}
        <label className="f">تاريخ التعيين<input type="date" value={f.hire_date || ''} onChange={set('hire_date')} /></label>
        <label className="f">المرتب الأساسي<input type="number" value={f.base_salary} onChange={set('base_salary')} /></label>
        <label className="f">حسابه على الموقع<select value={f.profile_id || ''} onChange={set('profile_id')}>
          <option value="">مالوش حساب (أو اعمله واحد تحت)</option>
          {accounts.filter((a) => !a.linked || a.id === emp?.profile_id).map((a) => <option key={a.id} value={a.id}>{a.full_name || a.email} · {a.email}</option>)}
        </select></label>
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
      <h3>الدخول</h3>
      <label className="f">{f.profile_id ? 'كلمة سر جديدة لحسابه (سيبها فاضية لو مش هتغيرها)' : 'اعمله حساب بكلمة السر دي (يدخل بالكود أو الموبايل)'}<input value={pw} onChange={(e) => setPw(e.target.value)} placeholder="6 حروف أو أكتر" /></label>
      <label className="check"><input type="checkbox" checked={f.active} onChange={set('active')} /> شغال (لو اتشال، مش هيظهر ومش هيقدر يدخل)</label>
      <button className="btn primary" disabled={busy} onClick={save}>{busy ? 'بيحفظ…' : 'احفظ'}</button>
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
  const [days, setDays] = useState(null);
  async function apply() {
    const row = mode === 'shift' ? { shift_id: shift || null, custom_start: null, custom_end: null, custom_grace: null, custom_work_days: null }
      : { custom_start: st, custom_end: en, custom_grace: +gr, custom_work_days: days?.length ? days : null };
    const { error } = await supabase.from('hr_employees').update(row).in('id', ids);
    if (error) return toast(error.message);
    await audit(me.id, 'bulk_schedule', { ids, row });
    toast(`اتطبق على ${ids.length} موظف`); await reload(); onClose();
  }
  return (
    <Modal title={`مواعيد ${ids.length} موظف`} onClose={onClose}>
      <div className="pills"><button className={`pill ${mode === 'shift' ? 'on' : ''}`} onClick={() => setMode('shift')}>وردية جاهزة</button><button className={`pill ${mode === 'custom' ? 'on' : ''}`} onClick={() => setMode('custom')}>مواعيد خاصة</button></div>
      {mode === 'shift' ? (
        <label className="f">الوردية<select value={shift} onChange={(e) => setShift(e.target.value)}>{ctx.shifts.map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}</select></label>
      ) : (
        <>
          <div className="grid3">
            <label className="f">بيبدأ<input type="time" value={st} onChange={(e) => setSt(e.target.value)} /></label>
            <label className="f">بيخلص<input type="time" value={en} onChange={(e) => setEn(e.target.value)} /></label>
            <label className="f">السماح<input type="number" value={gr} onChange={(e) => setGr(e.target.value)} /></label>
          </div>
          <span className="muted small">أيام الشغل (فاضي = أيام الوردية)</span><DaysPicker value={days} onChange={setDays} />
        </>
      )}
      <button className="btn primary" onClick={apply}>طبّق على الكل</button>
    </Modal>
  );
}

export default function Employees({ me, ctx, reload }) {
  const [q, setQ] = useState(''); const [edit, setEdit] = useState(null); const [sel, setSel] = useState([]); const [bulk, setBulk] = useState(false);
  const [showOld, setShowOld] = useState(false);
  const list = ctx.employees.filter((e) => (showOld || e.active) && (!q || [e.full_name, e.code, e.phone, e.email, e.department].join(' ').toLowerCase().includes(q.toLowerCase())));
  const toggle = (id) => setSel(sel.includes(id) ? sel.filter((x) => x !== id) : [...sel, id]);
  return (
    <div className="page">
      <div className="between">
        <h1>الموظفين ({ctx.employees.filter((e) => e.active).length})</h1>
        <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
          {sel.length > 0 && <button className="btn" onClick={() => setBulk(true)}>حدد مواعيد {sel.length} موظف</button>}
          <button className="btn primary" onClick={() => setEdit({})}>+ موظف جديد</button>
        </div>
      </div>
      <div className="between"><input className="in" style={{ maxWidth: 360 }} placeholder="دوّر بالاسم أو الكود أو الموبايل" value={q} onChange={(e) => setQ(e.target.value)} />
        <label className="check"><input type="checkbox" checked={showOld} onChange={(e) => setShowOld(e.target.checked)} /> اعرض اللي سابوا</label></div>
      <div className="card flat scroll">
        <table className="t">
          <thead><tr><th scope="col"><input type="checkbox" aria-label="اختار الكل" checked={sel.length === list.length && list.length > 0} onChange={(e) => setSel(e.target.checked ? list.map((x) => x.id) : [])} /></th>
            <th scope="col">الاسم</th><th scope="col">الكود</th><th scope="col">القسم</th><th scope="col">المواعيد</th><th scope="col">المرتب</th><th scope="col">الدخول</th><th scope="col"></th></tr></thead>
          <tbody>{list.map((e) => {
            const sch = scheduleFor(e, ctx.shifts.find((s) => s.id === e.shift_id), ctx.settings);
            const custom = e.custom_start || e.custom_end || e.custom_grace != null || e.custom_work_days;
            return (
              <tr key={e.id} className={e.active ? '' : 'hl'}>
                <td><input type="checkbox" aria-label={`اختار ${e.full_name}`} checked={sel.includes(e.id)} onChange={() => toggle(e.id)} /></td>
                <th scope="row"><a href={`#/hr/employee/${e.id}`} className="bold">{e.full_name}</a>{!e.active && <span className="chip c-gray" style={{ marginInlineStart: 6 }}>ساب</span>}</th>
                <td>{e.code}{e.device_user_id && e.device_user_id !== e.code ? <span className="muted"> · بصمة {e.device_user_id}</span> : ''}{e.device_sn ? <span className="muted"> · {ctx.devices.find((d) => d.serial === e.device_sn)?.name || e.device_sn}</span> : ''}</td>
                <td>{e.department || '—'}</td>
                <td>{timeLabel(sch.start)} – {timeLabel(sch.end)}{custom ? <span className="chip c-blue" style={{ marginInlineStart: 6 }}>خاص</span> : ''}</td>
                <td>{money(e.base_salary)}</td>
                <td>{e.profile_id ? <span className="chip c-green">ليه حساب</span> : <span className="chip c-amber">مالوش حساب</span>}</td>
                <td><button className="btn sm" onClick={() => setEdit(e)}>تعديل</button></td>
              </tr>
            );
          })}</tbody>
        </table>
        {list.length === 0 && <div className="empty">مفيش موظفين لسه. دوس «+ موظف جديد».</div>}
      </div>
      {edit && <EmployeeForm emp={edit.id ? edit : null} ctx={ctx} me={me} reload={reload} onClose={() => setEdit(null)} />}
      {bulk && <BulkSchedule ids={sel} ctx={ctx} me={me} reload={reload} onClose={() => { setBulk(false); setSel([]); }} />}
    </div>
  );
}
