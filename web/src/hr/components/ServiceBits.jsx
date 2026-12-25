import React, { useState } from 'react';
import { kickPush } from '../../lib/app.js';
import { supabase } from '../lib/supabase.js';
import { loanLeft, periodFor } from '../lib/engine.js';
import { dayLabel, money, periodLabel } from '../lib/format.js';
import { openAssets } from './AssetsBox.jsx';
import { toast } from './ui.jsx';

export const KINDS = { loan: 'سلفة', expense: 'مصروفات', certificate: 'شهادة أو خطاب', resignation: 'استقالة', other: 'طلب تاني' };
const EXPENSES = ['مواصلات', 'شحن وتوصيل', 'أكل', 'أدوات ومستلزمات', 'تليفون ونت', 'سفر', 'تاني'];
const CERTS = { 'شهادة مفردات مرتب': 'salary_cert', 'خطاب لمن يهمه الأمر': 'to_whom', 'شهادة خبرة': 'experience' };
const ST = { pending: ['c-amber', 'مستني الموافقة'], approved: ['c-green', 'اتوافق'], rejected: ['c-red', 'اترفض'], cancelled: ['c-gray', 'اتلغى'] };
export const ServiceStatus = ({ s }) => <span className={`chip ${ST[s.status][0]}`}>{ST[s.status][1]}</span>;

export async function openFile(path) {
  const { data, error } = await supabase.storage.from('hr-attachments').createSignedUrl(path, 300);
  if (error) return toast(error.message); window.open(data.signedUrl, '_blank', 'noopener');
}
// سطر واحد بيقول الطلب إيه
export function serviceText(s) {
  if (s.kind === 'loan') return `سلفة ${money(+(s.decided_amount ?? s.amount))} ج.م · قسط ${money(+s.installment)} في الشهر`;
  if (s.kind === 'expense') return `مصروفات ${money(+(s.decided_amount ?? s.amount))} ج.م${s.subtype ? ` · ${s.subtype}` : ''} · يوم ${dayLabel(s.on_date)}`;
  if (s.kind === 'certificate') return `${s.subtype || 'شهادة'}${s.to_whom ? ` · مقدمة إلى ${s.to_whom}` : ''}`;
  if (s.kind === 'resignation') return `استقالة · آخر يوم ${dayLabel(s.on_date)}`;
  return s.details || 'طلب';
}
export function serviceResult(s) {
  if (s.status !== 'approved') return '';
  if (s.kind === 'loan') return `أول قسط في ${periodLabel(s.period_key)}`;
  if (s.kind === 'expense') return s.paid_how === 'cash' ? 'اتدفعت كاش' : `على مرتب ${periodLabel(s.period_key)}`;
  return '';
}

// uid: الحساب اللي بيرفع الملف. emps: الـ HR بيختار باسم مين
export function ServiceForm({ ctx, uid, emps = null, onDone }) {
  const blank = { amount: '', installment: '', on_date: '', subtype: '', to_whom: '', details: '' };
  const [kind, setKind] = useState('loan'); const [f, setF] = useState(blank); const [emp, setEmp] = useState(''); const [file, setFile] = useState(null); const [busy, setBusy] = useState(false);
  const set = (k) => (e) => setF({ ...f, [k]: e.target.value });
  const pick = (k) => { setKind(k); setFile(null); setF({ ...blank, on_date: k === 'expense' ? ctx.today : '', subtype: k === 'expense' ? EXPENSES[0] : k === 'certificate' ? Object.keys(CERTS)[0] : '' }); };
  async function send() {
    if (emps && !emp) return toast('اختار الموظف');
    if (kind === 'resignation' && !window.confirm('تبعت طلب الاستقالة؟')) return;
    if (file && file.size > 10 * 1024 * 1024) return toast('الملف أكبر من 10 ميجا');
    setBusy(true);
    const p = { ...f };
    if (file) {
      const path = `${uid}/services/${Date.now()}-${file.name.replace(/[^\w.\-]+/g, '_')}`;
      const up = await supabase.storage.from('hr-attachments').upload(path, file);
      if (up.error) { setBusy(false); return toast(up.error.message); }
      p.file_path = path; p.file_name = file.name;
    }
    const { error } = await supabase.rpc('hr_service_add', { p_kind: kind, p, ...(emps ? { p_employee: emp } : {}) });
    setBusy(false);
    if (error) return toast(error.message);
    toast('اتبعت الطلب'); kickPush(true); pick(kind); onDone();
  }
  const months = +f.amount > 0 && +f.installment > 0 ? Math.ceil(+f.amount / +f.installment) : 0;
  return (
    <div className="stack">
      <div className="pills">{Object.entries(KINDS).map(([k, l]) => <button key={k} type="button" className={`pill ${kind === k ? 'on' : ''}`} onClick={() => pick(k)}>{l}</button>)}</div>
      {emps && <label className="f">الموظف<select value={emp} onChange={(e) => setEmp(e.target.value)}><option value="">اختار</option>{emps.map((e) => <option key={e.id} value={e.id}>{e.full_name}</option>)}</select></label>}
      <div className="grid2">
        {['loan', 'expense'].includes(kind) && <label className="f">المبلغ (ج.م)<input type="number" min="1" inputMode="decimal" value={f.amount} onChange={set('amount')} /></label>}
        {kind === 'loan' && <label className="f">القسط في الشهر<input type="number" min="1" inputMode="decimal" value={f.installment} onChange={set('installment')} /></label>}
        {kind === 'expense' && <label className="f">يوم<input type="date" max={ctx.today} value={f.on_date} onChange={set('on_date')} /></label>}
        {kind === 'expense' && <label className="f">النوع<select value={f.subtype} onChange={set('subtype')}>{EXPENSES.map((x) => <option key={x}>{x}</option>)}</select></label>}
        {kind === 'certificate' && <label className="f">إيه بالظبط<select value={f.subtype} onChange={set('subtype')}>{Object.keys(CERTS).map((x) => <option key={x}>{x}</option>)}</select></label>}
        {kind === 'certificate' && <label className="f">مقدمة إلى<input value={f.to_whom} onChange={set('to_whom')} placeholder="البنك، السفارة…" /></label>}
        {kind === 'resignation' && <label className="f">آخر يوم شغل<input type="date" min={ctx.today} value={f.on_date} onChange={set('on_date')} /></label>}
      </div>
      {months > 0 && kind === 'loan' && <div className="muted small">هتتسدد على {months} شهر من المرتب.</div>}
      <label className="f">{kind === 'resignation' ? 'السبب' : kind === 'other' ? 'التفاصيل' : 'ملاحظة (اختياري)'}<textarea rows={2} maxLength={1000} value={f.details} onChange={set('details')} /></label>
      {['expense', 'other'].includes(kind) && <label className="f">{kind === 'expense' ? 'صورة الإيصال' : 'مرفق (اختياري)'}<input type="file" accept="image/*,.pdf" key={kind + busy} onChange={(e) => setFile(e.target.files[0] || null)} /></label>}
      <button className="btn primary" style={{ alignSelf: 'flex-start' }} disabled={busy} onClick={send}>{busy ? 'بيبعت…' : 'ابعت الطلب'}</button>
    </div>
  );
}

// كارت الـ HR: بيقرر، ولو فلوس بيقدر يغيّر المبلغ قبل ما يوافق
export function ServiceCard({ s, ctx, reload }) {
  const e = ctx.employees.find((x) => x.id === s.employee_id);
  const [note, setNote] = useState(''); const [amount, setAmount] = useState(+s.amount || ''); const [inst, setInst] = useState(+s.installment || ''); const [pay, setPay] = useState('payroll'); const [busy, setBusy] = useState(false);
  if (!e) return null;
  const cur = periodFor(ctx.today, ctx.settings.payroll_start_day).key;
  const old = s.kind === 'loan' && s.status === 'pending' ? (ctx.loans || []).filter((l) => l.employee_id === e.id && !l.closed).reduce((t, l) => t + Math.max(0, loanLeft(l, cur)), 0) : 0;
  const held = s.kind === 'resignation' ? openAssets(ctx, e.id) : [];
  async function decide(ok) {
    setBusy(true);
    const { error } = await supabase.rpc('hr_service_decide', { p_id: s.id, p_approve: ok, p_note: note || null, ...(ok && s.amount ? { p_amount: +amount, ...(s.kind === 'loan' ? { p_installment: +inst } : { p_pay: pay }) } : {}) });
    setBusy(false);
    if (error) return toast(error.message);
    toast(ok ? 'اتوافق' : 'اترفض'); kickPush(true); reload();
  }
  return (
    <div className="stack" style={{ border: '1px solid #E7EAE6', borderRadius: 12, padding: 12, gap: 8 }}>
      <div className="between"><a className="bold" href={`#/hr/employee/${e.id}`}>{e.full_name}</a>{s.status !== 'pending' ? <ServiceStatus s={s} /> : <span className="chip c-blue">{KINDS[s.kind]}</span>}</div>
      <div>{serviceText(s)}</div>
      {s.details && s.kind !== 'other' && <div className="muted">«{s.details}»</div>}
      {old > 0 && <div className="small amber">عليه سلفة قديمة فاضل منها {money(old)} ج.م</div>}
      {held.length > 0 && <div className="small amber">عليه عهدة: {held.map((a) => a.name).join('، ')}</div>}
      {s.file_path && <button className="btn sm" style={{ alignSelf: 'flex-start' }} onClick={() => openFile(s.file_path)}>افتح المرفق</button>}
      {s.status !== 'pending' && <div className="small muted">{[serviceResult(s), s.decided_by_name && `رد ${s.decided_by_name}`, s.decision_note && `«${s.decision_note}»`].filter(Boolean).join(' · ')}</div>}
      {s.kind === 'certificate' && s.status !== 'rejected' && s.status !== 'cancelled' && <a className="btn sm" style={{ alignSelf: 'flex-start' }} href={`#/hr/forms?f=${CERTS[s.subtype] || 'to_whom'}&e=${e.id}`}>اطبع الشهادة</a>}
      {s.kind === 'resignation' && s.status === 'approved' && e.active && <a className="btn sm" style={{ alignSelf: 'flex-start' }} href={`#/hr/employee/${e.id}`}>صفحته ← تسوية نهاية الخدمة</a>}
      {s.status === 'pending' && <>
        {s.amount && <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
          <label className="f" style={{ width: 120 }}>المبلغ<input type="number" min="1" value={amount} onChange={(x) => setAmount(x.target.value)} /></label>
          {s.kind === 'loan' ? <label className="f" style={{ width: 120 }}>القسط<input type="number" min="1" value={inst} onChange={(x) => setInst(x.target.value)} /></label>
            : <label className="f" style={{ width: 150 }}>هتتدفع<select value={pay} onChange={(x) => setPay(x.target.value)}><option value="payroll">مع المرتب</option><option value="cash">كاش دلوقتي</option></select></label>}
        </div>}
        <input className="in" placeholder="ملاحظة للموظف (اختياري)" value={note} onChange={(x) => setNote(x.target.value)} />
        <div style={{ display: 'flex', gap: 8 }}><button className="btn primary sm" disabled={busy} onClick={() => decide(true)}>وافق</button><button className="btn danger sm" disabled={busy} onClick={() => decide(false)}>ارفض</button></div>
      </>}
    </div>
  );
}
