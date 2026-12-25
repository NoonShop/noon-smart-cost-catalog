import React, { useState } from 'react';
import { supabase } from '../lib/supabase.js';
import { LABELS, fromNationalId, infoOf, missingOf } from '../lib/info.js';
import { toast } from './ui.jsx';

const PERSONAL = ['national_id', 'birth_date', 'gender', 'marital_status', 'military_status', 'qualification', 'address', 'emergency_name', 'emergency_phone', 'emergency_relation', 'pay_method', 'pay_account'];
const HR_ONLY = ['insurance_no', 'contract_type', 'contract_start', 'contract_end', 'manager_id'];
export const FIELD_LABELS = {
  national_id: 'الرقم القومي', birth_date: 'تاريخ الميلاد', gender: 'النوع', marital_status: 'الحالة الاجتماعية', military_status: 'الموقف من التجنيد', qualification: 'المؤهل', address: 'العنوان',
  emergency_name: 'في الطوارئ نكلم مين', emergency_phone: 'رقمه', emergency_relation: 'صلته بيه', pay_method: 'بيقبض إزاي', pay_account: 'رقم أو عنوان الحساب',
  insurance_no: 'الرقم التأميني', contract_type: 'نوع العقد', contract_start: 'بداية العقد', contract_end: 'نهاية العقد', manager_id: 'مديره المباشر',
};

// بيانات الموظف الشخصية. self = الموظف بيكمّلها بنفسه (من غير العقد والمدير)
export default function InfoBox({ ctx, emp, reload, self = false }) {
  const cur = infoOf(ctx, emp.id);
  const keys = self ? PERSONAL : [...PERSONAL, ...HR_ONLY];
  const [f, setF] = useState(Object.fromEntries([...PERSONAL, ...HR_ONLY].map((k) => [k, cur[k] ?? ''])));
  const [busy, setBusy] = useState(false);
  const set = (k) => (e) => {
    const v = k === 'national_id' ? e.target.value.replace(/[٠-٩]/g, (d) => '٠١٢٣٤٥٦٧٨٩'.indexOf(d)).replace(/\D/g, '').slice(0, 14) : e.target.value;
    const auto = k === 'national_id' ? fromNationalId(v) : null;
    setF({ ...f, [k]: v, ...(auto ? { birth_date: f.birth_date || auto.birth_date, gender: f.gender || auto.gender } : {}) });
  };
  async function save() {
    if (f.national_id && f.national_id.length !== 14) return toast('الرقم القومي لازم 14 رقم');
    setBusy(true);
    const row = Object.fromEntries(keys.map((k) => [k, typeof f[k] === 'string' ? f[k].trim() || null : f[k] ?? null]));
    const { error } = self ? await supabase.rpc('hr_save_my_file', { p: row }) : await supabase.from('hr_employee_info').upsert({ employee_id: emp.id, ...row }, { onConflict: 'employee_id' });
    setBusy(false);
    if (error) return toast(/check constraint/.test(error.message) ? 'فيه تاريخ أو رقم مش مظبوط' : error.message);
    toast('اتحفظت البيانات'); reload();
  }
  const input = (k, props = {}) => <label className="f" key={k}>{self && k === 'emergency_name' ? 'في الطوارئ نكلم مين' : self ? ({ pay_method: 'بتقبض إزاي', emergency_relation: 'صلته بيك' }[k] || FIELD_LABELS[k]) : FIELD_LABELS[k]}
    {LABELS[k] ? <select value={f[k]} onChange={set(k)} {...props}><option value="">—</option>{Object.entries(LABELS[k]).map(([v, l]) => <option key={v} value={v}>{l}</option>)}</select>
      : <input value={f[k]} onChange={set(k)} {...props} />}</label>;
  const lockId = self && !!cur.national_id; const lockPay = self && !!cur.pay_account;
  const m = missingOf(ctx, emp);
  return (
    <div className="stack" style={{ gap: 14 }}>
      {!self && <div className="stack" style={{ gap: 6 }}>
        <div className="between"><b className="small">الملف كامل {m.pct}%</b>{m.missing.length > 0 && <span className="amber small">ناقص: {m.missing.join('، ')}</span>}</div>
        <div className="bar"><div style={{ width: `${m.pct}%` }} /></div></div>}
      <h3>بيانات شخصية</h3>
      <div className="grid3">
        {input('national_id', { dir: 'ltr', inputMode: 'numeric', disabled: lockId })}{input('birth_date', { type: 'date' })}{input('gender')}
        {input('marital_status')}{f.gender !== 'female' && input('military_status')}{input('qualification')}
      </div>
      {input('address')}
      <h3>في حالة الطوارئ</h3>
      <div className="grid3">{input('emergency_name')}{input('emergency_phone', { dir: 'ltr', inputMode: 'tel' })}{input('emergency_relation', { placeholder: 'أخ، زوجة…' })}</div>
      <h3>صرف المرتب</h3>
      <div className="grid3">{input('pay_method', { disabled: lockPay })}{f.pay_method && f.pay_method !== 'cash' && input('pay_account', { dir: 'ltr', disabled: lockPay })}</div>
      {(lockId || lockPay) && <div className="muted small">الرقم القومي وحساب المرتب بعد ما يتسجلوا بيتغيروا من شؤون الموظفين بس.</div>}
      {!self && <>
        <h3>العقد والإدارة</h3>
        <div className="grid3">
          {input('contract_type')}{input('contract_start', { type: 'date' })}{f.contract_type !== 'permanent' && input('contract_end', { type: 'date' })}{input('insurance_no', { dir: 'ltr' })}
          <label className="f">{FIELD_LABELS.manager_id}<select value={f.manager_id} onChange={set('manager_id')}><option value="">—</option>{ctx.employees.filter((e) => (e.active || e.id === f.manager_id) && e.id !== emp.id).map((e) => <option key={e.id} value={e.id}>{e.full_name}</option>)}</select></label>
        </div>
        <div className="muted small">قبل نهاية العقد بشهر بيظهر تنبيه في الرئيسية وبيوصلك إشعار.</div>
      </>}
      <button className="btn primary" style={{ alignSelf: 'flex-start' }} disabled={busy} onClick={save}>{busy ? 'بيحفظ…' : 'احفظ البيانات'}</button>
    </div>
  );
}
