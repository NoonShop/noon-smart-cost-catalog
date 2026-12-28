import React, { useCallback, useEffect, useMemo, useState } from 'react';
import { supabase } from '../lib/supabase.js';
import { loadContext, yearBalance, leaveYearNow, leaveYearSpan, leaveYearMonth } from '../lib/data.js';
import { leaveCash, mergeRules, periodFor, shiftPeriodKey } from '../lib/engine.js';
import { money, num, periodLabel } from '../lib/format.js';
import { toast, Loading } from '../components/ui.jsx';

const inYear = (e, year, ctx) => !(e.hire_date && e.hire_date > (ctx ? leaveYearSpan(ctx, year).to : `${year}-12-31`));
// موظفين ليهم رصيد من السنة دي ولسه ماتقفلش
export function openYears(ctx, year) {
  return ctx.employees.filter((e) => e.active && inYear(e, year, ctx) && !(ctx.leaveYears || []).some((y) => y.employee_id === e.id && +y.year === year && y.status === 'approved') && yearBalance(ctx, e, year).remaining > 0);
}

function Row({ ctx, e, b, y, year, closed, period, periods, reload }) {
  const max = mergeRules(ctx.settings.rules).annual.carry_over_max;
  const start = useCallback((rem, choice) => { const carry = choice === 'cash' ? 0 : max == null ? rem : Math.min(rem, +max); return { carry, cash: choice === 'cash' ? rem : 0 }; }, [max]);
  const [rem, setRem] = useState(b.remaining); const [split, setSplit] = useState(() => start(b.remaining, y?.choice));
  const [amount, setAmount] = useState(null); const [per, setPer] = useState(period); const [busy, setBusy] = useState(false);
  const auto = leaveCash(e, ctx.settings, +split.cash || 0); const amt = amount ?? auto;
  async function rpc(fn, args, ok) {
    setBusy(true); const { error } = await supabase.rpc(fn, args); setBusy(false);
    if (error) return toast(error.message); toast(ok); reload();
  }
  const approve = () => rpc('hr_leave_year_decide', { p_employee: e.id, p_year: year, p_remaining: +rem || 0, p_carry: +split.carry || 0, p_cash_days: +split.cash || 0, p_amount: +amt || 0, p_period: per }, 'اتعتمد');
  const head = <><th scope="row"><a className="bold" href={`#/hr/employee/${e.id}`}>{e.full_name}</a></th><td>{num(b.entitlement)}{b.carried > 0 && <div className="muted small">منهم {num(b.carried)} مترحّلين</div>}</td><td>{num(b.used)}</td></>;
  if (y?.status === 'approved') {
    return <tr>{head}<td className="bold">{num(+y.remaining)}</td><td colSpan="3">{[+y.carry_days ? `اترحّل ${num(+y.carry_days)} يوم` : '', +y.cash_amount ? `${money(+y.cash_amount)} ج.م بدل ${num(+y.cash_days)} يوم (مرتب ${periodLabel(y.period_key)})` : ''].filter(Boolean).join(' · ') || 'اتقفل من غير ترحيل ولا فلوس'}</td>
      <td><span className="chip c-green">معتمد</span> <button className="btn sm" disabled={busy} onClick={() => rpc('hr_leave_year_undo', { p_employee: e.id, p_year: year }, 'اتلغى الاعتماد')}>إلغاء</button></td></tr>;
  }
  if (!closed) return <tr>{head}<td className="bold green">{num(b.remaining)}</td><td colSpan="3" className="muted">لو فضلوا لآخر السنة: {money(leaveCash(e, ctx.settings, b.remaining))} ج.م</td><td /></tr>;
  const inp = { width: 74 };
  return (
    <tr>{head}
      <td><input className="in" style={inp} type="number" step="0.5" aria-label="الرصيد" value={rem} onChange={(ev) => { setRem(ev.target.value); setSplit(start(+ev.target.value || 0, +split.cash > 0 && +split.carry === 0 ? 'cash' : 'carry')); setAmount(null); }} /></td>
      <td><div className="pills" style={{ flexWrap: 'nowrap' }}>
        <button className={`pill ${+split.carry > 0 && !+split.cash ? 'on' : ''}`} onClick={() => { setSplit(start(+rem || 0, 'carry')); setAmount(null); }}>ترحيل</button>
        <button className={`pill ${+split.cash > 0 && !+split.carry ? 'on' : ''}`} onClick={() => { setSplit(start(+rem || 0, 'cash')); setAmount(null); }}>فلوس</button></div>
        {y?.choice && <div className="small amber">هو اختار: {y.choice === 'cash' ? 'فلوس' : 'ترحيل'}</div>}</td>
      <td><label className="small muted">يترحّل <input className="in" style={inp} type="number" step="0.5" value={split.carry} onChange={(ev) => setSplit({ ...split, carry: ev.target.value })} /></label></td>
      <td><label className="small muted">بفلوس <input className="in" style={inp} type="number" step="0.5" value={split.cash} onChange={(ev) => { setSplit({ ...split, cash: ev.target.value }); setAmount(null); }} /></label>
        {+split.cash > 0 && <div style={{ display: 'flex', gap: 6, marginTop: 6, alignItems: 'center' }}><input className="in" style={{ width: 100 }} type="number" aria-label="المبلغ" value={amt} onChange={(ev) => setAmount(ev.target.value)} /><span className="small">ج.م مع مرتب</span>
          <select className="in" style={{ width: 130 }} aria-label="شهر المرتب" value={per} onChange={(ev) => setPer(ev.target.value)}>{periods.map((k) => <option key={k} value={k}>{periodLabel(k)}</option>)}</select></div>}</td>
      <td><button className="btn sm primary" disabled={busy} onClick={approve}>اعتمد</button></td></tr>
  );
}

export default function LeaveYear({ ctx: base, reload: reloadBase }) {
  const thisYear = leaveYearNow(base);
  const [year, setYear] = useState(leaveYearMonth(base) <= '06' ? thisYear - 1 : thisYear);
  const [wide, setWide] = useState(null); const [approved, setApproved] = useState(null);
  const yFrom = leaveYearSpan(base, year).from;
  const need = base.since > yFrom;   // السنة القديمة مش محمّلة: نحمّلها لوحدها
  const load = useCallback(async () => {
    if (!need) return;
    try { setWide({ year, ctx: await loadContext(yFrom) }); } catch (e) { toast(e.message); }
  }, [need, year, yFrom]);
  useEffect(() => { load(); }, [load, base]);
  useEffect(() => { supabase.from('hr_payroll_runs').select('period_key').eq('status', 'approved').then(({ data }) => setApproved((data || []).map((r) => r.period_key))); }, []);
  const ctx = need ? (wide?.year === year ? wide.ctx : null) : base;
  const closed = year < thisYear;
  const list = useMemo(() => (ctx ? ctx.employees.filter((e) => e.active && inYear(e, year, ctx)).map((e) => ({ e, b: yearBalance(ctx, e, year), y: (ctx.leaveYears || []).find((r) => r.employee_id === e.id && +r.year === year) })) : []), [ctx, year]);
  const periods = useMemo(() => { const k = periodFor(base.today, base.settings.payroll_start_day).key; return [-1, 0, 1, 2].map((i) => shiftPeriodKey(k, i)).filter((x) => !(approved || []).includes(x)); }, [base, approved]);
  const cur = periodFor(base.today, base.settings.payroll_start_day).key;
  const period = periods.includes(cur) ? cur : periods[0];
  const n = mergeRules(base.settings.rules).annual.cash_month_days || 14;
  const waiting = list.filter((r) => r.y?.status !== 'approved' && r.b.remaining > 0).length;
  return (
    <div className="page">
      <div className="between"><h1>رصيد إجازات {year}</h1>
        <div className="pills">{[thisYear - 2, thisYear - 1, thisYear].map((y) => <button key={y} className={`pill ${y === year ? 'on' : ''}`} onClick={() => setYear(y)}>{y}</button>)}</div></div>
      <div className="muted">{closed
        ? `اللي فاضل لكل موظف من ${year}: يترحّل لرصيد ${year + 1}، أو ياخد بداله فلوس بتنزل في مرتبه. ${num(n)} يوم = شهر مرتب، وأقل من كده كل يوم بيوميته العادية. تقدر تقسم الأيام بين الاتنين.`
        : `السنة لسه ماخلصتش، وده الرصيد لحد النهارده. أول يناير هتختار لكل موظف: ترحيل ولا فلوس.`}</div>
      {closed && waiting > 0 && <div className="amber">{waiting} موظف لسه رصيدهم ماتقفلش.</div>}
      {!ctx || !approved ? <Loading /> : (
        <div className="card flat scroll"><table className="t">
          <thead><tr><th scope="col">الموظف</th><th scope="col">الرصيد السنوي</th><th scope="col">اتاخد</th><th scope="col">الفاضل</th><th scope="col">{closed ? 'الاختيار' : 'بالفلوس'}</th><th scope="col"></th><th scope="col"></th><th scope="col"></th></tr></thead>
          <tbody>{list.map(({ e, b, y }) => <Row key={`${e.id}|${year}|${y?.status || ''}|${y?.choice || ''}|${b.remaining}`} ctx={ctx} e={e} b={b} y={y} year={year} closed={closed} period={period} periods={periods} reload={reloadBase} />)}</tbody>
        </table>{list.length === 0 && <div className="empty">مفيش موظفين</div>}</div>
      )}
    </div>
  );
}
