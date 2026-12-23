import React, { useState } from 'react';
import { supabase } from '../lib/supabase.js';
import { dayLabel, money } from '../lib/format.js';
import { toast } from './ui.jsx';
import { esc, printHtml } from './PayExtras.jsx';

export const openAssets = (ctx, id) => (ctx.assets || []).filter((a) => a.employee_id === id && !a.returned_on);

export function AssetRow({ a, ctx, reload, who = null }) {
  const [ret, setRet] = useState(null); const [note, setNote] = useState('');
  async function save(outcome) {
    const { error } = await supabase.from('hr_assets').update({ returned_on: ctx.today, outcome, return_note: note || null }).eq('id', a.id);
    if (error) return toast(error.message); toast(outcome === 'lost' ? 'اتسجلت ضايعة' : 'اتسجل إنها رجعت'); reload();
  }
  async function undo() {
    const { error } = await supabase.from('hr_assets').update({ returned_on: null, outcome: null, return_note: null }).eq('id', a.id);
    if (error) return toast(error.message); reload();
  }
  return (
    <div className="stack" style={{ gap: 6 }}>
      <div className="between" style={{ flexWrap: 'wrap', gap: 8 }}>
        <span>{who && <><a className="bold" href={`#/hr/employee/${who.id}`}>{who.full_name}</a> · </>}<b>{a.name}</b>{a.serial ? <span className="muted"> ({a.serial})</span> : null} <span className="muted small">من {dayLabel(a.given_on)}{+a.value ? ` · ${money(+a.value)} ج.م` : ''}{a.note ? ` · ${a.note}` : ''}</span></span>
        {a.returned_on ? <span><span className={`chip ${a.outcome === 'lost' ? 'c-red' : 'c-green'}`}>{a.outcome === 'lost' ? 'ضاعت أو تلفت' : 'رجعت'} {dayLabel(a.returned_on, false)}</span> <button className="btn sm" onClick={undo}>رجوع</button></span>
          : !ret && <button className="btn sm" onClick={() => setRet(true)}>رجّعها</button>}
      </div>
      {a.return_note && <div className="muted small">«{a.return_note}»</div>}
      {ret && !a.returned_on && <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}><input className="in" style={{ maxWidth: 260 }} placeholder="حالتها (اختياري)" value={note} onChange={(e) => setNote(e.target.value)} />
        <button className="btn sm primary" onClick={() => save('returned')}>رجعت</button><button className="btn sm danger" onClick={() => save('lost')}>ضاعت أو تلفت</button></div>}
    </div>
  );
}

export function AssetForm({ ctx, emp = null, reload }) {
  const blank = { employee_id: emp?.id || '', name: '', serial: '', value: '', given_on: ctx.today, note: '' };
  const [f, setF] = useState(blank); const [busy, setBusy] = useState(false);
  const set = (k) => (e) => setF({ ...f, [k]: e.target.value });
  async function add() {
    if (!f.employee_id) return toast('اختار الموظف'); if (!f.name.trim()) return toast('اكتب العهدة');
    setBusy(true);
    const { error } = await supabase.from('hr_assets').insert({ employee_id: f.employee_id, name: f.name.trim(), serial: f.serial.trim() || null, value: f.value === '' ? null : +f.value, given_on: f.given_on, note: f.note.trim() || null });
    setBusy(false);
    if (error) return toast(error.message); toast('اتسجلت العهدة'); setF({ ...blank, employee_id: f.employee_id }); reload();
  }
  return (
    <div className="stack">
      <div className="grid3" style={{ gridTemplateColumns: 'repeat(auto-fit, minmax(150px, 1fr))' }}>
        {!emp && <label className="f">الموظف<select value={f.employee_id} onChange={set('employee_id')}><option value="">اختار</option>{ctx.employees.filter((e) => e.active).map((e) => <option key={e.id} value={e.id}>{e.full_name}</option>)}</select></label>}
        <label className="f">العهدة<input value={f.name} onChange={set('name')} placeholder="لابتوب، موبايل، مفاتيح…" /></label>
        <label className="f">السيريال أو الرقم<input value={f.serial} onChange={set('serial')} /></label>
        <label className="f">القيمة (اختياري)<input type="number" min="0" value={f.value} onChange={set('value')} /></label>
        <label className="f">استلمها يوم<input type="date" value={f.given_on} onChange={set('given_on')} /></label>
        <label className="f">ملاحظة<input value={f.note} onChange={set('note')} /></label>
      </div>
      <button className="btn primary" style={{ alignSelf: 'flex-start' }} disabled={busy} onClick={add}>سجّل العهدة</button>
    </div>
  );
}

function printCustody(emp, list, company) {
  printHtml(`إقرار عهدة ${emp.full_name}`, `<div class="head"><b>${esc(company)}</b><span>إقرار استلام عهدة</span></div>
    <p>أقر أنا <b>${esc(emp.full_name)}</b>${emp.code ? ` (كود ${esc(emp.code)})` : ''} بأنني استلمت العهدة الآتية بحالة جيدة:</p>
    <table class="grid" style="width:100%"><tr><th>#</th><th>البند</th><th>السيريال</th><th>تاريخ الاستلام</th></tr>${list.map((a, i) => `<tr><td class="c">${i + 1}</td><td>${esc(a.name)}</td><td class="c">${esc(a.serial || '')}</td><td class="c">${esc(a.given_on)}</td></tr>`).join('')}</table>
    <p>وأتعهد بالمحافظة عليها وتسليمها عند الطلب أو عند ترك العمل.</p>`);
}

export default function AssetsBox({ ctx, emp, reload }) {
  const all = (ctx.assets || []).filter((a) => a.employee_id === emp.id); const open = openAssets(ctx, emp.id);
  return (
    <div className="stack">
      {!all.length && <div className="muted">مفيش عهدة متسجلة عليه.</div>}
      {all.map((a) => <AssetRow key={a.id} a={a} ctx={ctx} reload={reload} />)}
      {open.length > 0 && <button className="btn sm" style={{ alignSelf: 'flex-start' }} onClick={() => printCustody(emp, open, ctx.settings.company_name)}>اطبع إقرار الاستلام</button>}
      <h3>عهدة جديدة</h3>
      <AssetForm ctx={ctx} emp={emp} reload={reload} />
    </div>
  );
}
