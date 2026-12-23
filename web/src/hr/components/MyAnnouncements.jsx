import React, { useState } from 'react';
import { supabase } from '../lib/supabase.js';
import { dayLabel } from '../lib/format.js';
import { toast } from './ui.jsx';

// صفحتي: الإعلانات اللي لسه ماقراهاش فوق، والقديمة ورا زرار
export default function MyAnnouncements({ ctx, emp, reload }) {
  const [old, setOld] = useState(false); const [busy, setBusy] = useState(false);
  const read = new Set((ctx.announcementReads || []).filter((r) => r.employee_id === emp.id).map((r) => r.announcement_id));
  const mine = (ctx.announcements || []).filter((a) => a.active && (!a.team_id || a.team_id === emp.team_id));
  const fresh = mine.filter((a) => !read.has(a.id)); const seen = mine.filter((a) => read.has(a.id)).slice(0, 5);
  if (!mine.length) return null;
  async function mark(a) {
    setBusy(true); const { error } = await supabase.rpc('hr_announcement_read', { p_id: a.id }); setBusy(false);
    if (error) return toast(error.message); reload();
  }
  const Body = ({ a }) => <><div className="between"><b>{a.title}</b><span className="muted small">{dayLabel(a.created_at.slice(0, 10), false)}</span></div>{a.body && <div style={{ whiteSpace: 'pre-wrap' }}>{a.body}</div>}</>;
  return (
    <div className="stack" style={{ gap: 12 }}>
      {fresh.map((a) => <div key={a.id} className="card" style={{ borderInlineStart: '4px solid #E8B931' }}><div className="muted small">📢 إعلان من الإدارة</div><Body a={a} /><button className="btn primary sm" style={{ alignSelf: 'flex-start' }} disabled={busy} onClick={() => mark(a)}>قريته</button></div>)}
      {seen.length > 0 && <button className="btn sm" style={{ alignSelf: 'flex-start' }} aria-expanded={old} onClick={() => setOld(!old)}>{old ? 'اقفل الإعلانات القديمة' : `الإعلانات القديمة (${seen.length})`}</button>}
      {old && seen.map((a) => <div key={a.id} className="card"><Body a={a} /></div>)}
    </div>
  );
}
