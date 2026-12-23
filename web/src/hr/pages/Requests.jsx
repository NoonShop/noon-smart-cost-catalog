import React, { useState } from 'react';
import { REQUEST_LABELS } from '../lib/engine.js';
import { employeePeriod } from '../lib/data.js';
import { periodFor } from '../lib/engine.js';
import { AppealCard } from '../components/DayActions.jsx';
import RequestCard from '../components/Decide.jsx';

function Appeals({ ctx, reload }) {
  const [old, setOld] = useState(false);
  const all = ctx.appeals || []; const open = all.filter((a) => a.status === 'pending'); const done = all.filter((a) => a.status !== 'pending').slice(0, 30);
  if (!all.length) return null;
  const dayOf = (a) => { const e = ctx.employees.find((x) => x.id === a.employee_id); return e && a.status === 'pending' ? employeePeriod(ctx, e, periodFor(a.day, ctx.settings.payroll_start_day)).days.find((d) => d.date === a.day) : null; };
  return (
    <div className="stack">
      <div className="between"><h2>اعتراضات على الحضور {open.length > 0 && <span className="chip c-amber">{open.length} مستنية</span>}</h2>{done.length > 0 && <button className="btn sm" aria-expanded={old} onClick={() => setOld(!old)}>{old ? 'اخفي القديمة' : `القديمة (${done.length})`}</button>}</div>
      <div className="grid3" style={{ gridTemplateColumns: 'repeat(auto-fill, minmax(340px, 1fr))', alignItems: 'start' }}>{[...open, ...(old ? done : [])].map((a) => <div className="card" key={a.id} style={{ padding: 6 }}><AppealCard a={a} ctx={ctx} day={dayOf(a)} reload={reload} /></div>)}</div>
    </div>
  );
}

export default function Requests({ me, ctx, reload }) {
  const [status, setStatus] = useState('pending'); const [type, setType] = useState(''); const [emp, setEmp] = useState('');
  const list = ctx.requests.filter((r) => (!status || r.status === status) && (!type || r.type === type) && (!emp || r.employee_id === emp));
  const counts = ctx.requests.reduce((a, r) => ({ ...a, [r.status]: (a[r.status] || 0) + 1 }), {});
  return (
    <div className="page">
      <div className="between"><h1>الطلبات</h1><a className="btn primary" href="#/hr/request">+ طلب</a></div>
      <Appeals ctx={ctx} reload={reload} />
      <div className="pills">
        {[['pending', 'مستنية'], ['approved', 'اتوافق'], ['rejected', 'اترفض'], ['cancelled', 'اتلغت'], ['', 'الكل']].map(([k, l]) => (
          <button key={k} className={`pill ${status === k ? 'on' : ''}`} onClick={() => setStatus(k)}>{l}{k && counts[k] ? ` (${counts[k]})` : ''}</button>
        ))}
      </div>
      <div className="grid2" style={{ maxWidth: 560 }}>
        <select className="in" value={type} onChange={(e) => setType(e.target.value)}><option value="">كل الأنواع</option>{Object.entries(REQUEST_LABELS).map(([k, l]) => <option key={k} value={k}>{l}</option>)}</select>
        <select className="in" value={emp} onChange={(e) => setEmp(e.target.value)}><option value="">كل الموظفين</option>{ctx.employees.map((e) => <option key={e.id} value={e.id}>{e.full_name}</option>)}</select>
      </div>
      <div className="grid3" style={{ gridTemplateColumns: 'repeat(auto-fill, minmax(340px, 1fr))', alignItems: 'start' }}>
        {list.map((r) => <div className="card" key={r.id} style={{ padding: 6 }}><RequestCard r={r} ctx={ctx} me={me} reload={reload} /></div>)}
      </div>
      {list.length === 0 && <div className="card"><div className="empty">مفيش طلبات هنا</div></div>}
    </div>
  );
}
