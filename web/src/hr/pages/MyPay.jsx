import React, { useEffect, useState } from 'react';
import { supabase } from '../lib/supabase.js';
import { periodLabel, money, num } from '../lib/format.js';
import { useEmpData } from './EmpHome.jsx';

export function PaySlip({ line }) {
  const rows = [
    ['الأساسي', line.base], ['أوفرتايم', line.overtime], ['عمولات', line.commission], ['مكافآت', line.bonus],
    ['خصم غياب', -line.absence], ['خصم تأخير وانصراف', -line.late], ['جزاءات', -line.penalties], ['خصومات تانية', -line.otherDeductions],
  ].filter(([, v]) => v);
  return (
    <div className="stack" style={{ gap: 6 }}>
      {rows.map(([k, v]) => <div key={k} className="between"><span className="muted">{k}</span><span className={v < 0 ? 'red' : ''}>{v < 0 ? '- ' : ''}{money(Math.abs(v))}</span></div>)}
      <div className="between" style={{ borderTop: '1px solid #EEF0ED', paddingTop: 8 }}><span className="bold">الصافي</span><span className="bold" style={{ fontSize: 18 }}>{money(line.net)} ج.م</span></div>
    </div>
  );
}

export default function MyPay({ me, ctx }) {
  const data = useEmpData(ctx, me);
  const [slips, setSlips] = useState([]);
  useEffect(() => { supabase.rpc('hr_my_payslips').then(({ data }) => setSlips(data || [])); }, []);
  return (
    <div className="page narrow">
      <h1>مرتبي</h1>
      <div className="card">
        <div className="between"><h3>{periodLabel(data.period.key)} (لحد النهارده)</h3><span className="chip c-amber">تقديري</span></div>
        <PaySlip line={data.money} />
        <div className="muted small">اليومية = {money(data.money.base)} ÷ {num(ctx.settings.daily_divisor)} = {num(data.money.rate)} ج.م</div>
      </div>
      <h3>المرتبات المعتمدة</h3>
      {slips.length === 0 && <div className="card"><div className="empty">لسه مفيش شهور معتمدة</div></div>}
      {slips.map((s) => (
        <div className="card" key={s.period_key}><div className="between"><h3>{periodLabel(s.period_key)}</h3><span className="chip c-green">معتمد</span></div><PaySlip line={s.line} /></div>
      ))}
    </div>
  );
}
