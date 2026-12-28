import React, { useMemo, useState } from 'react';
import { kickPush } from '../../lib/app.js';
import { supabase } from '../lib/supabase.js';
import { yearBalance, leaveYearNow, leaveYearSpan, leaveYearMonth } from '../lib/data.js';
import { leaveCash, mergeRules } from '../lib/engine.js';
import { money, num, periodLabel } from '../lib/format.js';
import { toast } from './ui.jsx';

// رصيد السنة اللي خلصت، في صفحة الموظف أول 3 شهور: يختار يترحّل ولا ياخد فلوس، والـ HR بيعتمد
export default function LeaveYearCard({ ctx, emp, reload }) {
  const year = leaveYearNow(ctx) - 1;
  const span = leaveYearSpan(ctx, year);
  const [busy, setBusy] = useState(false);
  const show = leaveYearMonth(ctx) <= '03' && ctx.since <= span.from && !(emp.hire_date && emp.hire_date > span.to);
  const left = useMemo(() => (show ? yearBalance(ctx, emp, year).remaining : 0), [ctx, emp, year, show]);
  const y = (ctx.leaveYears || []).find((r) => r.employee_id === emp.id && +r.year === year);
  if (!show || (!y && left <= 0)) return null;
  async function choose(c) {
    setBusy(true);
    const { error } = await supabase.rpc('hr_leave_year_choose', { p_year: year, p_choice: c });
    setBusy(false);
    if (error) return toast(error.message);
    toast('وصل لشؤون الموظفين'); kickPush(true); reload();
  }
  if (y?.status === 'approved') {
    return (
      <div className="card"><h3>رصيد إجازات {year}</h3>
        <div>{[+y.carry_days ? `اترحّل ${num(+y.carry_days)} يوم لرصيد ${year + 1}` : '', +y.cash_amount ? `${money(+y.cash_amount)} ج.م بدل ${num(+y.cash_days)} يوم، مع مرتب ${periodLabel(y.period_key)}` : ''].filter(Boolean).join(' · ') || 'اتقفل'}</div></div>
    );
  }
  const max = mergeRules(ctx.settings.rules).annual.carry_over_max;
  return (
    <div className="card" style={{ borderInlineStart: '4px solid #E8B931' }}>
      <h3>ليك {num(left)} يوم إجازة من {year}</h3>
      <div className="muted small">تحب يترحّلوا لرصيدك الجديد، ولا تاخد بدالهم فلوس{leaveCash(emp, ctx.settings, left) > 0 ? ` (حوالي ${money(leaveCash(emp, ctx.settings, left))} ج.م)` : ''}؟ شؤون الموظفين هي اللي بتعتمد في الآخر.{max != null ? ` أقصى ترحيل ${num(max)} يوم.` : ''}</div>
      <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
        <button className={`btn ${y?.choice === 'carry' ? 'primary' : ''}`} disabled={busy} onClick={() => choose('carry')}>{y?.choice === 'carry' ? '✓ ' : ''}رحّلهم</button>
        <button className={`btn ${y?.choice === 'cash' ? 'primary' : ''}`} disabled={busy} onClick={() => choose('cash')}>{y?.choice === 'cash' ? '✓ ' : ''}عاوز فلوس</button>
      </div>
      {y?.choice && <div className="small green">اختيارك وصل، ومستني الاعتماد. تقدر تغيّره لحد ما يتعتمد.</div>}
    </div>
  );
}
