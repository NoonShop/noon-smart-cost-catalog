import React, { useState } from 'react';
import { kickPush } from '../../lib/app.js';
import { supabase } from '../lib/supabase.js';
import { dayLabel, money } from '../lib/format.js';
import { toast } from './ui.jsx';
import { infoOf } from '../lib/info.js';

export const PAY_METHODS = { cash: 'كاش', instapay: 'InstaPay', transfer: 'تحويل بنكي' };

// صرف الشهر المعتمد: كله مرة واحدة أو موظف موظف
export default function PayoutCard({ ctx, periodKey, lines, payments, onChange }) {
  const [method, setMethod] = useState('cash'); const [date, setDate] = useState(ctx.today); const [busy, setBusy] = useState(false);
  const paid = new Map(payments.map((p) => [p.employee_id, p]));
  const left = lines.filter((l) => !paid.has(l.employee_id) && l.net > 0);
  async function pay(ids) {
    setBusy(true);
    const { data, error } = await supabase.rpc('hr_mark_paid', { p_period: periodKey, p_employees: ids, p_method: method, p_paid_on: date });
    setBusy(false);
    if (error) return toast(error.message);
    toast(`اتسجل صرف ${data} مرتب. اللي ليه حساب وصله إشعار`); kickPush(true); onChange();
  }
  async function undo(l) {
    if (!window.confirm(`تلغي صرف مرتب ${l.name}؟`)) return;
    const { error } = await supabase.rpc('hr_unmark_paid', { p_period: periodKey, p_employee: l.employee_id });
    if (error) return toast(error.message); toast('اتلغى'); onChange();
  }
  const sum = left.reduce((s, l) => s + l.net, 0);
  return (
    <div className="card">
      <div className="between"><h2>صرف المرتبات</h2><span className={`chip ${left.length ? 'c-amber' : 'c-green'}`}>{left.length ? `اتصرف ${paid.size} · فاضل ${left.length} (${money(sum)} ج.م)` : 'كله اتصرف'}</span></div>
      {left.length > 0 && <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', alignItems: 'end' }}>
        <label className="f">الطريقة<select value={method} onChange={(e) => setMethod(e.target.value)}>{Object.entries(PAY_METHODS).map(([k, l]) => <option key={k} value={k}>{l}</option>)}</select></label>
        <label className="f">يوم<input type="date" value={date} max={ctx.today} onChange={(e) => setDate(e.target.value)} /></label>
        <button className="btn primary" disabled={busy} onClick={() => window.confirm(`تسجّل صرف ${left.length} مرتب (${money(sum)} ج.م) ${PAY_METHODS[method]}؟`) && pay(left.map((l) => l.employee_id))}>اتصرف للكل ({left.length})</button>
      </div>}
      <div className="stack" style={{ gap: 8 }}>
        {lines.map((l) => { const p = paid.get(l.employee_id); return (
          <div key={l.employee_id} className="between" style={{ flexWrap: 'wrap', gap: 6 }}>
            <span><b>{l.name}</b> · {money(l.net)} ج.م{!p && infoOf(ctx, l.employee_id).pay_method ? <span className="muted small"> · بيقبض {PAY_METHODS[infoOf(ctx, l.employee_id).pay_method]}{infoOf(ctx, l.employee_id).pay_account ? <> <bdi dir="ltr">{infoOf(ctx, l.employee_id).pay_account}</bdi></> : null}</span> : null}</span>
            {p ? <span><span className="chip c-green">اتصرف {PAY_METHODS[p.method]} · {dayLabel(p.paid_on, false)}</span> <button className="btn sm" onClick={() => undo(l)}>إلغاء</button></span>
              : l.net > 0 ? <button className="btn sm" disabled={busy} onClick={() => pay([l.employee_id])}>اتصرف ({PAY_METHODS[method]})</button> : <span className="muted small">صافي صفر</span>}
          </div>); })}
      </div>
      <div className="muted small">ده تسجيل بس، مابيحوّلش فلوس. والشهر اللي اتصرف منه مرتب مايتفتحش تاني غير لما تلغي الصرف.</div>
    </div>
  );
}
