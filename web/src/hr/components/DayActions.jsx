import React, { useState } from 'react';
import { kickPush } from '../../lib/app.js';
import { supabase, audit } from '../lib/supabase.js';
import { dayLabel, timeLabel } from '../lib/format.js';
import { Modal, toast, dayEffect } from './ui.jsx';

// يوم فيه حاجة على الموظف: غياب أو تأخير أو انصراف بدري أو بصمة ناقصة أو أي خصم
export const dayProblem = (d) => !!d && d.status !== 'future' && !d.exception && (d.deductDays > 0 || d.penaltyDays > 0 || d.permissionDays > 0 || d.status === 'absent'
  || (d.lateMin > 0 && !d.flags.includes('في السماح')) || d.earlyMin > 0 || d.flags.includes('بصمة ناقصة'));
const stop = (e) => e.stopPropagation();

// استثناء سريع قدام اليوم: السبب وخلاص، ومش هيتخصم حاجة
export function ExceptionButton({ d, emp, ctx, me, reload }) {
  const [open, setOpen] = useState(false); const [reason, setReason] = useState(''); const [busy, setBusy] = useState(false);
  if (!d.exception && !dayProblem(d)) return null;
  async function save() {
    if (!reason.trim()) return toast('اختار السبب أو اكتبه');
    setBusy(true);
    const row = { employee_id: emp.id, day: d.date, reason: reason.trim(), waive_deduction: true, waive_balance: true, created_by: me.id };
    const { error } = await supabase.from('hr_exceptions').upsert(row, { onConflict: 'employee_id,day' });
    setBusy(false);
    if (error) return toast(error.message);
    await audit(me.id, 'exception_set', row); toast('اتعمل استثناء، ومش هيتخصم'); setOpen(false); reload();
  }
  async function del() {
    if (!window.confirm('تشيل الاستثناء؟ اليوم هيتحسب بالقواعد العادية.')) return;
    const { error } = await supabase.from('hr_exceptions').delete().eq('id', d.exception.id);
    if (error) return toast(error.message);
    await audit(me.id, 'exception_delete', { id: d.exception.id, day: d.date }); toast('اتشال الاستثناء'); reload();
  }
  return (
    <span onClick={stop}>
      {d.exception ? <button className="btn sm" onClick={del}>شيل الاستثناء</button> : <button className="btn sm" onClick={() => setOpen(true)}>استثناء</button>}
      {open && (
        <Modal title={`استثناء · ${emp.full_name}`} onClose={() => setOpen(false)}>
          <div><b>{dayLabel(d.date)}</b> <span className="red">{dayEffect(d)}</span> <span className="muted">{d.flags.join('، ')}</span></div>
          <div className="pills">{(ctx.settings.exception_reasons || []).map((r) => <button key={r} className={`pill ${reason === r ? 'on' : ''}`} onClick={() => setReason(r)}>{r}</button>)}</div>
          <label className="f">أو اكتب السبب<input value={reason} onChange={(e) => setReason(e.target.value)} maxLength={200} /></label>
          <div className="muted small">اليوم ده مش هيتخصم من مرتبه ولا من رصيد إجازاته، والسبب بيظهر في الحضور والسجل.</div>
          <button className="btn primary" disabled={busy} onClick={save}>{busy ? 'بيحفظ…' : 'ماتخصمش اليوم ده'}</button>
        </Modal>
      )}
    </span>
  );
}

// ---------- الموظف: اعتراض على يوم ----------
export function AppealButton({ d, ctx, emp, reload }) {
  const [open, setOpen] = useState(false); const [reason, setReason] = useState(''); const [tin, setTin] = useState(''); const [tout, setTout] = useState(''); const [busy, setBusy] = useState(false);
  const mine = (ctx.appeals || []).filter((a) => a.employee_id === emp.id && a.day === d.date).sort((a, b) => (a.created_at < b.created_at ? 1 : -1))[0];
  if (mine?.status === 'pending') return <span className="chip c-amber">اعتراضك مستني الرد</span>;
  const chip = mine && <span className={`chip ${mine.status === 'approved' ? 'c-green' : 'c-red'}`} title={mine.decision_note || ''}>{mine.status === 'approved' ? 'اتقبل اعتراضك' : 'اترفض اعتراضك'}</span>;
  if (!dayProblem(d) || (new Date(ctx.today) - new Date(d.date)) / 86400000 > 62) return chip || null;
  const missing = d.flags.includes('بصمة ناقصة') || d.status === 'absent';
  async function send() {
    if (reason.trim().length < 2) return toast('اكتب السبب');
    setBusy(true);
    const { error } = await supabase.rpc('hr_appeal_add', { p_day: d.date, p_reason: reason.trim(), p_in: tin || null, p_out: tout || null });
    setBusy(false);
    if (error) return toast(error.message);
    toast('وصل لشؤون الموظفين'); kickPush(true); setOpen(false); reload();
  }
  return (
    <span onClick={stop} style={{ display: 'inline-flex', gap: 6, flexWrap: 'wrap' }}>
      {chip}<button className="btn sm" onClick={() => setOpen(true)}>اعترض</button>
      {open && (
        <Modal title={`اعتراض على ${dayLabel(d.date)}`} onClose={() => setOpen(false)}>
          <div><span className="red">{dayEffect(d)}</span> <span className="muted">{d.flags.join('، ')}</span></div>
          {mine?.decision_note && <div className="muted small">الرد اللي فات: «{mine.decision_note}»</div>}
          <label className="f">السبب<textarea rows={3} value={reason} onChange={(e) => setReason(e.target.value)} maxLength={500} placeholder="مثلاً: نسيت أبصم انصراف، وكنت موجود لحد 7" /></label>
          {missing && <div className="grid2">
            {d.in == null && <label className="f">جيت الساعة (لو نسيت تبصم)<input type="time" value={tin} onChange={(e) => setTin(e.target.value)} /></label>}
            {d.out == null && <label className="f">مشيت الساعة (لو نسيت تبصم)<input type="time" value={tout} onChange={(e) => setTout(e.target.value)} /></label>}
          </div>}
          <button className="btn primary" disabled={busy} onClick={send}>{busy ? 'بيبعت…' : 'ابعت الاعتراض'}</button>
        </Modal>
      )}
    </span>
  );
}

// ---------- الـ HR: الرد على الاعتراضات ----------
export function AppealCard({ a, ctx, day, reload }) {
  const emp = ctx.employees.find((e) => e.id === a.employee_id);
  const [note, setNote] = useState(''); const [tin, setTin] = useState(a.time_in?.slice(0, 5) || ''); const [tout, setTout] = useState(a.time_out?.slice(0, 5) || ''); const [busy, setBusy] = useState(false);
  if (!emp) return null;
  async function decide(action) {
    setBusy(true);
    const { error } = await supabase.rpc('hr_appeal_decide', { p_id: a.id, p_action: action, p_note: note || null, p_in: action === 'punch' ? tin || null : null, p_out: action === 'punch' ? tout || null : null });
    setBusy(false);
    if (error) return toast(error.message);
    toast(action === 'reject' ? 'اترفض' : action === 'punch' ? 'اتضافت البصمة' : 'اتعمل استثناء'); kickPush(true); reload();
  }
  return (
    <div className="stack" style={{ border: '1px solid #E7EAE6', borderRadius: 12, padding: 12, gap: 8 }}>
      <div className="between"><a className="bold" href={`#/hr/employee/${emp.id}`}>{emp.full_name}</a>{a.status !== 'pending' && <span className={`chip ${a.status === 'approved' ? 'c-green' : 'c-red'}`}>{a.status === 'approved' ? (a.action === 'punch' ? 'اتضافت البصمة' : 'استثناء') : 'اترفض'}</span>}</div>
      <div>اعتراض على <b>{dayLabel(a.day)}</b>{day ? <span className="muted"> · {timeLabel(day.in)} – {timeLabel(day.out)} · <span className="red">{dayEffect(day) || 'مفيش خصم'}</span></span> : null}</div>
      <div className="muted">«{a.reason}»</div>
      {a.status !== 'pending' ? <div className="small muted">{a.decided_by_name}{a.decision_note ? ` · «${a.decision_note}»` : ''}</div> : <>
        <div className="grid2">
          <label className="f">حضور<input type="time" value={tin} onChange={(e) => setTin(e.target.value)} /></label>
          <label className="f">انصراف<input type="time" value={tout} onChange={(e) => setTout(e.target.value)} /></label>
        </div>
        <input className="in" placeholder="ملاحظة للموظف (اختياري)" value={note} onChange={(e) => setNote(e.target.value)} />
        <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
          <button className="btn primary sm" disabled={busy} onClick={() => decide('exception')}>وافق وماتخصمش</button>
          <button className="btn sm" disabled={busy || (!tin && !tout)} onClick={() => decide('punch')}>ضيف البصمة دي</button>
          <button className="btn danger sm" disabled={busy} onClick={() => decide('reject')}>ارفض</button>
        </div>
      </>}
    </div>
  );
}
