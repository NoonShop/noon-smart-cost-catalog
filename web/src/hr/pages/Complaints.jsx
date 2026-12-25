import React, { useState } from 'react';
import { kickPush } from '../../lib/app.js';
import { supabase } from '../lib/supabase.js';
import { dayLabel } from '../lib/format.js';
import { toast } from '../components/ui.jsx';

function Item({ c, ctx, reload }) {
  const [reply, setReply] = useState(''); const e = ctx.employees.find((x) => x.id === c.employee_id);
  async function save(close) {
    const { error } = await supabase.rpc('hr_complaint_reply', { p_id: c.id, p_reply: reply || null, p_close: close });
    if (error) return toast(error.message); toast('اتحفظ'); kickPush(true); setReply(''); reload();
  }
  async function del() { if (!window.confirm('تمسحها خالص؟')) return; const { error } = await supabase.from('hr_complaints').delete().eq('id', c.id); if (error) return toast(error.message); reload(); }
  return (
    <div className="card">
      <div className="between"><span><span className={`chip ${c.kind === 'complaint' ? 'c-red' : 'c-blue'}`}>{c.kind === 'complaint' ? 'شكوى' : 'اقتراح'}</span> {e ? <a className="bold" href={`#/hr/employee/${e.id}`}>{e.full_name}</a> : <b>من غير اسم</b>}</span><span className="muted small">{dayLabel(c.sent_on)}</span></div>
      <div style={{ whiteSpace: 'pre-wrap' }}>{c.body}</div>
      {c.reply && <div className="green">الرد: {c.reply}</div>}
      {c.status === 'open' ? <>
        <label className="f">{e ? 'الرد (بيوصله)' : 'ملاحظة ليكم (صاحبها مش معروف، فمفيش رد بيوصل)'}<textarea rows={2} maxLength={2000} value={reply} onChange={(x) => setReply(x.target.value)} /></label>
        <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}><button className="btn primary sm" onClick={() => save(true)}>{reply.trim() ? 'ابعت واقفلها' : 'اقفلها'}</button>{reply.trim() && <button className="btn sm" onClick={() => save(false)}>احفظ وسيبها مفتوحة</button>}</div>
      </> : <div style={{ display: 'flex', gap: 8 }}><button className="btn sm" onClick={() => save(false)}>افتحها تاني</button><button className="btn sm danger" onClick={del}>امسح</button></div>}
    </div>
  );
}
export default function Complaints({ ctx, reload }) {
  const [st, setSt] = useState('open'); const all = ctx.complaints || []; const list = all.filter((c) => c.status === st);
  return (
    <div className="page">
      <h1>الشكاوى والاقتراحات</h1>
      <div className="pills">{[['open', 'مفتوحة'], ['closed', 'اتقفلت']].map(([k, l]) => <button key={k} className={`pill ${st === k ? 'on' : ''}`} onClick={() => setSt(k)}>{l} ({all.filter((c) => c.status === k).length})</button>)}</div>
      {list.map((c) => <Item key={c.id} c={c} ctx={ctx} reload={reload} />)}
      {!list.length && <div className="card"><div className="empty">مفيش حاجة هنا</div></div>}
    </div>
  );
}
