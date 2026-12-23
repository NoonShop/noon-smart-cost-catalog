import React, { useEffect, useState } from 'react';
import { supabase } from '../lib/supabase.js';
import { periodLabel, money, num, dayLabel } from '../lib/format.js';
import { useEmpData } from './EmpHome.jsx';
import { PAY_METHODS } from '../components/PayoutBar.jsx';
import { payslipRows, printPayslip } from '../components/PayExtras.jsx';

export function PaySlip({ line, st, al }) {
  const rows = payslipRows({ ...line, __st: st, __al: al });
  return (
    <div className="stack" style={{ gap: 6 }}>
      {rows.map(([k, v, sub]) => <div key={k} className="between" style={sub ? { borderTop: '1px dashed #E3E6E1', paddingTop: 6 } : undefined}><span className={sub ? 'bold' : 'muted'}>{k}</span><span className={v < 0 ? 'red' : sub ? 'bold' : ''}>{v < 0 ? '- ' : ''}{money(Math.abs(v))}</span></div>)}
      <div className="between" style={{ borderTop: '1px solid #EEF0ED', paddingTop: 8 }}><span className="bold">الصافي</span><span className="bold" style={{ fontSize: 18 }}>{money(line.net)} ج.م</span></div>
    </div>
  );
}

export default function MyPay({ me, ctx }) {
  const data = useEmpData(ctx, me);
  const [slips, setSlips] = useState([]);
  const [paid, setPaid] = useState([]);
  useEffect(() => { supabase.from('hr_salary_payments').select('period_key,method,paid_on').eq('employee_id', me.id).then(({ data }) => setPaid(data || [])); }, [me.id]);
  useEffect(() => { supabase.rpc('hr_my_payslips').then(({ data }) => setSlips(data || [])); }, []);
  return (
    <div className="page narrow">
      <h1>مرتبي</h1>
      <div className="card">
        <div className="between"><h3>{periodLabel(data.period.key)} (لحد النهارده)</h3><span className="chip c-amber">تقديري</span></div>
        <PaySlip line={data.money} st={data.statutoryLines} al={data.allowanceLines} />
        <button className="btn sm" style={{ alignSelf: 'flex-start' }} onClick={() => printPayslip(me, data.period.key, { ...data.money, statutory_lines: data.statutoryLines, allowance_lines: data.allowanceLines }, ctx.settings.company_name)}>نزّل القسيمة PDF</button>
        {(me.pay_type || 'monthly') === 'monthly' && <div className="muted small">اليومية = {money(data.money.base)} ÷ {num(ctx.settings.daily_divisor)} = {num(data.money.rate)} ج.م</div>}
      </div>
      <h3>المرتبات المعتمدة</h3>
      {slips.length === 0 && <div className="card"><div className="empty">لسه مفيش شهور معتمدة</div></div>}
      {slips.map((s) => (
        <div className="card" key={s.period_key}><div className="between"><h3>{periodLabel(s.period_key)}</h3>{(() => { const p = paid.find((x) => x.period_key === s.period_key); return p ? <span className="chip c-green">اتصرف {PAY_METHODS[p.method]} · {dayLabel(p.paid_on, false)}</span> : <span className="chip c-amber">معتمد، لسه مااتصرفش</span>; })()}</div><PaySlip line={s.line} />
          <button className="btn sm" style={{ alignSelf: 'flex-start' }} onClick={() => printPayslip(me, s.period_key, s.line, ctx.settings.company_name)}>نزّل القسيمة PDF</button></div>
      ))}
    </div>
  );
}
