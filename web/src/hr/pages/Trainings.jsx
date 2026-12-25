import React, { useState } from 'react';
import { kickPush } from '../../lib/app.js';
import { supabase } from '../lib/supabase.js';
import { dayLabel, money } from '../lib/format.js';
import { Modal, toast } from '../components/ui.jsx';

export const TRAINING_STATUS = { planned: ['جاي', 'c-amber'], done: ['خلّصه', 'c-green'], missed: ['ماحضرش', 'c-red'] };
function Add({ ctx, onClose, reload }) {
  const [f, setF] = useState({ title: '', provider: '', start_on: ctx.today, end_on: '', cost: '', note: '' }); const [ids, setIds] = useState([]); const set = (k) => (e) => setF({ ...f, [k]: e.target.value });
  const act = ctx.employees.filter((e) => e.active);
  async function save() {
    if (f.title.trim().length < 2) return toast('اكتب اسم التدريب'); if (!ids.length) return toast('اختار مين هيحضر');
    const row = { title: f.title.trim(), provider: f.provider.trim() || null, start_on: f.start_on, end_on: f.end_on || null, cost: f.cost === '' ? null : +f.cost, note: f.note.trim() || null, status: (f.end_on || f.start_on) < ctx.today ? 'done' : 'planned' };
    const { error } = await supabase.from('hr_trainings').insert(ids.map((employee_id) => ({ ...row, employee_id }))); if (error) return toast(/check/.test(error.message) ? 'التواريخ مش مظبوطة' : error.message);
    toast('اتسجل التدريب'); kickPush(true); onClose(); reload();
  }
  return (
    <Modal title="تدريب جديد" onClose={onClose}>
      <div className="grid2"><label className="f">التدريب<input value={f.title} onChange={set('title')} /></label><label className="f">مين بيقدمه<input value={f.provider} onChange={set('provider')} /></label>
        <label className="f">من يوم<input type="date" value={f.start_on} onChange={set('start_on')} /></label><label className="f">آخر يوم (لو كذا يوم)<input type="date" min={f.start_on} value={f.end_on} onChange={set('end_on')} /></label>
        <label className="f">تكلفة الفرد (اختياري)<input type="number" min="0" value={f.cost} onChange={set('cost')} /></label><label className="f">ملاحظة<input value={f.note} onChange={set('note')} /></label></div>
      <div className="between"><b>مين هيحضر ({ids.length})</b><button className="btn sm" onClick={() => setIds(ids.length === act.length ? [] : act.map((e) => e.id))}>{ids.length === act.length ? 'شيل الكل' : 'الكل'}</button></div>
      <div className="pills">{act.map((e) => <button key={e.id} type="button" className={`pill ${ids.includes(e.id) ? 'on' : ''}`} aria-pressed={ids.includes(e.id)} onClick={() => setIds(ids.includes(e.id) ? ids.filter((x) => x !== e.id) : [...ids, e.id])}>{e.full_name}</button>)}</div>
      <button className="btn primary" onClick={save}>سجّل التدريب</button>
    </Modal>
  );
}
export default function Trainings({ ctx, reload }) {
  const [add, setAdd] = useState(false); const g = {};
  for (const t of ctx.trainings || []) { const e = ctx.employees.find((x) => x.id === t.employee_id); if (e) (g[`${t.start_on}|${t.title}`] ||= []).push({ t, e }); }
  async function run(q) { const { error } = await q; if (error) return toast(error.message); reload(); }
  const groups = Object.values(g).sort((a, b) => (a[0].t.start_on < b[0].t.start_on ? 1 : -1));
  return (
    <div className="page">
      <div className="between"><h1>التدريب</h1><button className="btn primary" onClick={() => setAdd(true)}>+ تدريب</button></div>
      {groups.map((l) => { const t = l[0].t; const cost = l.reduce((s, x) => s + (+x.t.cost || 0), 0); return (
        <div className="card" key={t.start_on + t.title}>
          <div className="between"><h2>{t.title}</h2><span className="muted small">{dayLabel(t.start_on)}{t.end_on && t.end_on !== t.start_on ? ` – ${dayLabel(t.end_on)}` : ''}{t.provider ? ` · ${t.provider}` : ''}{cost ? ` · ${money(cost)} ج.م` : ''}</span></div>
          {l.map(({ t: x, e }) => <div key={x.id} className="between"><a href={`#/hr/employee/${e.id}`}>{e.full_name}</a><span style={{ display: 'flex', gap: 6, alignItems: 'center' }}>{x.status === 'planned' && x.start_on > ctx.today ? <span className="chip c-amber">جاي</span>
            : <select className="in" style={{ width: 120, height: 36 }} aria-label={`حالة ${e.full_name}`} value={x.status} onChange={(v) => run(supabase.from('hr_trainings').update({ status: v.target.value }).eq('id', x.id))}>{Object.entries(TRAINING_STATUS).map(([k, [n]]) => <option key={k} value={k}>{n}</option>)}</select>}
            <button className="btn sm danger" aria-label={`شيل ${e.full_name}`} onClick={() => window.confirm(`تشيل ${e.full_name} من التدريب؟`) && run(supabase.from('hr_trainings').delete().eq('id', x.id))}>✕</button></span></div>)}
        </div>); })}
      {!groups.length && <div className="card"><div className="empty">لسه مفيش تدريبات</div></div>}
      {add && <Add ctx={ctx} onClose={() => setAdd(false)} reload={reload} />}
    </div>
  );
}
