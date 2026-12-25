import React, { useState } from 'react';
import { downloadExcel } from '../../lib/exporter.js';
import { readTable } from '../../lib/importer.js';
import { supabase } from '../lib/supabase.js';
import { toStamp } from '../lib/sheet.js';
import { empPin, teamName } from '../lib/data.js';
import { LABELS, infoOf } from '../lib/info.js';
import { Modal, toast } from './ui.jsx';

// أعمدة الشيت: نفس الشيت بينزل، يتكمّل، ويترفع تاني. t: emp = hr_employees، info = hr_employee_info، ro = للعرض بس
const AR = (v) => String(v ?? '').trim().replace(/[٠-٩]/g, (d) => '٠١٢٣٤٥٦٧٨٩'.indexOf(d));
const text = (v) => AR(v); const digits = (v) => AR(v).replace(/[^\d+]/g, '');
const date = (v) => { const d = toStamp(AR(v), 'dmy')?.slice(0, 10); if (!d || isNaN(new Date(d)) || new Date(d).toISOString().slice(0, 10) !== d) throw new Error('تاريخ مش مفهوم'); return d; };
const pick = (k) => (v) => { const f = Object.entries(LABELS[k]).find(([a, b]) => b === AR(v) || a === AR(v)); if (!f) throw new Error(`اختار من: ${Object.values(LABELS[k]).join('، ')}`); return f[0]; };
const COLS = [
  ['الكود', 'code', 'key'], ['الاسم', 'full_name', 'ro'], ['الموبايل', 'phone', 'emp', digits], ['الفريق', 'team_id', 'emp', null], ['القسم', 'department', 'emp', text], ['الوظيفة', 'job_title', 'emp', text],
  ['تاريخ التعيين', 'hire_date', 'emp', date],
  ['الرقم القومي', 'national_id', 'info', (v) => { const d = digits(v); if (!/^\d{14}$/.test(d)) throw new Error('لازم 14 رقم (خلّي العمود في Excel نص)'); return d; }],
  ['تاريخ الميلاد', 'birth_date', 'info', date], ['النوع', 'gender', 'info', pick('gender')], ['الحالة الاجتماعية', 'marital_status', 'info', pick('marital_status')], ['المؤهل', 'qualification', 'info', text], ['العنوان', 'address', 'info', text],
  ['الطوارئ: الاسم', 'emergency_name', 'info', text], ['الطوارئ: الرقم', 'emergency_phone', 'info', digits], ['الرقم التأميني', 'insurance_no', 'info', digits],
  ['نوع العقد', 'contract_type', 'info', pick('contract_type')], ['بداية العقد', 'contract_start', 'info', date], ['نهاية العقد', 'contract_end', 'info', date],
  ['طريقة صرف المرتب', 'pay_method', 'info', pick('pay_method')], ['حساب المرتب', 'pay_account', 'info', text],
];
const show = (ctx, e, [, k, t]) => { const v = t === 'info' ? infoOf(ctx, e.id)[k] : e[k]; return k === 'team_id' ? teamName(ctx, v) : LABELS[k] ? LABELS[k][v] || '' : v ?? ''; };

export function exportEmployees(ctx, list) {
  return downloadExcel({ fileName: 'employees', title: 'بيانات الموظفين', rows: list, columns: COLS.map((c) => [c[0], (e) => String(show(ctx, e, c)) || null]) }).catch((x) => toast(x.message));
}

// بيقارن الشيت باللي متسجل: الخانة الفاضية مابتمسحش حاجة
export function planImport(ctx, table) {
  const col = Object.fromEntries(COLS.map((c) => [c[1], table.headers.findIndex((h) => h.trim() === c[0])]));
  if (col.code < 0 && col.full_name < 0) throw new Error('الشيت لازم يكون فيه عمود «الكود» أو «الاسم». نزّل شيت الموظفين من هنا وكمّله');
  const changes = []; const errors = [];
  for (const r of table.rows) {
    const cell = (k) => (col[k] < 0 ? '' : String(r.cells[col[k]] ?? '').trim());
    const code = AR(cell('code')); const name = cell('full_name'); const same = code ? ctx.employees.filter((e) => e.code === code) : ctx.employees.filter((e) => e.full_name === name);
    if (same.length !== 1) { errors.push(`سطر ${r.rowNo}: ${code || name || '؟'} ${same.length ? 'متكرر' : 'مش موجود في الموظفين'}`); continue; }
    const e = same[0];
    for (const c of COLS) {
      const [label, k, t, parse] = c; if (t === 'key' || t === 'ro') continue; const raw = cell(k); if (!raw) continue;
      try {
        let v;
        if (k === 'team_id') { const tm = (ctx.teams || []).find((x) => x.name.trim() === raw); if (!tm) throw new Error(`مفيش فريق اسمه «${raw}»`); v = tm.id; } else v = parse(raw);
        const old = (t === 'info' ? infoOf(ctx, e.id)[k] : e[k]) ?? null;
        if (String(old ?? '') !== String(v)) changes.push({ e, t, k, label, v, from: show(ctx, e, c), to: LABELS[k] ? LABELS[k][v] : k === 'team_id' ? raw : v });
      } catch (x) { errors.push(`سطر ${r.rowNo} (${e.full_name}) ${label}: ${x.message}`); }
    }
  }
  return { changes, errors };
}

export function ImportModal({ ctx, onClose, reload }) {
  const [plan, setPlan] = useState(null); const [busy, setBusy] = useState(false); const [err, setErr] = useState('');
  async function read(file) { if (!file) return; setErr(''); setPlan(null); try { setPlan(planImport(ctx, await readTable(file))); } catch (x) { setErr(x.message); } }
  async function save() {
    setBusy(true); const by = new Map(); const failed = [];
    for (const c of plan.changes) { const o = by.get(c.e.id) || { e: c.e, emp: {}, info: {} }; o[c.t][c.k] = c.v; by.set(c.e.id, o); }
    for (const o of by.values()) {
      if (Object.keys(o.emp).length) { const { error } = await supabase.from('hr_employees').update(o.emp).eq('id', o.e.id); if (error) failed.push(`${o.e.full_name}: ${/duplicate/.test(error.message) ? 'الموبايل متسجل لموظف تاني' : error.message}`); }
      if (Object.keys(o.info).length) { const { error } = await supabase.from('hr_employee_info').upsert({ employee_id: o.e.id, ...o.info }, { onConflict: 'employee_id' }); if (error) failed.push(`${o.e.full_name}: ${/check/.test(error.message) ? 'بيانات مش مظبوطة' : error.message}`); }
    }
    setBusy(false); await reload();
    if (failed.length) { setPlan(null); setErr(`اتحفظ الباقي، ودول لأ:\n${failed.join('\n')}`); } else { toast(`اتحدّثت بيانات ${by.size} موظف`); onClose(); }
  }
  return (
    <Modal title="كمّل بيانات الموظفين من Excel" onClose={onClose}>
      <div className="stack" style={{ gap: 4 }}><div><b>1.</b> نزّل الشيت، فيه كل الموظفين واللي متسجل ليهم.</div><div><b>2.</b> املا الخانات الفاضية واحفظه.</div><div><b>3.</b> ارفعه هنا، وهتشوف التغييرات قبل ما تتحفظ.</div></div>
      <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}><button className="btn" onClick={() => exportEmployees(ctx, ctx.employees.filter((e) => e.active))}>نزّل الشيت</button>
        <label className="btn primary">ارفع الشيت<input type="file" hidden accept=".xlsx,.csv" onChange={(e) => read(e.target.files[0])} /></label></div>
      <div className="muted small">الخانة الفاضية مابتمسحش اللي متسجل. والمرتب مش في الشيت عشان بيتغير بتاريخ من صفحة الموظف.</div>
      {err && <div className="err" style={{ whiteSpace: 'pre-wrap' }}>{err}</div>}
      {plan && <>
        {plan.errors.length > 0 && <div className="err"><b>{plan.errors.length} حاجة مش هتتحفظ:</b>{plan.errors.slice(0, 15).map((x) => <div key={x}>{x}</div>)}{plan.errors.length > 15 && <div>وكمان {plan.errors.length - 15}</div>}</div>}
        <b>{plan.changes.length ? `${plan.changes.length} تغيير` : 'مفيش تغييرات في الشيت'}</b>
        <div style={{ maxHeight: 260, overflowY: 'auto' }}>{plan.changes.map((c, i) => <div key={i} className="small" style={{ padding: '4px 0', borderBottom: '1px solid #EEF0ED' }}><b>{c.e.full_name}</b> · {c.label}: <span className="muted">{c.from || 'فاضي'}</span> ← <b>{c.to}</b></div>)}</div>
        {plan.changes.length > 0 && <button className="btn primary" disabled={busy} onClick={save}>{busy ? 'بيحفظ…' : 'احفظ التغييرات'}</button>}
      </>}
    </Modal>
  );
}
