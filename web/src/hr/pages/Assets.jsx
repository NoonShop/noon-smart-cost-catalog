import React, { useState } from 'react';
import { AssetForm, AssetRow } from '../components/AssetsBox.jsx';
import { money } from '../lib/format.js';

export default function Assets({ ctx, reload }) {
  const [view, setView] = useState('open'); const [q, setQ] = useState('');
  const emps = Object.fromEntries(ctx.employees.map((e) => [e.id, e]));
  const all = (ctx.assets || []).filter((a) => emps[a.employee_id]);
  const list = all.filter((a) => (view === 'open' ? !a.returned_on : view === 'lost' ? a.outcome === 'lost' : a.outcome === 'returned')
    && (!q.trim() || `${a.name} ${a.serial || ''} ${emps[a.employee_id].full_name}`.toLowerCase().includes(q.trim().toLowerCase())))
    .sort((a, b) => emps[a.employee_id].full_name.localeCompare(emps[b.employee_id].full_name, 'ar'));
  const total = list.reduce((s, a) => s + (+a.value || 0), 0);
  return (
    <div className="page">
      <h1>العهد</h1>
      <div className="muted">كل حاجة مع الموظفين. الموظف مايتعملوش تسوية نهاية خدمة غير لما عهدته تتسلّم.</div>
      <div className="card"><h2>عهدة جديدة</h2><AssetForm ctx={ctx} reload={reload} /></div>
      <div className="between" style={{ flexWrap: 'wrap', gap: 8 }}>
        <div className="pills">{[['open', 'مع الموظفين'], ['returned', 'رجعت'], ['lost', 'ضاعت أو تلفت']].map(([k, l]) => <button key={k} className={`pill ${view === k ? 'on' : ''}`} onClick={() => setView(k)}>{l} ({all.filter((a) => (k === 'open' ? !a.returned_on : a.outcome === k)).length})</button>)}</div>
        <input className="in" style={{ maxWidth: 240 }} placeholder="دوّر باسم أو سيريال" aria-label="بحث" value={q} onChange={(e) => setQ(e.target.value)} />
      </div>
      <div className="card">{list.length ? list.map((a) => <AssetRow key={a.id} a={a} ctx={ctx} reload={reload} who={emps[a.employee_id]} />) : <div className="empty">مفيش عهد هنا</div>}
        {total > 0 && <div className="muted small">إجمالي القيمة: {money(total)} ج.م</div>}</div>
    </div>
  );
}
