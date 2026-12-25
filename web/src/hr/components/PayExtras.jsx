import React, { useMemo, useState } from 'react';
import { supabase, audit } from '../lib/supabase.js';
import { employeePeriod, employeeBalance } from '../lib/data.js';
import { periodFor, periodByKey, shiftPeriodKey, loanInstallment, loanLeft, loanDeferrals } from '../lib/engine.js';
import { money, num, periodLabel, dayLabel } from '../lib/format.js';
import { Modal, toast } from './ui.jsx';

// ---------- البدلات الثابتة ----------
export function AllowancesEditor({ value, onChange }) {
  const rows = value || [];
  const set = (i, k, v) => onChange(rows.map((a, j) => (j === i ? { ...a, [k]: v } : a)));
  return (
    <div className="stack" style={{ gap: 6 }}>
      {rows.map((a, i) => (
        <div key={i} className="grid3" style={{ gridTemplateColumns: '1.4fr 1fr auto auto', alignItems: 'end' }}>
          <label className="f">البدل<input value={a.name} onChange={(e) => set(i, 'name', e.target.value)} placeholder="مواصلات، أكل، تليفون…" /></label>
          <label className="f">في الشهر<input type="number" value={a.amount ?? ''} onChange={(e) => set(i, 'amount', e.target.value === '' ? null : +e.target.value)} /></label>
          <label className="check" title="لو معفي، مابيدخلش في حساب الضريبة"><input type="checkbox" checked={a.taxable === false} onChange={(e) => set(i, 'taxable', !e.target.checked)} /> معفي</label>
          <button type="button" className="btn sm" onClick={() => onChange(rows.filter((_, j) => j !== i))} aria-label="امسح البدل">✕</button>
        </div>
      ))}
      <button type="button" className="btn sm" style={{ alignSelf: 'flex-start' }} onClick={() => onChange([...rows, { name: '', amount: null, taxable: true }])}>+ بدل</button>
    </div>
  );
}

// ---------- السُلف ----------
export function LoansBox({ emp, ctx, me, reload }) {
  const cur = periodFor(ctx.today, ctx.settings.payroll_start_day).key;
  const loans = (ctx.loans || []).filter((l) => l.employee_id === emp.id);
  const [f, setF] = useState({ amount: '', installment: '', start_period: shiftPeriodKey(cur, 0), note: '' });
  async function add() {
    if (!(+f.amount > 0) || !(+f.installment > 0)) return toast('اكتب المبلغ والقسط');
    const row = { employee_id: emp.id, amount: +f.amount, installment: +f.installment, start_period: f.start_period, note: f.note || null, created_by: me.id };
    const { error } = await supabase.from('hr_loans').insert(row);
    if (error) return toast(error.message);
    await audit(me.id, 'loan_add', row); toast('اتسجلت السلفة'); setF({ ...f, amount: '', installment: '', note: '' }); reload();
  }
  async function patch(l, row, msg) {
    const { error } = await supabase.from('hr_loans').update(row).eq('id', l.id);
    if (error) return toast(error.message);
    await audit(me.id, 'loan_update', { id: l.id, ...row }); toast(msg); reload();
  }
  const months = Math.ceil((+f.amount || 0) / (+f.installment || 1));
  return (
    <div className="stack">
      {loans.length === 0 && <div className="muted">مفيش سُلف.</div>}
      {loans.map((l) => {
        const left = loanLeft(l, cur); const now = loanInstallment(l, cur);
        return (
          <div key={l.id} className="card flat" style={{ padding: 12 }}>
            <div className="between" style={{ flexWrap: 'wrap', gap: 8 }}>
              <span><b>{money(l.amount)} ج.م</b> · قسط {money(l.installment)} من {periodLabel(l.start_period)}{l.note ? ` · ${l.note}` : ''}</span>
              {l.closed ? <span className="chip c-gray">مقفولة</span> : left > 0 ? <span className="chip c-amber">فاضل {money(left)}</span> : <span className="chip c-green">اتسددت</span>}
            </div>
            {loanDeferrals(l).map((d) => (
              <div key={d.key} className="small amber">{periodLabel(d.key)}: المرتب ما شالش القسط، اتخصم {money(d.taken)} من {money(d.due)} واتأجل {money(d.deferred)} لآخر السلفة.</div>
            ))}
            {!l.closed && left > 0 && (
              <div className="between" style={{ flexWrap: 'wrap', gap: 8 }}>
                <span className="muted small">الشهر ده ({periodLabel(cur)}): {now ? `بيتخصم ${money(now)}` : 'مفيش قسط'}</span>
                <span style={{ display: 'flex', gap: 6 }}>
                  {(l.skips || []).includes(cur)
                    ? <button className="btn sm" onClick={() => patch(l, { skips: (l.skips || []).filter((k) => k !== cur) }, 'رجع القسط')}>رجّع قسط الشهر ده</button>
                    : now > 0 && <button className="btn sm" onClick={() => patch(l, { skips: [...(l.skips || []), cur] }, 'اتأجل قسط الشهر ده')}>أجّل قسط الشهر ده</button>}
                  <button className="btn sm" onClick={() => confirm('تقفل السلفة؟ مش هيتخصم منها تاني.') && patch(l, { closed: true }, 'اتقفلت السلفة')}>اقفلها</button>
                </span>
              </div>
            )}
          </div>
        );
      })}
      <h3>سلفة جديدة</h3>
      <div className="grid3" style={{ gridTemplateColumns: 'repeat(auto-fit, minmax(140px, 1fr))' }}>
        <label className="f">المبلغ<input type="number" value={f.amount} onChange={(e) => setF({ ...f, amount: e.target.value })} /></label>
        <label className="f">القسط في الشهر<input type="number" value={f.installment} onChange={(e) => setF({ ...f, installment: e.target.value })} /></label>
        <label className="f">أول شهر يتخصم<select value={f.start_period} onChange={(e) => setF({ ...f, start_period: e.target.value })}>
          {[0, 1, 2, 3].map((n) => { const k = shiftPeriodKey(cur, n); return <option key={k} value={k}>{periodLabel(k)}</option>; })}
        </select></label>
      </div>
      <label className="f">ملاحظة<input value={f.note} onChange={(e) => setF({ ...f, note: e.target.value })} /></label>
      {+f.amount > 0 && +f.installment > 0 && <div className="muted small">هتتسدد على {months} شهر.</div>}
      <button className="btn primary" style={{ alignSelf: 'flex-start' }} onClick={add}>سجّل السلفة</button>
    </div>
  );
}

// ---------- ملفات الموظف ----------
export const DOC_KINDS = { contract: 'عقد العمل', id: 'البطاقة', certificate: 'شهادة', other: 'تاني' };
export function DocumentsBox({ emp, ctx, me, reload }) {
  const docs = (ctx.documents || []).filter((d) => d.employee_id === emp.id);
  const [kind, setKind] = useState('contract'); const [exp, setExp] = useState(''); const [busy, setBusy] = useState(false);
  async function upload(file) {
    if (!file) return;
    if (file.size > 10 * 1024 * 1024) return toast('الملف أكبر من 10 ميجا');
    setBusy(true);
    const path = `${me.id}/docs/${emp.id}/${Date.now()}-${file.name.replace(/[^\w.\-]+/g, '_')}`;
    const up = await supabase.storage.from('hr-attachments').upload(path, file);
    if (up.error) { setBusy(false); return toast(up.error.message); }
    const row = { employee_id: emp.id, kind, name: file.name, path, expires_on: exp || null, created_by: me.id };
    const { error } = await supabase.from('hr_documents').insert(row);
    setBusy(false);
    if (error) return toast(error.message);
    await audit(me.id, 'document_add', row); toast('اترفع الملف'); setExp(''); reload();
  }
  async function open(d) {
    const { data, error } = await supabase.storage.from('hr-attachments').createSignedUrl(d.path, 300);
    if (error) return toast(error.message);
    window.open(data.signedUrl, '_blank', 'noopener');
  }
  async function del(d) {
    if (!confirm(`تمسح «${d.name}»؟`)) return;
    await supabase.storage.from('hr-attachments').remove([d.path]);
    const { error } = await supabase.from('hr_documents').delete().eq('id', d.id);
    if (error) return toast(error.message);
    await audit(me.id, 'document_delete', { id: d.id, name: d.name }); reload();
  }
  async function setExpiry(d, v) {
    const { error } = await supabase.from('hr_documents').update({ expires_on: v || null }).eq('id', d.id);
    if (error) return toast(error.message); reload();
  }
  return (
    <div className="stack">
      {docs.length === 0 && <div className="muted">مفيش ملفات.</div>}
      {docs.map((d) => {
        const left = d.expires_on ? Math.round((new Date(d.expires_on) - new Date(ctx.today)) / 86400000) : null;
        return (
          <div key={d.id} className="between" style={{ flexWrap: 'wrap', gap: 8 }}>
            <span><span className="chip c-blue">{DOC_KINDS[d.kind]}</span> <button className="btn btn-link" onClick={() => open(d)}>{d.name}</button></span>
            <span style={{ display: 'flex', gap: 6, alignItems: 'center' }}>
              {left != null && <span className={`chip ${left < 0 ? 'c-red' : left <= 30 ? 'c-amber' : 'c-gray'}`}>{left < 0 ? 'خلص' : `بيخلص بعد ${left} يوم`}</span>}
              <input type="date" className="in" style={{ width: 150 }} value={d.expires_on || ''} onChange={(e) => setExpiry(d, e.target.value)} aria-label="تاريخ الانتهاء" />
              <button className="btn sm danger" onClick={() => del(d)}>امسح</button>
            </span>
          </div>
        );
      })}
      <h3>ارفع ملف</h3>
      <div className="grid3" style={{ gridTemplateColumns: 'repeat(auto-fit, minmax(160px, 1fr))', alignItems: 'end' }}>
        <label className="f">النوع<select value={kind} onChange={(e) => setKind(e.target.value)}>{Object.entries(DOC_KINDS).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></label>
        <label className="f">بيخلص يوم (لو ليه)<input type="date" value={exp} onChange={(e) => setExp(e.target.value)} /></label>
        <label className="btn">{busy ? 'بيرفع…' : 'اختار الملف'}<input type="file" hidden disabled={busy} onChange={(e) => upload(e.target.files[0])} /></label>
      </div>
      <div className="muted small">قبل ما أي ملف يخلص بشهر بيظهر تنبيه في الرئيسية.</div>
    </div>
  );
}

// الملفات اللي خلصت أو هتخلص خلال 30 يوم (للرئيسية)
export function expiringDocs(ctx, days = 30) {
  const lim = new Date(new Date(ctx.today).getTime() + days * 86400000).toISOString().slice(0, 10);
  return (ctx.documents || []).filter((d) => d.expires_on && d.expires_on <= lim)
    .map((d) => ({ ...d, emp: ctx.employees.find((e) => e.id === d.employee_id) }))
    .filter((d) => d.emp?.active).sort((a, b) => (a.expires_on < b.expires_on ? -1 : 1));
}

// ---------- تسوية نهاية الخدمة ----------
export function SettlementModal({ emp, ctx, me, reload, onClose }) {
  const [last, setLast] = useState(ctx.today);
  const [bonus, setBonus] = useState(''); const [note, setNote] = useState(''); const [busy, setBusy] = useState(false);
  const held = (ctx.assets || []).filter((a) => a.employee_id === emp.id && !a.returned_on);
  const calc = useMemo(() => {
    const e = { ...emp, end_date: last };
    const c = { ...ctx, employees: ctx.employees.map((x) => (x.id === emp.id ? e : x)) };
    const period = periodFor(last, ctx.settings.payroll_start_day);
    const per = employeePeriod(c, e, period, true);
    const bal = employeeBalance({ ...c, today: last }, e);
    const rate = Number(per.money.rate) || 0;
    const leavePay = bal.remaining * rate;
    const loansLeft = (ctx.loans || []).filter((l) => l.employee_id === emp.id)
      .reduce((s, l) => s + Math.max(0, loanLeft(l, period.key)), 0);
    const total = per.money.net + leavePay - loansLeft + (+bonus || 0);
    return { period, per, bal, rate, leavePay, loansLeft, total };
  }, [emp, ctx, last, bonus]);
  async function save() {
    if (!confirm(`تقفل ملف ${emp.full_name}؟ آخر يوم ${dayLabel(last)}، وهيتوقف من الشغل.`)) return;
    setBusy(true);
    const data = { period: calc.period.key, salary: calc.per.money, leave_days: calc.bal.remaining, rate: calc.rate, leave_pay: calc.leavePay,
      loans_left: calc.loansLeft, bonus: +bonus || 0, total: calc.total, note };
    const s1 = await supabase.from('hr_settlements').insert({ employee_id: emp.id, last_day: last, data, created_by: me.id });
    if (s1.error) { setBusy(false); return toast(s1.error.message); }
    const s2 = await supabase.from('hr_employees').update({ end_date: last, active: false }).eq('id', emp.id);
    if (s2.error) { setBusy(false); return toast(s2.error.message); }
    for (const l of (ctx.loans || []).filter((x) => x.employee_id === emp.id && !x.closed)) await supabase.from('hr_loans').update({ closed: true }).eq('id', l.id);
    await audit(me.id, 'settlement', { employee_id: emp.id, last_day: last, total: calc.total });
    setBusy(false); toast('اتعملت التسوية'); printSettlement(emp, last, data, ctx.settings.company_name); reload(); onClose();
  }
  const row = (k, v, cls = '') => <div className="between"><span className="muted">{k}</span><span className={cls}>{v}</span></div>;
  return (
    <Modal title={`تسوية نهاية خدمة ${emp.full_name}`} onClose={onClose}>
      <label className="f">آخر يوم شغل<input type="date" value={last} onChange={(e) => setLast(e.target.value)} /></label>
      {row(`مرتب ${periodLabel(calc.period.key)} لحد آخر يوم (بعد الخصومات والاستقطاعات)`, money(calc.per.money.net))}
      {row(`رصيد إجازات ما اتاخدش: ${num(calc.bal.remaining)} يوم × ${money(calc.rate)}`, `+ ${money(calc.leavePay)}`, 'green')}
      {calc.loansLeft > 0 && row('باقي السُلف', `- ${money(calc.loansLeft)}`, 'red')}
      <label className="f">مكافأة نهاية خدمة أو مبالغ تانية (اختياري)<input type="number" value={bonus} onChange={(e) => setBonus(e.target.value)} /></label>
      <label className="f">ملاحظة<input value={note} onChange={(e) => setNote(e.target.value)} /></label>
      <div className="between" style={{ borderTop: '1px solid #EEF0ED', paddingTop: 8 }}><b>الإجمالي المستحق</b><b style={{ fontSize: 18 }}>{money(calc.total)} ج.م</b></div>
      <div className="muted small">لما تأكد: الموظف بيتوقف، والسُلف بتتقفل، والمرتب بعد آخر يوم مابيتحسبش، وبتطلع ورقة التسوية تطبعها أو تحفظها PDF.</div>
      {held.length > 0 && <div className="err">لسه عليه عهدة: {held.map((a) => a.name).join('، ')}. سجّل إنها رجعت (أو ضاعت) من تبويب «العهدة» في صفحته، وبعدها أكّد التسوية.</div>}
      <button className="btn primary" disabled={busy || held.length > 0} onClick={save}>{busy ? 'بيحفظ…' : 'أكّد التسوية'}</button>
    </Modal>
  );
}

// ---------- الطباعة / PDF ----------
export const esc = (s) => String(s ?? '').replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
export function printHtml(title, body, { signatures = true } = {}) {
  const w = window.open('', '_blank', 'width=820,height=900');
  if (!w) return toast('المتصفح منع الصفحة الجديدة. اسمح بالـ popups للموقع ده.');
  w.document.write(`<!doctype html><html dir="rtl" lang="ar"><head><meta charset="utf-8"><title>${esc(title)}</title>
<style>body{font-family:Tahoma,Arial,sans-serif;margin:32px;color:#111;line-height:1.9}h1{font-size:20px;margin:0 0 4px}.muted{color:#666;font-size:13px}
.head{display:flex;justify-content:space-between;border-bottom:2px solid #111;padding-bottom:8px;margin-bottom:20px}.center{text-align:center}.dots{border-bottom:1px dotted #555;display:inline-block;min-width:160px}
.box{border:1px solid #999;padding:10px;min-height:70px;margin:8px 0}th,td.c{border:1px solid #999;padding:6px;text-align:center}table.grid{border-collapse:collapse}table.grid td{border:1px solid #999;height:26px}
table{width:100%;border-collapse:collapse;margin-top:16px}td{padding:8px;border-bottom:1px solid #ddd}td:last-child{text-align:left;font-variant-numeric:tabular-nums}
tr.total td{font-weight:bold;font-size:16px;border-top:2px solid #111}.neg{color:#b00}.sig{margin-top:48px;display:flex;justify-content:space-between}
@media print{button{display:none}}</style></head><body>${body}
${signatures ? '<div class="sig"><span>توقيع الموظف: ..................</span><span>توقيع الإدارة: ..................</span></div>' : ''}
<p><button onclick="print()">اطبع / احفظ PDF</button></p><script>setTimeout(()=>print(),300)</script></body></html>`);
  w.document.close();
}
const tr = (k, v, neg) => `<tr><td>${esc(k)}</td><td class="${neg ? 'neg' : ''}">${neg ? '- ' : ''}${money(Math.abs(v))}</td></tr>`;
export function payslipRows(line) {
  const st = line.statutory_lines || line.__st || [];
  const al = line.allowance_lines || line.__al || [];
  return [
    ['الأساسي', line.base], ...al.map((a) => [`بدل ${a.name}`, a.amount]),
    ...(!al.length && line.allowances ? [['بدلات', line.allowances]] : []),
    ['أوفرتايم', line.overtime], ['أوفرتايم من البصمة', line.overtimeAuto], ['عمولات', line.commission], ['مكافآت', line.bonus],
    ['خصم غياب', -line.absence], ['خصم تأخير وانصراف', -line.late], ['جزاءات', -line.penalties], ['خصومات تانية', -line.otherDeductions],
    ...(st.length ? [['المستحق قبل الاستقطاعات', line.gross, 'sub']] : []),
    ...st.map((l) => [l.name, -l.amount]),
    ['قسط السلفة', -line.loans],
    ['مصروفات راجعالك', line.expenses],
    ['خصومات ماتخصمتش (المرتب مايكفيش)', line.cut],
  ].filter(([, v]) => v);
}
export function printPayslip(emp, periodKey, line, company) {
  const rows = payslipRows(line).map(([k, v]) => tr(k, v, v < 0)).join('');
  printHtml(`قسيمة ${emp.full_name} ${periodKey}`, `<h1>قسيمة مرتب · ${esc(periodLabel(periodKey))}</h1>
<div class="muted">${esc(company || '')} · ${esc(emp.full_name)}${emp.code ? ` · كود ${esc(emp.code)}` : ''}</div>
<table>${rows}<tr class="total"><td>الصافي</td><td>${money(line.net)} ج.م</td></tr></table>`);
}
export function printSettlement(emp, last, d, company) {
  printHtml(`تسوية ${emp.full_name}`, `<h1>تسوية نهاية الخدمة</h1>
<div class="muted">${esc(company || '')} · ${esc(emp.full_name)}${emp.code ? ` · كود ${esc(emp.code)}` : ''} · آخر يوم ${esc(dayLabel(last))}</div>
<table>${tr(`مرتب ${periodLabel(d.period)} لحد آخر يوم`, d.salary.net)}${tr(`رصيد إجازات ${num(d.leave_days)} يوم`, d.leave_pay)}
${d.loans_left ? tr('باقي السُلف', -d.loans_left, true) : ''}${d.bonus ? tr('مكافأة ومبالغ تانية', d.bonus) : ''}
<tr class="total"><td>الإجمالي المستحق</td><td>${money(d.total)} ج.م</td></tr></table>${d.note ? `<p>${esc(d.note)}</p>` : ''}`);
}
export { periodByKey };
