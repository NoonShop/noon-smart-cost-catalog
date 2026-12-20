import React, { useState } from 'react';
import { supabase, audit } from '../lib/supabase.js';
import { Modal, toast } from '../components/ui.jsx';
import { timeLabel, WEEKDAYS } from '../lib/format.js';
import { toMin } from '../lib/engine.js';
import { DaysPicker } from './Employees.jsx';

function ShiftForm({ s, me, onClose, reload }) {
  const [f, setF] = useState({ name: '', start_time: '09:00', end_time: '17:00', grace_minutes: 15, work_days: [0, 1, 2, 3, 4, 6], ...s });
  async function save() {
    if (!f.name) return toast('اكتب اسم الوردية');
    const row = { name: f.name, start_time: f.start_time.slice(0, 5), end_time: f.end_time.slice(0, 5), grace_minutes: +f.grace_minutes, work_days: f.work_days };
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
      <button className="btn primary" onClick={save}>احفظ</button>
    </Modal>
  );
}

function Assign({ s, ctx, me, onClose, reload }) {
  const [sel, setSel] = useState(ctx.employees.filter((e) => e.shift_id === s.id).map((e) => e.id));
  async function save() {
    const add = sel; const remove = ctx.employees.filter((e) => e.shift_id === s.id && !sel.includes(e.id)).map((e) => e.id);
    if (add.length) { const { error } = await supabase.from('hr_employees').update({ shift_id: s.id, custom_start: null, custom_end: null, custom_grace: null, custom_work_days: null }).in('id', add); if (error) return toast(error.message); }
    if (remove.length) { const { error } = await supabase.from('hr_employees').update({ shift_id: null }).in('id', remove); if (error) return toast(error.message); }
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
      <button className="btn primary" onClick={save}>احفظ ({sel.length})</button>
    </Modal>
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
      <div className="muted">اعمل الوردية مرة، وطبّقها على كذا موظف مرة واحدة. ولو موظف ليه مواعيد مختلفة، عدّلها من بياناته هو بس.</div>
      <div className="grid3" style={{ gridTemplateColumns: 'repeat(auto-fill, minmax(300px, 1fr))' }}>
        {ctx.shifts.map((s) => {
          const n = ctx.employees.filter((e) => e.active && e.shift_id === s.id).length;
          const hrs = ((toMin(s.end_time) - toMin(s.start_time)) / 60).toFixed(1).replace('.0', '');
          return (
            <div className="card" key={s.id}>
              <div className="between"><h2>{s.name}</h2><span className="chip c-green">{n} موظف</span></div>
              <div>{timeLabel(toMin(s.start_time))} لـ {timeLabel(toMin(s.end_time))} · {hrs} ساعة · سماح {s.grace_minutes} دقيقة</div>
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
      {edit && <ShiftForm s={edit.id ? edit : null} me={me} reload={reload} onClose={() => setEdit(null)} />}
      {assign && <Assign s={assign} ctx={ctx} me={me} reload={reload} onClose={() => setAssign(null)} />}
    </div>
  );
}
