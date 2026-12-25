import React, { useState } from 'react';
import { KINDS, ServiceCard, ServiceForm } from '../components/ServiceBits.jsx';
import { Modal } from '../components/ui.jsx';

export default function Services({ ctx, me, reload }) {
  const [status, setStatus] = useState('pending'); const [kind, setKind] = useState(''); const [add, setAdd] = useState(false);
  const all = ctx.services || []; const n = (k) => all.filter((s) => s.status === k).length;
  const list = all.filter((s) => (!status || s.status === status) && (!kind || s.kind === kind));
  return (
    <div className="page">
      <div className="between"><h1>السلف والمصروفات والشهادات</h1><button className="btn primary" onClick={() => setAdd(true)}>+ طلب باسم موظف</button></div>
      <div className="muted">الموظف بيطلب من «خدماتي». لما توافق: السلفة بتتسجل بأقساطها، والمصروفات بتنزل مع المرتب من غير ضرايب (أو كاش).</div>
      <div className="between" style={{ flexWrap: 'wrap', gap: 8 }}>
        <div className="pills">{[['pending', 'مستنية'], ['approved', 'اتوافق'], ['rejected', 'اترفض'], ['', 'الكل']].map(([k, l]) => <button key={k} className={`pill ${status === k ? 'on' : ''}`} onClick={() => setStatus(k)}>{l}{k && n(k) ? ` (${n(k)})` : ''}</button>)}</div>
        <select className="in" style={{ width: 180 }} aria-label="النوع" value={kind} onChange={(e) => setKind(e.target.value)}><option value="">كل الأنواع</option>{Object.entries(KINDS).map(([k, l]) => <option key={k} value={k}>{l}</option>)}</select>
      </div>
      <div className="grid3" style={{ gridTemplateColumns: 'repeat(auto-fill, minmax(min(100%, 340px), 1fr))', alignItems: 'start' }}>{list.map((s) => <div className="card" key={s.id} style={{ padding: 6 }}><ServiceCard s={s} ctx={ctx} reload={reload} /></div>)}</div>
      {!list.length && <div className="card"><div className="empty">مفيش طلبات هنا</div></div>}
      {add && <Modal title="طلب باسم موظف" onClose={() => setAdd(false)}><ServiceForm ctx={ctx} uid={me.id} emps={ctx.employees.filter((e) => e.active)} onDone={() => { setAdd(false); reload(); }} /></Modal>}
    </div>
  );
}
