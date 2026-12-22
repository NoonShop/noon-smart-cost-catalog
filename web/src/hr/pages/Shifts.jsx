import React, { useState } from 'react';
import { supabase, audit } from '../lib/supabase.js';
import { Modal, toast } from '../components/ui.jsx';
import { dayLabel, timeLabel, WEEKDAYS } from '../lib/format.js';
import { scheduleOf, setSchedule } from '../lib/data.js';
import { toMin } from '../lib/engine.js';
import { DaysPicker } from './Employees.jsx';

function ShiftForm({ s, me, onClose, reload }) {
  const [f, setF] = useState({ name: '', start_time: '09:00', end_time: '17:00', grace_minutes: 15, work_days: [0, 1, 2, 3, 4, 6], ...s });
  async function save() {
    if (!f.name) return toast('اكتب اسم الوردية');
    const row = { name: f.name, start_time: f.start_time.slice(0, 5), end_time: f.end_time.slice(0, 5), grace_minutes: +f.grace_minutes, work_days: f.work_days, ...('past_midnight' in f ? { past_midnight: !!f.past_midnight } : {}) };
    const { error } = s?.id ? await supabase.from('hr_shifts').update(row).eq('id', s.id) : await supabase.from('hr_shifts').insert(row);
    if (error) return toast(error.message);
    await audit(me.id, 'shift_save', row); toast('اتحفظت'); await reload(); onClose();
  }
  return (
    <Modal title={s?.id ? 'تعديل وردية' : 'وردية جديدة'} onClose={onClose}>
      <label className="f">الاسم<input value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} placeholder="صباحي / مسائي / نص يوم" /></label>
      <div className="grid3">
        <label className="f">بتبدأ<input type="time" value={f.start_time.slice(0, 5)} onChange={(e) => setF({ ...f, start_time: e.target.value })} /></label>
        <label className="f">بتخلص<input type="time" value={f.end_time.slice(0, 5)} onChange={(e) => setF({ ...f, end_time: e.target.value })} /></label>
        <label className="f">السماح (دقيقة)<input type="number" value={f.grace_minutes} onChange={(e) => setF({ ...f, grace_minutes: e.target.value })} /></label>
      </div>
      <span className="muted small">أيام الشغل ({f.work_days.length} يوم في الأسبوع)</span>
      <DaysPicker value={f.work_days} onChange={(v) => setF({ ...f, work_days: v })} />
      {f.end_time <= f.start_time ? <div className="muted small">الوردية دي بتخلص تاني يوم، والانصراف بعد نص الليل بيتحسب عليها لوحده.</div>
        : <label className="check"><input type="checkbox" checked={!!f.past_midnight} onChange={(e) => setF({ ...f, past_midnight: e.target.checked })} /> ممكن يتأخروا لبعد نص الليل (البصمة لحد الساعة اللي في القواعد = انصراف اليوم اللي قبله)</label>}
      {s?.id && <div className="amber small">تعديل المواعيد هنا بيأثر على الأيام اللي فاتت كمان. لو المواعيد اتغيرت من يوم معين، اعمل وردية جديدة وانقل الموظفين عليها من اليوم ده.</div>}
      <button className="btn primary" onClick={save}>احفظ</button>
    </Modal>
  );
}

function Assign({ s, ctx, me, onClose, reload }) {
  const [sel, setSel] = useState(ctx.employees.filter((e) => e.shift_id === s.id).map((e) => e.id));
  const [from, setFrom] = useState(ctx.today);
  async function save() {
    const add = sel.filter((id) => { const e = ctx.employees.find((x) => x.id === id); return e.shift_id !== s.id || e.custom_start || e.custom_end || e.custom_grace != null || e.custom_work_days; }); const remove = ctx.employees.filter((e) => e.shift_id === s.id && !sel.includes(e.id)).map((e) => e.id);
    if (add.length) { const { error } = await setSchedule(add, from, null, { shift_id: s.id }); if (error) return toast(error.message); }
    if (remove.length) { const { error } = await setSchedule(remove, from, null, {}); if (error) return toast(error.message); }
    await audit(me.id, 'shift_assign', { shift: s.id, add, remove }); toast('اتطبقت'); await reload(); onClose();
  }
  return (
    <Modal title={`موظفين وردية ${s.name}`} onClose={onClose}>
      <div className="muted small">اللي هتعلّم عليه هياخد مواعيد الوردية دي، وأي مواعيد خاصة ليه هتتشال.</div>
      <div className="stack" style={{ maxHeight: 360, overflowY: 'auto' }}>
        {ctx.employees.filter((e) => e.active).map((e) => (
          <label key={e.id} className="check"><input type="checkbox" checked={sel.includes(e.id)} onChange={() => setSel(sel.includes(e.id) ? sel.filter((x) => x !== e.id) : [...sel, e.id])} />{e.full_name}<span className="muted small">{e.department || ''}</span></label>
        ))}
      </div>
      <label className="f" style={{ maxWidth: 220 }}>التغيير من يوم<input type="date" value={from} onChange={(e) => setFrom(e.target.value)} /></label>
      <div className="muted small">الأيام اللي قبله بتفضل بمواعيدهم القديمة.</div>
      <button className="btn primary" disabled={!from} onClick={save}>احفظ ({sel.length})</button>
    </Modal>
  );
}

// مواعيد بتاريخ لموظف أو للكل: المؤقت (ورديات متغيرة) والقديم
export function DatedSchedules({ ctx, me, reload, emp = null }) {
  const list = (ctx.assignments || []).filter((a) => (emp ? a.employee_id === emp.id : !a.is_history && a.to_date >= ctx.today))
    .sort((a, b) => (emp ? (a.from_date < b.from_date ? 1 : -1) : (a.from_date > b.from_date ? 1 : -1)));
  async function del(a) {
    if (a.is_history && !confirm('دي مواعيده القديمة. لو مسحتها، الأيام دي هتتحسب بمواعيده الحالية. أكيد؟')) return;
    const { error } = await supabase.from('hr_shift_assignments').delete().eq('id', a.id);
    if (error) return toast(error.message); await audit(me.id, 'schedule_delete', { employee_id: a.employee_id }); reload();
  }
  if (!list.length) return emp ? <div className="muted">مواعيده ماتغيرتش قبل كده.</div> : null;
  return (
    <div className="stack">
      {list.map((a) => {
        const e = emp || ctx.employees.find((x) => x.id === a.employee_id); if (!e) return null;
        const sch = scheduleOf(ctx, e, a.from_date);
        const own = a.custom_start || a.custom_end;
        return (
          <div key={a.id} className="between"><span>{!emp && <b>{e.full_name} · </b>}{a.is_history && a.from_date < '2001' ? `لحد ${dayLabel(a.to_date)}` : `من ${dayLabel(a.from_date)} لـ ${dayLabel(a.to_date)}`}{' · '}
            {!own && a.shift_id ? ctx.shifts.find((s) => s.id === a.shift_id)?.name : a.custom_start ? `${a.custom_start.slice(0, 5)} – ${(a.custom_end || '').slice(0, 5)}` : `${timeLabel(sch.start)} – ${timeLabel(sch.end)}`}
            {a.is_history && <span className="chip c-gray" style={{ marginInlineStart: 6 }}>قديمة</span>}{a.from_date <= ctx.today && a.to_date >= ctx.today && <span className="chip c-green" style={{ marginInlineStart: 6 }}>دلوقتي</span>}</span>
            <button className="btn sm danger" onClick={() => del(a)}>شيل</button></div>
        );
      })}
    </div>
  );
}

export default function Shifts({ me, ctx, reload }) {
  const [edit, setEdit] = useState(null); const [assign, setAssign] = useState(null);
  async function del(s) {
    if (!confirm(`تمسح وردية ${s.name}؟`)) return;
    const { error } = await supabase.from('hr_shifts').delete().eq('id', s.id);
    if (error) return toast(error.message); await audit(me.id, 'shift_delete', s); reload();
  }
  return (
    <div className="page">
      <div className="between"><h1>الورديات</h1><button className="btn primary" onClick={() => setEdit({})}>+ وردية جديدة</button></div>
      <div className="muted">اعمل الوردية مرة، وطبّقها على كذا موظف مرة واحدة. ولو موظف ليه مواعيد مختلفة، عدّلها من بياناته هو بس. للورديات المتغيرة: من <a href="#/hr/employees">الموظفين</a> علّم على الأسماء ودوس «حدد مواعيد».</div>
      <div className="grid3" style={{ gridTemplateColumns: 'repeat(auto-fill, minmax(300px, 1fr))' }}>
        {ctx.shifts.map((s) => {
          const n = ctx.employees.filter((e) => e.active && e.shift_id === s.id).length;
          const len = toMin(s.end_time) - toMin(s.start_time);
          const hrs = ((len <= 0 ? len + 1440 : len) / 60).toFixed(1).replace('.0', '');
          return (
            <div className="card" key={s.id}>
              <div className="between"><h2>{s.name}</h2><span className="chip c-green">{n} موظف</span></div>
              <div>{timeLabel(toMin(s.start_time))} لـ {timeLabel(toMin(s.end_time))} · {hrs} ساعة · سماح {s.grace_minutes} دقيقة{s.past_midnight || len <= 0 ? <span className="chip c-purple" style={{ marginInlineStart: 6 }}>بعد نص الليل</span> : null}</div>
              <div className="muted small">{s.work_days.map((d) => WEEKDAYS[d]).join('، ')}</div>
              <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
                <button className="btn sm primary" onClick={() => setAssign(s)}>اختار الموظفين</button>
                <button className="btn sm" onClick={() => setEdit(s)}>تعديل</button>
                {n === 0 && <button className="btn sm danger" onClick={() => del(s)}>امسح</button>}
              </div>
            </div>
          );
        })}
      </div>
      {(ctx.assignments || []).some((a) => !a.is_history && a.to_date >= ctx.today) && <div className="card"><h2>مواعيد مؤقتة شغالة أو جاية</h2><DatedSchedules ctx={ctx} me={me} reload={reload} /></div>}
      {edit && <ShiftForm s={edit.id ? edit : null} me={me} reload={reload} onClose={() => setEdit(null)} />}
      {assign && <Assign s={assign} ctx={ctx} me={me} reload={reload} onClose={() => setAssign(null)} />}
    </div>
  );
}
