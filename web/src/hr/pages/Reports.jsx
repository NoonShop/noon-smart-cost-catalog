import React, { useMemo, useState } from 'react';
import { downloadExcel } from '../../lib/exporter.js';
import { employeePeriod, teamName } from '../lib/data.js';
import { periodFor, periodByKey, shiftPeriodKey } from '../lib/engine.js';
import { money, num, periodLabel } from '../lib/format.js';
import { employeeBalance } from '../lib/data.js';
import { loanLeft, daysBetween } from '../lib/engine.js';
import { LABELS, infoOf } from '../lib/info.js';
import { toast } from '../components/ui.jsx';
import PeriodPicker from '../components/PeriodPicker.jsx';

// التقارير: الانضباط (مين أكتر واحد بيتأخر ويغيب)، تكلفة الفرق، ومقارنة الشهور. كلها تتصدّر Excel.
const worked = (days) => days.filter((d) => d.in != null && d.out != null && d.out > d.in && ['present', 'mission'].includes(d.status)).reduce((s, d) => s + d.out - d.in, 0);

function rowsFor(ctx, key) {
  const period = periodByKey(key, ctx.settings.payroll_start_day);
  return ctx.employees.filter((e) => e.active || (e.end_date && e.end_date >= period.from)).map((e) => {
    const p = employeePeriod(ctx, e, period);
    const past = p.days.filter((d) => d.date <= ctx.today);
    const lateMin = past.reduce((s, d) => s + (d.flags.includes('في السماح') ? 0 : d.lateMin || 0), 0);
    return { e, team: teamName(ctx, e.team_id) || 'من غير فريق', t: p.totals, m: p.money, lateMin, worked: worked(past),
      letters: (ctx.letters || []).filter((l) => l.employee_id === e.id && ['warning', 'penalty', 'notice'].includes(l.kind) && l.letter_date >= period.from && l.letter_date <= period.to).length };
  });
}

function Discipline({ ctx, rows, pkey }) {
  const [sort, setSort] = useState('late');
  const S = { late: (r) => r.t.late * 1000 + r.lateMin, lateMin: (r) => r.lateMin, absent: (r) => r.t.absent, missing: (r) => r.t.missing, penalty: (r) => r.t.penaltyDays + r.letters };
  const list = [...rows].sort((a, b) => S[sort](b) - S[sort](a));
  const top = list[0] && S[sort](list[0]) > 0 ? list[0] : null;
  function exportX() {
    downloadExcel({ fileName: `discipline-${pkey}`, title: `الانضباط ${periodLabel(pkey)}`, rows: list, columns: [
      ['الاسم', (r) => r.e.full_name], ['الفريق', (r) => r.team], ['مرات التأخير', (r) => r.t.late], ['دقايق التأخير', (r) => r.lateMin],
      ['انصراف بدري', (r) => r.t.early], ['غياب', (r) => r.t.absent], ['بصمة ناقصة', (r) => r.t.missing], ['أذونات', (r) => r.t.permissions],
      ['أيام جزاء', (r) => r.t.penaltyDays], ['خطابات انضباط', (r) => r.letters], ['خصومات', (r) => Math.round(r.m.absence + r.m.late + r.m.penalties)]] }).catch((e) => toast(e.message));
  }
  return (
    <div className="card">
      <div className="between"><h2>الانضباط · {periodLabel(pkey)}</h2><button className="btn sm" onClick={exportX}>Excel</button></div>
      {top && <div className="amber">الأكتر {({ late: 'تأخير', lateMin: 'دقايق تأخير', absent: 'غياب', missing: 'بصمات ناقصة', penalty: 'جزاءات' })[sort]}: <b>{top.e.full_name}</b></div>}
      <div className="pills">{[['late', 'التأخير'], ['lateMin', 'دقايق التأخير'], ['absent', 'الغياب'], ['missing', 'البصمة الناقصة'], ['penalty', 'الجزاءات']].map(([k, l]) => <button key={k} className={`pill ${sort === k ? 'on' : ''}`} onClick={() => setSort(k)}>رتّب بـ {l}</button>)}</div>
      <div className="scroll"><table className="t">
        <thead><tr><th scope="col">#</th><th scope="col">الموظف</th><th scope="col">الفريق</th><th scope="col">تأخير</th><th scope="col">دقايق</th><th scope="col">بدري</th><th scope="col">غياب</th><th scope="col">بصمة ناقصة</th><th scope="col">أذونات</th><th scope="col">أيام جزاء</th><th scope="col">خطابات</th><th scope="col">الخصومات</th></tr></thead>
        <tbody>{list.map((r, i) => (
          <tr key={r.e.id} className="click" onClick={() => { location.hash = `#/hr/employee/${r.e.id}`; }}>
            <td>{i + 1}</td><th scope="row">{r.e.full_name}</th><td className="muted">{r.team}</td>
            <td className={r.t.late ? 'amber' : ''}>{r.t.late}</td><td>{r.lateMin || '—'}</td><td>{r.t.early || '—'}</td><td className={r.t.absent ? 'red' : ''}>{r.t.absent}</td>
            <td>{r.t.missing || '—'}</td><td>{r.t.permissions || '—'}</td><td className={r.t.penaltyDays ? 'red' : ''}>{num(r.t.penaltyDays)}</td><td>{r.letters || '—'}</td>
            <td className="red">{money(r.m.absence + r.m.late + r.m.penalties) || '—'}</td>
          </tr>
        ))}</tbody>
      </table></div>
    </div>
  );
}

function TeamCost({ rows, pkey }) {
  const teams = Object.values(rows.reduce((a, r) => {
    const t = (a[r.team] ||= { team: r.team, n: 0, gross: 0, statutory: 0, loans: 0, net: 0, employer: 0, overtime: 0, worked: 0 });
    t.n++; t.gross += r.m.gross ?? r.m.net; t.statutory += r.m.statutory || 0; t.loans += r.m.loans || 0; t.net += r.m.net; t.employer += r.m.employerShare || 0;
    t.overtime += (r.m.overtime || 0) + (r.m.overtimeAuto || 0); t.worked += r.worked;
    return a;
  }, {})).sort((a, b) => b.gross + b.employer - (a.gross + a.employer));
  const total = teams.reduce((s, t) => s + t.gross + t.employer, 0);
  function exportX() {
    downloadExcel({ fileName: `team-cost-${pkey}`, title: `تكلفة الفرق ${periodLabel(pkey)}`, rows: teams, columns: [
      ['الفريق', (t) => t.team], ['الموظفين', (t) => t.n], ['المستحق', (t) => Math.round(t.gross)], ['أوفرتايم', (t) => Math.round(t.overtime)],
      ['استقطاعات', (t) => Math.round(t.statutory)], ['حصة الشركة', (t) => Math.round(t.employer)], ['التكلفة على الشركة', (t) => Math.round(t.gross + t.employer)],
      ['الصافي للموظفين', (t) => Math.round(t.net)], ['ساعات الشغل', (t) => Math.round(t.worked / 60)]] }).catch((e) => toast(e.message));
  }
  return (
    <div className="card">
      <div className="between"><h2>تكلفة الفرق · {periodLabel(pkey)}</h2><button className="btn sm" onClick={exportX}>Excel</button></div>
      <div className="muted small">التكلفة على الشركة = المستحق للموظف (بعد خصومات الحضور) + حصة الشركة في التأمينات. الشهر الحالي لحد النهارده.</div>
      <div className="scroll"><table className="t">
        <thead><tr><th scope="col">الفريق</th><th scope="col">موظفين</th><th scope="col">المستحق</th><th scope="col">أوفرتايم</th><th scope="col">حصة الشركة</th><th scope="col">التكلفة</th><th scope="col">من الإجمالي</th><th scope="col">ساعات الشغل</th></tr></thead>
        <tbody>{teams.map((t) => (
          <tr key={t.team}><th scope="row">{t.team}</th><td>{t.n}</td><td>{money(t.gross)}</td><td>{money(t.overtime) || '—'}</td><td>{money(t.employer) || '—'}</td>
            <td className="bold">{money(t.gross + t.employer)}</td><td>{total ? `${Math.round(((t.gross + t.employer) / total) * 100)}%` : '—'}</td><td>{num(Math.round(t.worked / 60))}</td></tr>
        ))}
          <tr><th scope="row">الإجمالي</th><td>{rows.length}</td><td colSpan={3}></td><td className="bold">{money(total)}</td><td colSpan={2}></td></tr>
        </tbody>
      </table></div>
    </div>
  );
}

function Months({ ctx, cur }) {
  const keys = useMemo(() => Array.from({ length: 6 }, (_, i) => shiftPeriodKey(cur, i - 5)).filter((k) => periodByKey(k, ctx.settings.payroll_start_day).from >= ctx.since), [cur, ctx]);
  const data = useMemo(() => keys.map((k) => {
    const rs = rowsFor(ctx, k);
    return { key: k, n: rs.length, net: rs.reduce((s, r) => s + r.m.net, 0), cost: rs.reduce((s, r) => s + (r.m.gross ?? r.m.net) + (r.m.employerShare || 0), 0),
      late: rs.reduce((s, r) => s + r.t.late, 0), absent: rs.reduce((s, r) => s + r.t.absent, 0), deduct: rs.reduce((s, r) => s + r.m.absence + r.m.late + r.m.penalties, 0),
      overtime: rs.reduce((s, r) => s + (r.m.overtime || 0) + (r.m.overtimeAuto || 0), 0) };
  }), [ctx, keys]);
  const max = Math.max(1, ...data.map((d) => d.late + d.absent));
  function exportX() {
    downloadExcel({ fileName: 'hr-months', title: 'مقارنة الشهور', rows: data, columns: [
      ['الشهر', (d) => periodLabel(d.key)], ['موظفين', (d) => d.n], ['التكلفة', (d) => Math.round(d.cost)], ['الصافي', (d) => Math.round(d.net)],
      ['أوفرتايم', (d) => Math.round(d.overtime)], ['خصومات', (d) => Math.round(d.deduct)], ['مرات تأخير', (d) => d.late], ['أيام غياب', (d) => d.absent]] }).catch((e) => toast(e.message));
  }
  return (
    <div className="card">
      <div className="between"><h2>آخر 6 شهور</h2><button className="btn sm" onClick={exportX}>Excel</button></div>
      <div className="scroll"><table className="t">
        <thead><tr><th scope="col">الشهر</th><th scope="col">موظفين</th><th scope="col">التكلفة</th><th scope="col">الصافي</th><th scope="col">أوفرتايم</th><th scope="col">خصومات</th><th scope="col">تأخير</th><th scope="col">غياب</th><th scope="col" style={{ width: 160 }}></th></tr></thead>
        <tbody>{data.map((d, i) => {
          const prev = data[i - 1];
          const arrow = (a, b) => (prev ? (a > b ? ' ▲' : a < b ? ' ▼' : '') : '');
          return (
            <tr key={d.key}><th scope="row">{periodLabel(d.key)}{d.key === cur ? ' (لحد النهارده)' : ''}</th><td>{d.n}</td><td>{money(d.cost)}{arrow(d.cost, prev?.cost)}</td><td>{money(d.net)}</td>
              <td>{money(d.overtime) || '—'}</td><td>{money(d.deduct) || '—'}</td><td className="amber">{d.late}{arrow(d.late, prev?.late)}</td><td className="red">{d.absent}{arrow(d.absent, prev?.absent)}</td>
              <td><div style={{ display: 'flex', height: 10, borderRadius: 5, overflow: 'hidden', background: '#EEF0ED' }}>
                <div style={{ width: `${(d.late / max) * 100}%`, background: '#E8B931' }} /><div style={{ width: `${(d.absent / max) * 100}%`, background: '#B3261E' }} /></div></td>
            </tr>
          );
        })}</tbody>
      </table></div>
      <div className="muted small">الشهور من أول السنة بس (البصمات المحمّلة). ▲ زاد عن الشهر اللي قبله، ▼ قل. الشريط: التأخير (أصفر) والغياب (أحمر).</div>
    </div>
  );
}

// القوى العاملة: العدد، الداخلين والخارجين، والدوران (اللي سابوا ÷ متوسط العدد)
function Workforce({ ctx }) {
  const act = ctx.employees.filter((e) => e.active); const y = ctx.today.slice(0, 4);
  const months = Array.from({ length: 12 }, (_, i) => { const d = new Date(Date.UTC(+y, +ctx.today.slice(5, 7) - 12 + i, 1)); return d.toISOString().slice(0, 7); });
  const inn = (m) => ctx.employees.filter((e) => e.hire_date?.startsWith(m)); const out = (m) => ctx.employees.filter((e) => e.end_date?.startsWith(m));
  const hired = months.reduce((s, m) => s + inn(m).length, 0); const left = months.reduce((s, m) => s + out(m).length, 0); const avg = act.length + (left - hired) / 2;
  const ten = act.filter((e) => e.hire_date); const avgTen = ten.length ? ten.reduce((s, e) => s + daysBetween(e.hire_date, ctx.today), 0) / ten.length / 365 : 0;
  const count = (f) => Object.entries(act.reduce((a, e) => { const k = f(e) || 'مش متحدد'; a[k] = (a[k] || 0) + 1; return a; }, {})).sort((a, b) => b[1] - a[1]);
  const Block = ({ t, l }) => <div className="stack" style={{ gap: 8 }}><h3>{t}</h3>{l.map(([k, n]) => <div key={k} className="stack" style={{ gap: 4 }}><div className="between small"><span>{k}</span><b>{n}</b></div><div className="bar"><div style={{ width: `${(n / (act.length || 1)) * 100}%` }} /></div></div>)}</div>;
  const nohire = act.length - ten.length;
  return (
    <div className="card">
      <h2>القوى العاملة</h2>
      <div className="stats">{[['موظفين دلوقتي', act.length], ['اتعيّنوا في 12 شهر', hired], ['سابوا في 12 شهر', left], ['معدل الدوران', avg > 0 ? `${Math.round((left / avg) * 100)}%` : '—'], ['متوسط مدة الشغل', ten.length ? `${num(Math.round(avgTen * 10) / 10)} سنة` : '—']].map(([l, v]) => <div key={l} className="stat" style={{ background: '#F7F8F6' }}><div className="muted">{l}</div><div className="v">{v}</div></div>)}</div>
      {nohire > 0 && <div className="amber small">{nohire} موظف مالهمش تاريخ تعيين، فالأرقام دي ناقصة لحد ما يتكتب.</div>}
      <div className="grid3" style={{ gap: 20, alignItems: 'start' }}><Block t="حسب الفريق" l={count((e) => teamName(ctx, e.team_id))} /><Block t="حسب نوع العقد" l={count((e) => LABELS.contract_type[infoOf(ctx, e.id).contract_type])} /><Block t="حسب النوع" l={count((e) => LABELS.gender[infoOf(ctx, e.id).gender])} /></div>
      <div className="scroll"><table className="t"><thead><tr><th scope="col">الشهر</th><th scope="col">اتعيّنوا</th><th scope="col">سابوا</th></tr></thead><tbody>{months.filter((m) => inn(m).length || out(m).length).reverse().map((m) => <tr key={m}><th scope="row">{periodLabel(m)}</th><td>{inn(m).map((e) => e.full_name).join('، ') || '—'}</td><td>{out(m).map((e) => e.full_name).join('، ') || '—'}</td></tr>)}</tbody></table></div>
    </div>
  );
}

// رصيد الإجازات والسلف لكل موظف
function Balances({ ctx }) {
  const cur = periodFor(ctx.today, ctx.settings.payroll_start_day).key;
  const rows = useMemo(() => ctx.employees.filter((e) => e.active).map((e) => ({ e, b: employeeBalance(ctx, e), loan: (ctx.loans || []).filter((l) => l.employee_id === e.id && !l.closed).reduce((s, l) => s + Math.max(0, loanLeft(l, cur)), 0), assets: (ctx.assets || []).filter((a) => a.employee_id === e.id && !a.returned_on).length })), [ctx]);
  function exportX() { downloadExcel({ fileName: 'hr-balances', title: 'أرصدة الإجازات والسلف', rows, columns: [['الكود', (r) => r.e.code], ['الاسم', (r) => r.e.full_name], ['الفريق', (r) => teamName(ctx, r.e.team_id)], ['رصيد السنة', (r) => r.b.entitlement], ['فاضل', (r) => r.b.remaining], ['باقي السلف', (r) => Math.round(r.loan)], ['عهد معاه', (r) => r.assets]] }).catch((e) => toast(e.message)); }
  return (
    <div className="card">
      <div className="between"><h2>الأرصدة والسلف</h2><button className="btn sm" onClick={exportX}>Excel</button></div>
      <div className="scroll"><table className="t"><thead><tr><th scope="col">الموظف</th><th scope="col">الفريق</th><th scope="col">رصيد السنة</th><th scope="col">اتاخد</th><th scope="col">فاضل</th><th scope="col">باقي السلف</th><th scope="col">عهد</th></tr></thead>
        <tbody>{rows.map((r) => <tr key={r.e.id} className="click" onClick={() => { location.hash = `#/hr/employee/${r.e.id}`; }}><th scope="row">{r.e.full_name}</th><td className="muted">{teamName(ctx, r.e.team_id) || '—'}</td><td>{num(r.b.entitlement)}</td><td>{num(r.b.entitlement - r.b.remaining)}</td><td className="bold">{num(r.b.remaining)}</td><td>{r.loan ? money(r.loan) : '—'}</td><td>{r.assets || '—'}</td></tr>)}</tbody>
        <tfoot><tr><th scope="row">الإجمالي</th><td /><td>{num(rows.reduce((s, r) => s + r.b.entitlement, 0))}</td><td /><td>{num(rows.reduce((s, r) => s + r.b.remaining, 0))}</td><td>{money(rows.reduce((s, r) => s + r.loan, 0))}</td><td>{rows.reduce((s, r) => s + r.assets, 0)}</td></tr></tfoot></table></div>
    </div>
  );
}

export default function Reports({ ctx }) {
  const cur = periodFor(ctx.today, ctx.settings.payroll_start_day).key;
  const [pkey, setPkey] = useState(cur);
  const [tab, setTab] = useState('discipline');
  const rows = useMemo(() => (!['discipline', 'cost'].includes(tab) ? [] : rowsFor(ctx, pkey)), [ctx, pkey, tab]);
  return (
    <div className="page">
      <div className="between"><h1>التقارير</h1>
        <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', alignItems: 'center' }}>
          <div className="pills">{[['discipline', 'الانضباط'], ['cost', 'تكلفة الفرق'], ['months', 'مقارنة الشهور'], ['people', 'القوى العاملة'], ['balances', 'الأرصدة والسلف']].map(([k, l]) => <button key={k} className={`pill ${tab === k ? 'on' : ''}`} onClick={() => setTab(k)}>{l}</button>)}</div>
          {['discipline', 'cost'].includes(tab) && <PeriodPicker value={pkey} onChange={setPkey} startDay={ctx.settings.payroll_start_day} max={cur} />}
        </div>
      </div>
      {tab === 'discipline' && <Discipline ctx={ctx} rows={rows} pkey={pkey} />}
      {tab === 'cost' && <TeamCost rows={rows} pkey={pkey} />}
      {tab === 'people' && <Workforce ctx={ctx} />}
      {tab === 'balances' && <Balances ctx={ctx} />}
      {tab === 'months' && <Months ctx={ctx} cur={cur} />}
    </div>
  );
}
