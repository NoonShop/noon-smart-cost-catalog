import React, { useCallback, useEffect, useState } from 'react';
import { supabase } from '../lib/supabase.js';
import { toast } from '../components/ui.jsx';

// سجل التعديلات: كل إضافة أو تعديل أو مسح في شؤون الموظفين، مين عمله وإمتى وإيه اللي اتغير.
const TABLES = {
  hr_employees: 'بيانات الموظف', hr_requests: 'طلب', hr_exceptions: 'استثناء', hr_adjustments: 'أوفرتايم/عمولة/جزاء', hr_holidays: 'إجازة رسمية',
  hr_shifts: 'وردية', hr_settings: 'القواعد', hr_payroll_runs: 'مرتب شهر', hr_punches: 'بصمة باليد', hr_loans: 'سلفة', hr_salary_changes: 'تغيير مرتب',
  hr_documents: 'ملف', hr_settlements: 'تسوية نهاية خدمة', hr_letters: 'خطاب', hr_teams: 'فريق',
  hr_shift_assignments: 'مواعيد بتاريخ', hr_season_hours: 'مواعيد مؤقتة', hr_holiday_swaps: 'بدل إجازة رسمية', hr_leave_years: 'رصيد السنة', hr_holidays_skipped: 'إجازة مش محسوبة',
  hr_salary_payments: 'صرف مرتب', hr_appeals: 'اعتراض', hr_announcements: 'إعلان', hr_assets: 'عهدة', hr_onboarding: 'خطوة موظف جديد', hr_candidates: 'متقدم لوظيفة',
  hr_employee_info: 'بيانات شخصية', hr_services: 'طلب خدمة', hr_policies: 'لايحة', hr_reviews: 'تقييم', hr_trainings: 'تدريب',
};
const OPS = { insert: 'أضاف', update: 'عدّل', delete: 'مسح' };
const FIELDS = {
  full_name: 'الاسم', code: 'الكود', phone: 'الموبايل', email: 'الإيميل', base_salary: 'المرتب', status: 'الحالة', active: 'شغال',
  team_id: 'الفريق', shift_id: 'الوردية', device_user_id: 'رقم البصمة', device_sn: 'جهاز البصمة', hire_date: 'تاريخ التعيين', end_date: 'آخر يوم',
  amount: 'المبلغ', installment: 'القسط', closed: 'مقفولة', skips: 'شهور مؤجلة', kind: 'النوع', days: 'أيام', note: 'ملاحظة', reason: 'السبب',
  decision_note: 'رد', decided_by_name: 'اللي رد', is_exception: 'استثناء', start_date: 'من', end_date_req: 'لـ', type: 'النوع', title: 'العنوان',
  annual_leave_days: 'رصيد الإجازات', odoo_name: 'اسمه في Odoo', pay_type: 'نوع المرتب', daily_rate: 'اليومية', hourly_rate: 'سعر الساعة',
  allowances: 'البدلات', insured_wage: 'أجر الاشتراك', deduction_overrides: 'الاستقطاعات', rules: 'القواعد', deductions: 'الاستقطاعات',
  payroll_start_day: 'بداية الشهر', daily_divisor: 'قسمة اليومية', effective_from: 'من تاريخ', expires_on: 'بينتهي', punched_at: 'الوقت', name: 'الاسم',
  from_date: 'من', to_date: 'لـ', custom_start: 'بيبدأ', custom_end: 'بيخلص', custom_past_midnight: 'بعد نص الليل', past_midnight: 'بعد نص الليل', day: 'اليوم', official_day: 'اليوم الأصلي', tentative: 'متوقع',
  holiday_day: 'الإجازة', taken_on: 'اتاخدت يوم', year: 'السنة', choice: 'اختياره', remaining: 'الرصيد', carry_days: 'اترحّل', cash_days: 'أيام بفلوس', cash_amount: 'المبلغ', period_key: 'شهر',
  method: 'الطريقة', paid_on: 'اتصرف يوم', action: 'القرار', serial: 'السيريال', given_on: 'استلمها', returned_on: 'رجعت', outcome: 'النتيجة', step: 'الخطوة', stage: 'المرحلة', job: 'الوظيفة', interview_at: 'المقابلة', probation_end: 'آخر الاختبار', probation_result: 'نتيجة الاختبار',
  national_id: 'الرقم القومي', birth_date: 'تاريخ الميلاد', gender: 'النوع', marital_status: 'الحالة الاجتماعية', address: 'العنوان', qualification: 'المؤهل', military_status: 'التجنيد', insurance_no: 'الرقم التأميني',
  emergency_name: 'الطوارئ', emergency_phone: 'رقم الطوارئ', emergency_relation: 'صلته', contract_type: 'نوع العقد', contract_start: 'بداية العقد', contract_end: 'نهاية العقد', manager_id: 'المدير المباشر',
  pay_method: 'طريقة الصرف', pay_account: 'حساب المرتب', subtype: 'النوع', on_date: 'اليوم', decided_amount: 'المبلغ المعتمد', version: 'النسخة', total: 'النتيجة', start_on: 'من', end_on: 'لـ', provider: 'مقدّم التدريب', cost: 'التكلفة',
};
const ACTIONS = {
  employee_update: 'عدّل بيانات موظف', employee_create: 'أضاف موظف', request_approved: 'وافق على طلب', request_rejected: 'رفض طلب',
  payroll_approve: 'اعتمد المرتب', loan_add: 'سجّل سلفة', letter_add: 'سجّل خطاب', settlement: 'عمل تسوية', document_add: 'رفع ملف',
};
const short = (v) => {
  if (v == null || v === '') return '—';
  if (typeof v === 'boolean') return v ? 'أيوه' : 'لأ';
  if (typeof v === 'object') return Array.isArray(v) ? `${v.length} بند` : '…';
  const s = String(v); return s.length > 40 ? `${s.slice(0, 40)}…` : s;
};

function Details({ r }) {
  const d = r.details || {};
  if (r.op === 'update') {
    return <span className="small">{Object.entries(d).map(([k, [a, b]]) => <span key={k} style={{ display: 'inline-block', marginInlineEnd: 10 }}><b>{FIELDS[k] || k}</b>: {short(a)} ← {short(b)}</span>)}</span>;
  }
  if (r.tbl) {
    const pick = ['full_name', 'title', 'type', 'kind', 'amount', 'days', 'start_date', 'status', 'name', 'punched_at', 'base_salary', 'effective_from', 'from_date', 'to_date', 'day', 'holiday_day', 'taken_on', 'year', 'carry_days', 'cash_amount', 'method', 'paid_on', 'step', 'stage', 'job', 'reason'].filter((k) => d[k] != null);
    return <span className="small muted">{pick.map((k) => `${FIELDS[k] || k}: ${short(d[k])}`).join(' · ')}</span>;
  }
  return <span className="small muted">{Object.entries(d).filter(([, v]) => typeof v !== 'object').slice(0, 4).map(([k, v]) => `${FIELDS[k] || k}: ${short(v)}`).join(' · ')}</span>;
}

export function AuditList({ ctx, employeeId = null, limit = 100 }) {
  const [rows, setRows] = useState(null); const [more, setMore] = useState(false);
  const load = useCallback(async (before = null) => {
    const { data, error } = await supabase.rpc('hr_audit', { p_employee: employeeId, p_before: before, p_limit: limit });
    if (error) { toast(error.message.includes('hr_audit') ? 'شغّل تحديث قاعدة البيانات 0098' : error.message); setRows([]); return; }
    setRows((old) => (before ? [...(old || []), ...data] : data)); setMore(data.length === limit);
  }, [employeeId, limit]);
  useEffect(() => { load(); }, [load]);
  if (!rows) return <div className="muted">بيحمّل…</div>;
  if (!rows.length) return <div className="muted">مفيش تعديلات متسجلة.</div>;
  return (
    <div className="stack">
      <div className="scroll"><table className="t">
        <thead><tr><th scope="col">إمتى</th><th scope="col">مين</th><th scope="col">عمل إيه</th>{!employeeId && <th scope="col">الموظف</th>}<th scope="col">التفاصيل</th></tr></thead>
        <tbody>{rows.map((r) => (
          <tr key={r.id}>
            <td style={{ whiteSpace: 'nowrap' }}>{new Date(r.created_at).toLocaleString('ar-EG', { dateStyle: 'short', timeStyle: 'short' })}</td>
            <td>{r.actor_name}</td>
            <td>{r.tbl ? `${OPS[r.op] || r.op} ${TABLES[r.tbl] || r.tbl}` : (ACTIONS[r.action] || r.action)}</td>
            {!employeeId && <td>{r.employee_id ? <a href={`#/hr/employee/${r.employee_id}`}>{r.employee_name || '—'}</a> : '—'}</td>}
            <td><Details r={r} /></td>
          </tr>
        ))}</tbody>
      </table></div>
      {more && <button className="btn sm" style={{ alignSelf: 'flex-start' }} onClick={() => load(rows[rows.length - 1].id)}>أقدم</button>}
    </div>
  );
}

export default function AuditLog({ ctx }) {
  const [emp, setEmp] = useState('');
  return (
    <div className="page">
      <div className="between"><h1>سجل التعديلات</h1>
        <select className="in" style={{ width: 240 }} value={emp} onChange={(e) => setEmp(e.target.value)} aria-label="الموظف">
          <option value="">كل الموظفين</option>{ctx.employees.map((e) => <option key={e.id} value={e.id}>{e.full_name}</option>)}
        </select>
      </div>
      <div className="card"><AuditList key={emp} ctx={ctx} employeeId={emp || null} /></div>
    </div>
  );
}
