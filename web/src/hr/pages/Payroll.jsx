import React, { useMemo, useState } from 'react';
import { kickPush } from '../../lib/app.js';
import { downloadExcel } from '../../lib/exporter.js';
import { supabase, audit, must } from '../lib/supabase.js';
import { employeePeriod, punchBelongs } from '../lib/data.js';
import { periodFor, periodByKey } from '../lib/engine.js';
import { money, periodLabel, dayLabel } from '../lib/format.js';
import { toast } from '../components/ui.jsx';
import PayoutCard, { PAY_METHODS } from '../components/PayoutBar.jsx';
import PayrollReview, { reviewItems } from '../components/PayrollReview.jsx';
import PeriodPicker from '../components/PeriodPicker.jsx';

const BASE_COLS = [['base', 'الأساسي'], ['allowances', 'بدلات'], ['overtime', 'أوفرتايم'], ['overtimeAuto', 'أوفرتايم البصمة'], ['commission', 'عمولات'], ['bonus', 'مكافآت'], ['absence', 'خصم غياب'], ['late', 'خصم تأخير وانصراف'], ['penalties', 'جزاءات'], ['otherDeductions', 'خصومات تانية']];
const NEG0 = ['absence', 'late', 'penalties', 'otherDeductions', 'loans'];

export default function Payroll({ me, ctx, reload, query }) {
  const [onlyDed, setOnlyDed] = useState(query?.get('f') === 'ded');
  const sd = ctx.settings.payroll_start_day;
  const cur = periodFor(ctx.today, sd).key;
  const [key, setKey] = useState(cur);
  const [run, setRun] = useState(undefined);
  const period = periodByKey(key, sd);
  React.useEffect(() => { setRun(undefined); supabase.from('hr_payroll_runs').select('*').eq('period_key', key).maybeSingle().then(({ data }) => setRun(data || null)); }, [key]);

  const [payments, setPayments] = useState([]);
  const loadPayments = React.useCallback(() => supabase.from('hr_salary_payments').select('*').eq('period_key', key).then(({ data }) => setPayments(data || [])), [key]);
  React.useEffect(() => { setPayments([]); loadPayments(); }, [loadPayments]);

  const calc = useMemo(() => ctx.employees.filter((e) => e.active || ctx.punches.some((p) => punchBelongs(e, p) && p.punched_at >= period.from)).map((e) => {
    return { e, p: employeePeriod(ctx, e, period, true) };
  }), [ctx, key]);
  const review = useMemo(() => reviewItems(ctx, calc, period), [ctx, calc, key]);
  const live = useMemo(() => calc.map(({ e, p }) => {
    return { employee_id: e.id, name: e.full_name, code: e.code, ...p.money, statutory_lines: p.statutoryLines, allowance_lines: p.allowanceLines, loan_lines: p.loanLines, absent: p.totals.absent, late_count: p.totals.late, penalty_days: p.totals.penaltyDays };
  }), [calc]);
  const lines = run ? run.data.lines : live;
  // أعمدة الاستقطاعات: من القواعد الشغالة، أو من الشهر المعتمد زي ما اتحفظ
  const stCols = [];
  for (const l of lines) for (const x of l.statutory_lines || []) if (!stCols.some(([k]) => k === `st_${x.id}`)) stCols.push([`st_${x.id}`, x.name]);
  const used = BASE_COLS.filter(([k]) => ['base', 'absence', 'late', 'penalties'].includes(k) || lines.some((l) => l[k]));
  const loanCol = lines.some((l) => l.loans) ? [['loans', 'أقساط السُلف']] : [];
  if (lines.some((l) => l.expenses)) loanCol.push(['expenses', 'مصروفات']);
  const COLS = stCols.length ? [...used, ['gross', 'المستحق'], ...stCols, ...loanCol, ['net', 'الصافي'], ['employerShare', 'حصة الشركة (تأمينات)']] : [...used, ...loanCol, ['net', 'الصافي']];
  const NEG = [...NEG0, ...stCols.map(([k]) => k)];
  const tot = Object.fromEntries(COLS.map(([k]) => [k, lines.reduce((s, l) => s + (l[k] || 0), 0)]));
  const ded = (l) => (l.absence || 0) + (l.late || 0) + (l.penalties || 0); const nDed = lines.filter((l) => ded(l) > 0).length;
  const shown = onlyDed ? lines.filter((l) => ded(l) > 0).sort((a, b) => ded(b) - ded(a)) : lines;
  const incomplete = period.to > ctx.today;
  const tooOld = period.from < ctx.since;

  async function approve() {
    if (incomplete && !confirm('الفترة لسه ماخلصتش. تعتمدها برضه؟')) return;
    const bad = review.filter((i) => i.level === 'bad');
    if (bad.length && !confirm(`لسه فيه حاجات محتاجة حل:\n${bad.map((i) => `- ${i.title} (${i.list.length})`).join('\n')}\n\nتعتمد برضه؟`)) return;
    try {
      await must(supabase.from('hr_payroll_runs').upsert({ period_key: key, status: 'approved', approved_by: me.id, approved_at: new Date().toISOString(), data: { lines: live, from: period.from, to: period.to } }));
      await audit(me.id, 'payroll_approve', { key, total: tot.net }); kickPush(true);
      toast('اتعتمد الشهر واتقفل'); setRun({ period_key: key, data: { lines: live } });
    } catch (e) { toast(e.message); }
  }
  async function reopen() {
    if (payments.length) return toast(`اتصرف ${payments.length} مرتب من الشهر ده. الغي الصرف الأول`);
    if (!confirm('تفتح الشهر تاني؟ الأرقام هترجع تتحسب من جديد.')) return;
    const { error } = await supabase.from('hr_payroll_runs').delete().eq('period_key', key);
    if (error) return toast(error.message);
    await audit(me.id, 'payroll_reopen', { key }); setRun(null); reload();
  }
  function exportX() {
    const columns = [['الكود', (l) => l.code], ['الاسم', (l) => l.name], ...COLS.map(([k, h]) => [h, (l) => Math.round(l[k] || 0)]),
      ['أيام غياب', (l) => l.absent], ['مرات تأخير', (l) => l.late_count], ['أيام جزاء', (l) => l.penalty_days],
      ...(payments.length ? [['اتصرف', (l) => { const p = payments.find((x) => x.employee_id === l.employee_id); return p ? `${PAY_METHODS[p.method]} ${p.paid_on}` : ''; }]] : [])];
    downloadExcel({ fileName: `payroll-${key}`, title: `مرتبات ${periodLabel(key)}`, columns, rows: lines }).catch((e) => toast(e.message));
  }
  return (
    <div className="page">
      <div className="between">
        <div className="stack" style={{ gap: 4 }}>
          <h1>مرتبات {periodLabel(key)}</h1>
          <div className="muted">{dayLabel(period.from)} – {dayLabel(period.to)} · {run ? <span className="chip c-green">معتمد ومقفول</span> : <span className="chip c-amber">مسودة بتتحسب لوحدها</span>}{incomplete && !run ? ' · الفترة لسه شغالة' : ''}</div>
        </div>
        <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', alignItems: 'center' }}>
          <PeriodPicker value={key} onChange={setKey} startDay={sd} max={cur} />
          <button className="btn" onClick={exportX}>صدّر Excel</button>
          {run ? <button className="btn" onClick={reopen}>افتح الشهر تاني</button> : <button className="btn primary" disabled={run === undefined || tooOld} onClick={approve}>اعتمد الشهر واقفله</button>}
        </div>
      </div>
      {tooOld && !run && <div className="err">الفترة دي قبل البيانات المتحملة ({ctx.since}). الأرقام ممكن تكون ناقصة.</div>}
      {run === null && !tooOld && <PayrollReview ctx={ctx} me={me} reload={reload} items={review} />}
      {run && <PayoutCard ctx={ctx} periodKey={key} lines={lines} payments={payments} onChange={loadPayments} />}
      {nDed > 0 && <div className="pills"><button className={`pill ${onlyDed ? '' : 'on'}`} onClick={() => setOnlyDed(false)}>كل الموظفين ({lines.length})</button><button className={`pill ${onlyDed ? 'on' : ''}`} onClick={() => setOnlyDed(true)}>اللي عليهم خصم ({nDed})</button></div>}
      <div className="card flat scroll">
        <table className="t">
          <thead><tr><th scope="col">الموظف</th>{COLS.map(([k, h]) => <th scope="col" key={k}>{h}</th>)}</tr></thead>
          <tbody>{shown.map((l) => (
            <tr key={l.employee_id} className="click" onClick={() => { window.location.hash = `/hr/employee/${l.employee_id}`; }}>
              <th scope="row" style={{ fontWeight: 600 }}>{l.name}</th>
              {COLS.map(([k]) => <td key={k} className={k === 'net' ? 'bold' : NEG.includes(k) && l[k] ? 'red' : ['overtime', 'commission', 'bonus', 'expenses'].includes(k) && l[k] ? 'green' : ''}>{l[k] ? `${NEG.includes(k) ? '-' : ''}${money(l[k])}` : '—'}</td>)}
            </tr>
          ))}</tbody>
          <tfoot><tr><th scope="row">{onlyDed ? 'إجمالي كل الموظفين' : 'الإجمالي'}</th>{COLS.map(([k]) => <td key={k}>{tot[k] ? `${NEG.includes(k) ? '-' : ''}${money(tot[k])}` : '—'}</td>)}</tr></tfoot>
        </table>
        {lines.length === 0 && <div className="empty">مفيش موظفين</div>}
      </div>
      {lines.filter((l) => l.cut > 0 || l.loansShort > 0).map((l) => (
        <div key={`cut-${l.employee_id}`} className="err">
          {l.name}: {l.cut > 0 ? `الخصومات أكتر من المرتب، فالصافي وقف عند صفر وماتخصمش ${money(l.cut)} ج.م. ` : ''}
          {l.loansShort > 0 ? `قسط السلفة ماتخصمش منه ${money(l.loansShort)} ج.م، وده هيتأجل لوحده لآخر السلفة لما تعتمد الشهر.` : ''}
        </div>
      ))}
      <div className="muted small">الأوفرتايم والعمولات والجزاءات اليدوية بتتضاف من صفحة الموظف ← تبويب المرتب. دوس على أي موظف عشان تشوف تفاصيله.</div>
    </div>
  );
}
