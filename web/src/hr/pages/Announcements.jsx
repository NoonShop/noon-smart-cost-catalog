import React, { useState } from 'react';
import { kickPush } from '../../lib/app.js';
import { supabase } from '../lib/supabase.js';
import { teamName } from '../lib/data.js';
import { dayLabel } from '../lib/format.js';
import { toast } from '../components/ui.jsx';

function Item({ a, ctx, reload }) {
  const [open, setOpen] = useState(false);
  const target = ctx.employees.filter((e) => e.active && (!a.team_id || e.team_id === a.team_id) && (e.profile_id == null || e.profile_id !== a.created_by));
  const reads = new Set((ctx.announcementReads || []).filter((r) => r.announcement_id === a.id).map((r) => r.employee_id));
  const yes = target.filter((e) => reads.has(e.id)); const no = target.filter((e) => !reads.has(e.id));
  async function patch(q, msg) { const { error } = await q; if (error) return toast(error.message); toast(msg); reload(); }
  return (
    <div className="card" style={a.active ? undefined : { opacity: 0.65 }}>
      <div className="between"><h3>{a.title}</h3><span className="muted small">{dayLabel(a.created_at.slice(0, 10))} · {a.team_id ? `فريق ${teamName(ctx, a.team_id)}` : 'كل الموظفين'}</span></div>
      {a.body && <div style={{ whiteSpace: 'pre-wrap' }}>{a.body}</div>}
      <div className="between" style={{ flexWrap: 'wrap', gap: 8 }}>
        <button className={`chip ${no.length ? 'c-amber' : 'c-green'}`} style={{ border: 0, cursor: 'pointer' }} aria-expanded={open} onClick={() => setOpen(!open)}>قراه {yes.length} من {target.length}</button>
        <span style={{ display: 'flex', gap: 6 }}>
          <button className="btn sm" onClick={() => patch(supabase.from('hr_announcements').update({ active: !a.active }).eq('id', a.id), a.active ? 'اتشال من عند الموظفين' : 'رجع يظهر')}>{a.active ? 'أوقفه' : 'رجّعه'}</button>
          <button className="btn sm danger" onClick={() => window.confirm('تمسح الإعلان خالص؟') && patch(supabase.from('hr_announcements').delete().eq('id', a.id), 'اتمسح')}>امسح</button></span>
      </div>
      {open && <div className="small"><div className="green">قرا: {yes.map((e) => e.full_name).join('، ') || 'لسه محدش'}</div><div className="amber">لسه: {no.map((e) => `${e.full_name}${e.profile_id ? '' : ' (مالوش حساب)'}`).join('، ') || 'كله قرا'}</div></div>}
    </div>
  );
}

export default function Announcements({ ctx, reload }) {
  const [f, setF] = useState({ title: '', body: '', team_id: '' }); const [busy, setBusy] = useState(false);
  async function send() {
    if (f.title.trim().length < 2) return toast('اكتب عنوان الإعلان');
    setBusy(true);
    const { error } = await supabase.from('hr_announcements').insert({ title: f.title.trim(), body: f.body.trim(), team_id: f.team_id ? +f.team_id : null });
    setBusy(false);
    if (error) return toast(error.message);
    toast('اتبعت الإعلان'); kickPush(true); setF({ title: '', body: '', team_id: '' }); reload();
  }
  return (
    <div className="page">
      <h1>الإعلانات</h1>
      <div className="card">
        <h2>إعلان جديد</h2>
        <div className="grid2">
          <label className="f">العنوان<input value={f.title} maxLength={150} onChange={(e) => setF({ ...f, title: e.target.value })} /></label>
          <label className="f">لمين<select value={f.team_id} onChange={(e) => setF({ ...f, team_id: e.target.value })}><option value="">كل الموظفين</option>{(ctx.teams || []).filter((t) => t.active).map((t) => <option key={t.id} value={t.id}>فريق {t.name}</option>)}</select></label>
        </div>
        <label className="f">التفاصيل<textarea rows={4} maxLength={4000} value={f.body} onChange={(e) => setF({ ...f, body: e.target.value })} /></label>
        <button className="btn primary" style={{ alignSelf: 'flex-start' }} disabled={busy} onClick={send}>{busy ? 'بيبعت…' : 'ابعت الإعلان'}</button>
        <div className="muted small">بيوصلهم إشعار، ويفضل ظاهر في صفحة كل واحد لحد ما يدوس «قريته».</div>
      </div>
      {(ctx.announcements || []).map((a) => <Item key={a.id} a={a} ctx={ctx} reload={reload} />)}
      {!(ctx.announcements || []).length && <div className="card"><div className="empty">لسه مفيش إعلانات</div></div>}
    </div>
  );
}
