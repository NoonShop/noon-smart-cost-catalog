import React, { useState } from 'react';
import { kickPush } from '../../lib/app.js';
import { supabase } from '../lib/supabase.js';
import { policyRead } from '../lib/info.js';
import { mergeRules } from '../lib/engine.js';
import { num, dayLabel } from '../lib/format.js';
import { Modal, toast } from '../components/ui.jsx';
import { esc, printHtml } from '../components/PayExtras.jsx';

// مسودة لايحة الحضور من القواعد الشغالة فعلاً في السيستم
function draftRules(ctx) {
  const r = mergeRules(ctx.settings.rules); const s = ctx.shifts[0];
  return [`مواعيد العمل حسب وردية كل موظف${s ? ` (الأساسية من ${s.start_time.slice(0, 5)} لـ ${s.end_time.slice(0, 5)}، والسماح ${s.grace_minutes} دقيقة)` : ''}.`,
    'الحضور والانصراف بيتسجلوا من جهاز البصمة.',
    `الأذونات: ${r.permission.hours_per_month} ساعات في الشهر، والمرة الواحدة ${num(r.permission.max_minutes / 60)} ساعة بالكتير، وبتتحسب بالساعة الكاملة.`,
    `الغياب: ${r.absence.allowance_per_month} يوم في الشهر من الرصيد. اللي بعدهم خصم ${num(r.absence.beyond_deduct_days)} يوم وجزاء ${num(r.absence.beyond_penalty_days)} يوم.`,
    'أي إجازة أو إذن بيتقدم من التطبيق قبلها، والموافقة من شؤون الموظفين.',
    `شهر المرتب من يوم ${ctx.settings.payroll_start_day} لحد يوم ${ctx.settings.payroll_start_day > 1 ? ctx.settings.payroll_start_day - 1 : 'آخر الشهر'}.`].map((x, i) => `${i + 1}. ${x}`).join('\n');
}

function Editor({ p, ctx, onClose, reload }) {
  const [f, setF] = useState({ title: p.title || '', body: p.body || '' }); const [again, setAgain] = useState(true);
  async function save() {
    if (f.title.trim().length < 2 || f.body.trim().length < 2) return toast('اكتب العنوان والنص');
    const row = { title: f.title.trim(), body: f.body.trim() };
    const { error } = p.id ? await supabase.from('hr_policies').update({ ...row, updated_at: new Date().toISOString(), ...(again ? { version: p.version + 1 } : {}) }).eq('id', p.id) : await supabase.from('hr_policies').insert(row);
    if (error) return toast(error.message); toast('اتحفظت'); kickPush(true); onClose(); reload();
  }
  return (
    <Modal title={p.id ? 'تعديل اللايحة' : 'لايحة جديدة'} onClose={onClose}>
      <label className="f">العنوان<input maxLength={150} value={f.title} onChange={(e) => setF({ ...f, title: e.target.value })} /></label>
      <label className="f">النص<textarea rows={14} maxLength={20000} value={f.body} onChange={(e) => setF({ ...f, body: e.target.value })} /></label>
      {!p.id && !f.body && <button className="btn sm" style={{ alignSelf: 'flex-start' }} onClick={() => setF({ title: f.title || 'لايحة الحضور والانصراف', body: draftRules(ctx) })}>ابدأ من قواعد الحضور اللي في السيستم</button>}
      {p.id && <label className="check"><input type="checkbox" checked={again} onChange={(e) => setAgain(e.target.checked)} /> خلّي الكل يقراها ويوافق من جديد</label>}
      <button className="btn primary" onClick={save}>{p.id ? 'احفظ' : 'انشرها'}</button>
    </Modal>
  );
}

export default function Policies({ ctx, reload }) {
  const [edit, setEdit] = useState(null); const [open, setOpen] = useState(null); const act = ctx.employees.filter((e) => e.active);
  async function toggle(p) { const { error } = await supabase.from('hr_policies').update({ active: !p.active }).eq('id', p.id); if (error) return toast(error.message); reload(); }
  async function del(p) { if (!window.confirm(`تمسح «${p.title}» وسجل اللي قروها؟`)) return; const { error } = await supabase.from('hr_policies').delete().eq('id', p.id); if (error) return toast(error.message); reload(); }
  return (
    <div className="page">
      <div className="between"><h1>لوايح الشركة</h1><button className="btn primary" onClick={() => setEdit({})}>+ لايحة</button></div>
      <div className="muted">كل موظف بيوصله إشعار، بيقراها ويدوس «قريت وموافق»، وبيتسجل اليوم.</div>
      {(ctx.policies || []).map((p) => {
        const yes = act.filter((e) => policyRead(ctx, p, e.id)); const no = act.filter((e) => !policyRead(ctx, p, e.id));
        return (
          <div className="card" key={p.id} style={p.active ? undefined : { opacity: .65 }}>
            <div className="between"><h2>{p.title}</h2><span className="muted small">نسخة {p.version} · {dayLabel(p.updated_at.slice(0, 10), false)}</span></div>
            <div style={{ whiteSpace: 'pre-wrap', maxHeight: open === p.id ? 'none' : 96, overflow: 'hidden', lineHeight: 1.8 }}>{p.body}</div>
            <div className="between" style={{ flexWrap: 'wrap', gap: 8 }}>
              <button className={`chip ${no.length ? 'c-amber' : 'c-green'}`} style={{ border: 0, cursor: 'pointer' }} aria-expanded={open === p.id} onClick={() => setOpen(open === p.id ? null : p.id)}>وافق عليها {yes.length} من {act.length}</button>
              <span style={{ display: 'flex', gap: 6, flexWrap: 'wrap' }}><button className="btn sm" onClick={() => setEdit(p)}>تعديل</button><button className="btn sm" onClick={() => printHtml(p.title, `<div class="head"><b>${esc(ctx.settings.company_name)}</b><span>${esc(p.title)}</span></div><div style="white-space:pre-wrap">${esc(p.body)}</div>`)}>اطبع</button><button className="btn sm" onClick={() => toggle(p)}>{p.active ? 'أوقفها' : 'رجّعها'}</button><button className="btn sm danger" onClick={() => del(p)}>امسح</button></span></div>
            {open === p.id && <div className="small"><div className="green">وافق: {yes.map((e) => e.full_name).join('، ') || 'لسه محدش'}</div><div className="amber">لسه: {no.map((e) => e.full_name).join('، ') || 'كله وافق'}</div></div>}
          </div>);
      })}
      {!(ctx.policies || []).length && <div className="card"><div className="empty">لسه مفيش لوايح</div></div>}
      {edit && <Editor p={edit} ctx={ctx} onClose={() => setEdit(null)} reload={reload} />}
    </div>
  );
}
