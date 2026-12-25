import React, { useState } from 'react';
import { kickPush } from '../../lib/app.js';
import { supabase } from '../lib/supabase.js';
import { dayLabel } from '../lib/format.js';
import { ServiceForm, ServiceStatus, serviceResult, serviceText, openFile } from '../components/ServiceBits.jsx';
import { toast } from '../components/ui.jsx';

function Complaint({ ctx, me, reload }) {
  const [kind, setKind] = useState('complaint'); const [body, setBody] = useState(''); const [anon, setAnon] = useState(false); const [busy, setBusy] = useState(false);
  const mine = (ctx.complaints || []).filter((c) => c.employee_id === me.id);
  async function send() {
    if (body.trim().length < 5) return toast('اكتب التفاصيل');
    setBusy(true); const { error } = await supabase.rpc('hr_complaint_add', { p_kind: kind, p_body: body, p_anonymous: anon }); setBusy(false);
    if (error) return toast(error.message);
    toast(anon ? 'وصلت من غير اسمك' : 'وصلت للإدارة'); kickPush(true); setBody(''); reload();
  }
  return (
    <div className="card">
      <h2>شكوى أو اقتراح</h2>
      <div className="pills">{[['complaint', 'شكوى'], ['suggestion', 'اقتراح']].map(([k, l]) => <button key={k} className={`pill ${kind === k ? 'on' : ''}`} onClick={() => setKind(k)}>{l}</button>)}</div>
      <label className="f">التفاصيل<textarea rows={4} maxLength={3000} value={body} onChange={(e) => setBody(e.target.value)} /></label>
      <label className="check"><input type="checkbox" checked={anon} onChange={(e) => setAnon(e.target.checked)} /> من غير اسمي</label>
      {anon && <div className="muted small">اسمك مش هيتسجل في أي مكان، فمش هيوصلك رد عليها.</div>}
      <button className="btn primary" style={{ alignSelf: 'flex-start' }} disabled={busy} onClick={send}>ابعت</button>
      {mine.map((c) => <div key={c.id} className="stack" style={{ gap: 4, borderTop: '1px solid #EEF0ED', paddingTop: 10 }}>
        <div className="between"><span className="muted small">{c.kind === 'complaint' ? 'شكوى' : 'اقتراح'} · {dayLabel(c.sent_on)}</span><span className={`chip ${c.reply ? 'c-green' : 'c-amber'}`}>{c.reply ? 'اتردّ عليها' : c.status === 'closed' ? 'اتقفلت' : 'مستنية الرد'}</span></div>
        <div style={{ whiteSpace: 'pre-wrap' }}>{c.body}</div>{c.reply && <div className="green">الرد: {c.reply}</div>}</div>)}
    </div>
  );
}

export default function MyServices({ ctx, me, reload }) {
  const mine = (ctx.services || []).filter((s) => s.employee_id === me.id);
  async function cancel(s) { const { error } = await supabase.rpc('hr_service_cancel', { p_id: s.id }); if (error) return toast(error.message); toast('اتلغى الطلب'); reload(); }
  return (
    <div className="page narrow me-page">
      <h1>خدماتي</h1>
      <div className="emp-body">
        <div className="emp-main">
          <div className="card"><h2>طلب جديد</h2><ServiceForm ctx={ctx} uid={me.profile_id} onDone={reload} /></div>
          <Complaint ctx={ctx} me={me} reload={reload} />
        </div>
        <div className="emp-side">
          <h3>طلباتي</h3>
          <div className="card flat list">
            {!mine.length && <div className="empty">لسه مفيش طلبات</div>}
            {mine.map((s) => <div key={s.id} className="item"><div className="stack" style={{ gap: 2 }}><div className="bold">{serviceText(s)}</div>
              <div className="muted small">{[s.kind !== 'other' && s.details, serviceResult(s), s.decision_note && `«${s.decision_note}»`].filter(Boolean).join(' · ')}</div>{s.file_path && <button className="btn sm" style={{ alignSelf: 'flex-start' }} onClick={() => openFile(s.file_path)}>المرفق</button>}</div>
              <div className="stack" style={{ alignItems: 'flex-end', gap: 6 }}><ServiceStatus s={s} />{s.status === 'pending' && <button className="btn sm" onClick={() => cancel(s)}>إلغاء</button>}</div></div>)}
          </div>
        </div>
      </div>
    </div>
  );
}
