import React, { useCallback, useEffect, useState } from 'react';
import { supabase } from '../lib/supabase.js';
import { dayLabel } from '../lib/format.js';
import { toast } from './ui.jsx';

// الإجازات الثابتة بالميلادي كل سنة. الأعياد الهجرية وشم النسيم بتتغير، فبتتضاف بالتاريخ.
const FIXED = [['01-07', 'عيد الميلاد المجيد'], ['01-25', 'عيد الشرطة وثورة 25 يناير'], ['04-25', 'عيد تحرير سيناء'], ['05-01', 'عيد العمال'],
  ['06-30', 'ثورة 30 يونيو'], ['07-23', 'ثورة 23 يوليو'], ['10-06', 'عيد القوات المسلحة']];

// كل إجازات السنة في كشف واحد: محسوبة ولا لأ، واتاخدت في يومها ولا في يوم تاني
export function Holidays({ ctx, reload }) {
  const thisYear = +ctx.today.slice(0, 4);
  const [year, setYear] = useState(ctx.today.slice(5) >= '12-01' ? thisYear + 1 : thisYear);
  const [skipped, setSkipped] = useState([]); const [busy, setBusy] = useState(false);
  const [day, setDay] = useState(''); const [name, setName] = useState('');
  const loadSkipped = useCallback(() => supabase.from('hr_holidays_skipped').select('*').order('day').then(({ data }) => setSkipped(data || [])), []);
  useEffect(() => { loadSkipped(); }, [loadSkipped]);
  const inYear = (h) => h.day.startsWith(String(year));
  const rows = [...ctx.holidays.filter(inYear).map((h) => ({ ...h, counted: true })), ...skipped.filter(inYear).map((h) => ({ ...h, counted: false }))]
    .sort((a, b) => ((a.official_day || a.day) < (b.official_day || b.day) ? -1 : 1));
  async function run(steps) {
    setBusy(true);
    for (const q of steps) { const { error } = await q(); if (error) { setBusy(false); toast(/duplicate/.test(error.message) ? 'فيه إجازة تانية في اليوم ده' : error.message); return false; } }
    await Promise.all([reload(), loadSkipped()]); setBusy(false); return true;
  }
  const bare = (h) => ({ day: h.day, official_day: h.official_day || h.day, name: h.name, tentative: !!h.tentative });
  const toggle = (h) => run(h.counted
    ? [() => supabase.from('hr_holidays_skipped').upsert(bare(h)), () => supabase.from('hr_holidays').delete().eq('day', h.day)]
    : [() => supabase.from('hr_holidays').insert(bare(h)), () => supabase.from('hr_holidays_skipped').delete().eq('day', h.day)]);
  const patch = (h, v) => run([() => supabase.from(h.counted ? 'hr_holidays' : 'hr_holidays_skipped').update(v).eq('day', h.day)]);
  const del = (h) => window.confirm(`تمسح «${h.name}» من الكشف خالص؟`) && run([() => supabase.from(h.counted ? 'hr_holidays' : 'hr_holidays_skipped').delete().eq('day', h.day)]);
  async function add() {
    if (!day || !name.trim()) return toast('اكتب التاريخ والاسم');
    if (await run([() => supabase.from('hr_holidays').insert({ day, official_day: day, name: name.trim() })])) { setYear(+day.slice(0, 4)); setDay(''); setName(''); }
  }
  const missing = FIXED.filter(([d]) => !rows.some((h) => (h.official_day || h.day) === `${year}-${d}`));
  const addFixed = () => run([() => supabase.from('hr_holidays').insert(missing.map(([d, n]) => ({ day: `${year}-${d}`, official_day: `${year}-${d}`, name: n })))]);
  return (
    <div className="card">
      <div className="between"><h2>الإجازات الرسمية</h2>
        <div className="pills">{[thisYear - 1, thisYear, thisYear + 1].map((y) => <button key={y} className={`pill ${y === year ? 'on' : ''}`} onClick={() => setYear(y)}>{y}</button>)}</div></div>
      <div className="muted small">علّم على اللي بتتحسب عندكم. ولو الإجازة اتاخدت في يوم تاني (للكل)، غيّر «اتاخدت يوم»: اليوم الأصلي بيبقى يوم شغل عادي. ولو موظف واحد بس أخد بدلها، اعملها من يومه في الحضور.</div>
      {rows.length === 0 ? <div className="muted">لسه مفيش إجازات متسجلة لسنة {year}.</div> : (
        <div className="scroll"><table className="t">
          <thead><tr><th scope="col">محسوبة</th><th scope="col">الإجازة</th><th scope="col">اليوم الأصلي</th><th scope="col">اتاخدت يوم</th><th scope="col"></th></tr></thead>
          <tbody>{rows.map((h) => {
            const off = h.official_day || h.day;
            return (
              <tr key={h.day} style={h.counted ? undefined : { opacity: 0.6 }}>
                <td><input type="checkbox" aria-label={`محسوبة: ${h.name}`} disabled={busy} checked={h.counted} onChange={() => toggle(h)} /></td>
                <th scope="row">{h.name}{h.tentative && <button className="chip c-amber" style={{ marginInlineStart: 6, border: 0, cursor: 'pointer' }} title="دوس لما يتأكد" onClick={() => patch(h, { tentative: false })}>متوقع · أكّد</button>}</th>
                <td>{h.tentative ? <input className="in" style={{ width: 150 }} type="date" aria-label={`اليوم الأصلي: ${h.name}`} disabled={busy} value={off} onChange={(e) => e.target.value && patch(h, h.day === off ? { day: e.target.value, official_day: e.target.value } : { official_day: e.target.value })} /> : dayLabel(off)}</td>
                <td>{h.counted ? <><input className="in" style={{ width: 150 }} type="date" aria-label={`اتاخدت يوم: ${h.name}`} disabled={busy} value={h.day} onChange={(e) => e.target.value && patch(h, { day: e.target.value })} />{h.day !== off && <span className="chip c-blue" style={{ marginInlineStart: 6 }}>بدل</span>}</> : '—'}</td>
                <td><button className="btn sm danger" disabled={busy} onClick={() => del(h)}>امسح</button></td>
              </tr>
            );
          })}</tbody>
        </table></div>
      )}
      {missing.length > 0 && year > thisYear && <button className="btn sm" style={{ alignSelf: 'flex-start' }} disabled={busy} onClick={addFixed}>ضيف الإجازات الثابتة لسنة {year} ({missing.length})</button>}
      <div className="grid3" style={{ alignItems: 'end' }}>
        <label className="f">اليوم<input type="date" value={day} onChange={(e) => setDay(e.target.value)} /></label>
        <label className="f">الاسم<input value={name} onChange={(e) => setName(e.target.value)} /></label>
        <button className="btn" disabled={busy} onClick={add}>+ ضيف إجازة</button>
      </div>
    </div>
  );
}

// رمضان وأي مواعيد مؤقتة: من يوم لـ يوم، سطر للكل وسطر لكل وردية مواعيدها مختلفة
function SeasonForm({ z, ctx, onDone, onCancel }) {
  const [f, setF] = useState({ name: 'رمضان', from_date: '', to_date: '', hours: [{ shift_id: null, start: '10:00', end: '15:00' }], ...z });
  const row = (id) => f.hours.find((h) => (h.shift_id || null) === id) || {};
  const set = (id, k, v) => { const rest = f.hours.filter((h) => (h.shift_id || null) !== id); const n = { shift_id: id, ...row(id), [k]: v }; setF({ ...f, hours: n.start || n.end ? [...rest, n] : rest }); };
  async function save() {
    if (!f.name.trim() || !f.from_date || !f.to_date) return toast('اكتب الاسم ومن يوم ولحد يوم');
    if (f.to_date < f.from_date) return toast('تاريخ النهاية قبل البداية');
    if (f.hours.some((h) => !h.start || !h.end)) return toast('كمّل مواعيد البداية والنهاية');
    if (!f.hours.length) return toast('اكتب المواعيد');
    const v = { name: f.name.trim(), from_date: f.from_date, to_date: f.to_date, hours: f.hours };
    const { error } = z?.id ? await supabase.from('hr_season_hours').update(v).eq('id', z.id) : await supabase.from('hr_season_hours').insert(v);
    if (error) return toast(error.message);
    toast('اتحفظت المواعيد'); onDone();
  }
  return (
    <div className="stack">
      <div className="grid3">
        <label className="f">الاسم<input value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} /></label>
        <label className="f">من يوم<input type="date" value={f.from_date} onChange={(e) => setF({ ...f, from_date: e.target.value })} /></label>
        <label className="f">لحد يوم<input type="date" value={f.to_date} min={f.from_date} onChange={(e) => setF({ ...f, to_date: e.target.value })} /></label>
      </div>
      {[{ id: null, name: 'الكل' }, ...ctx.shifts].map((s) => (
        <div key={s.id || 'all'} className="grid3" style={{ alignItems: 'end' }}>
          <span className={s.id ? '' : 'bold'}>{s.id ? `وردية ${s.name}` : 'الكل'}<div className="muted small">{s.id ? 'لو مواعيدها مختلفة' : 'واللي ليهم مواعيد خاصة كمان'}</div></span>
          <label className="f">من<input type="time" value={row(s.id).start || ''} onChange={(e) => set(s.id, 'start', e.target.value)} /></label>
          <label className="f">لـ<input type="time" value={row(s.id).end || ''} onChange={(e) => set(s.id, 'end', e.target.value)} /></label>
        </div>
      ))}
      <div style={{ display: 'flex', gap: 8 }}><button className="btn primary" onClick={save}>احفظ المواعيد</button><button className="btn" onClick={onCancel}>إلغاء</button></div>
    </div>
  );
}

export function Seasons({ ctx, reload }) {
  const [edit, setEdit] = useState(null);
  async function del(z) {
    if (!window.confirm(`تمسح مواعيد «${z.name}»؟ أيامها هتتحسب بالمواعيد العادية.`)) return;
    const { error } = await supabase.from('hr_season_hours').delete().eq('id', z.id); if (error) return toast(error.message); reload();
  }
  return (
    <div className="card">
      <div className="between"><h2>مواعيد رمضان (وأي مواعيد مؤقتة)</h2>{!edit && <button className="btn" onClick={() => setEdit({})}>+ ضيف مواعيد</button>}</div>
      <div className="muted small">المواعيد دي بتشتغل لوحدها من أول يوم لآخر يوم، وبعدها كل واحد بيرجع لمواعيده.</div>
      {(ctx.seasons || []).map((z) => (
        <div key={z.id} className="between"><span><b>{z.name}</b> · من {dayLabel(z.from_date)} لـ {dayLabel(z.to_date)} · {(z.hours || []).map((h) => `${h.shift_id ? ctx.shifts.find((s) => s.id === h.shift_id)?.name || 'وردية ممسوحة' : 'الكل'} ${h.start}–${h.end}`).join('، ')}</span>
          <span style={{ display: 'flex', gap: 6 }}><button className="btn sm" onClick={() => setEdit(z)}>تعديل</button><button className="btn sm danger" onClick={() => del(z)}>امسح</button></span></div>
      ))}
      {!edit && !(ctx.seasons || []).length && <div className="muted">لسه مفيش مواعيد مؤقتة.</div>}
      {edit && <SeasonForm key={edit.id || 'new'} z={edit.id ? edit : null} ctx={ctx} onDone={() => { setEdit(null); reload(); }} onCancel={() => setEdit(null)} />}
    </div>
  );
}
