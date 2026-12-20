import React, { useState } from 'react';
import { REQUEST_LABELS } from '../lib/engine.js';
import RequestCard from '../components/Decide.jsx';

export default function Requests({ me, ctx, reload }) {
  const [status, setStatus] = useState('pending'); const [type, setType] = useState(''); const [emp, setEmp] = useState('');
  const list = ctx.requests.filter((r) => (!status || r.status === status) && (!type || r.type === type) && (!emp || r.employee_id === emp));
  const counts = ctx.requests.reduce((a, r) => ({ ...a, [r.status]: (a[r.status] || 0) + 1 }), {});
  return (
    <div className="page">
      <div className="between"><h1>الطلبات</h1><a className="btn primary" href="#/hr/request">+ طلب</a></div>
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
