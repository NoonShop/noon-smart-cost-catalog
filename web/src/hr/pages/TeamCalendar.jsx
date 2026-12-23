import React, { useMemo, useState } from 'react';
import { dayPlan } from '../lib/plan.js';
import { addDays, weekday } from '../lib/engine.js';
import { dayLabel, WEEKDAYS } from '../lib/format.js';

const CHIP = { leave: 'c-blue', pending: 'c-amber', mission: 'c-purple', off: 'c-gray', work: 'c-green', none: 'c-gray' };
export default function TeamCalendar({ ctx }) {
  const sat = (d) => addDays(d, -((weekday(d) + 1) % 7));
  const [start, setStart] = useState(sat(ctx.today)); const [team, setTeam] = useState('');
  const days = useMemo(() => Array.from({ length: 7 }, (_, i) => addDays(start, i)), [start]);
  const rows = useMemo(() => ctx.employees.filter((e) => e.active && (!team || (team === 'none' ? !e.team_id : e.team_id === +team))).map((e) => ({ e, p: days.map((d) => dayPlan(ctx, e, d)) })), [ctx, days, team]);
  return (
    <div className="page">
      <div className="between" style={{ flexWrap: 'wrap', gap: 8 }}>
        <h1>مين موجود</h1>
        <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', alignItems: 'center' }}>
          {ctx.teams?.length > 0 && <select className="in" style={{ width: 150 }} aria-label="الفريق" value={team} onChange={(e) => setTeam(e.target.value)}><option value="">كل الفرق</option>{ctx.teams.filter((t) => t.active).map((t) => <option key={t.id} value={t.id}>{t.name}</option>)}<option value="none">من غير فريق</option></select>}
          <button className="btn sm" aria-label="الأسبوع اللي قبله" onClick={() => setStart(addDays(start, -7))}>›</button>
          <button className="btn sm" onClick={() => setStart(sat(ctx.today))}>الأسبوع ده</button>
          <button className="btn sm" aria-label="الأسبوع اللي بعده" onClick={() => setStart(addDays(start, 7))}>‹</button>
        </div>
      </div>
      <div className="muted">من {dayLabel(days[0])} لـ {dayLabel(days[6])}. حسب الإجازات والورديات المتسجلة، مش البصمة.</div>
      <div className="card flat scroll"><table className="t">
        <thead><tr><th scope="col">الموظف</th>{days.map((d) => <th scope="col" key={d} style={d === ctx.today ? { background: '#FFF7D6' } : undefined}>{WEEKDAYS[weekday(d)]}<div className="muted small">{d.slice(8)}/{d.slice(5, 7)}</div></th>)}</tr></thead>
        <tbody>{rows.map(({ e, p }) => <tr key={e.id}><th scope="row"><a href={`#/hr/employee/${e.id}`}>{e.full_name}</a></th>{p.map((x, i) => <td key={i}>{x.kind === 'none' ? <span className="muted">—</span> : <span className={`chip ${x.perm ? 'c-amber' : CHIP[x.kind]}`}>{x.label}</span>}</td>)}</tr>)}</tbody>
        <tfoot><tr><th scope="row">موجودين</th>{days.map((d, i) => <td key={d}>{rows.filter((r) => ['work', 'mission', 'pending'].includes(r.p[i].kind)).length} من {rows.filter((r) => !['none', 'off'].includes(r.p[i].kind)).length}</td>)}</tr></tfoot>
      </table>{!rows.length && <div className="empty">مفيش موظفين هنا</div>}</div>
    </div>
  );
}
