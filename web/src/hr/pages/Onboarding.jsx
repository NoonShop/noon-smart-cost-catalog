import React, { useState } from 'react';
import { supabase } from '../lib/supabase.js';
import { isNew, progress } from '../lib/onboarding.js';
import { dayLabel } from '../lib/format.js';
import { toast } from '../components/ui.jsx';

const plus3 = (d) => { const x = new Date(`${d}T00:00:00Z`); x.setUTCMonth(x.getUTCMonth() + 3); return x.toISOString().slice(0, 10); };

function NewCard({ e, ctx, reload }) {
  const [open, setOpen] = useState(false); const [end, setEnd] = useState(e.probation_end || (e.hire_date ? plus3(e.hire_date) : ''));
  const p = progress(ctx, e);
  async function run(q, msg) { const { error } = await q; if (error) return toast(error.message); if (msg) toast(msg); reload(); }
  const toggle = (s, d) => run(d ? supabase.from('hr_onboarding').delete().eq('employee_id', e.id).eq('step', s) : supabase.from('hr_onboarding').insert({ employee_id: e.id, step: s }));
  const setProb = (v, msg) => run(supabase.from('hr_employees').update(v).eq('id', e.id), msg);
  const due = e.probation_end && e.probation_result !== 'passed' && e.probation_end <= ctx.today;
  return (
    <div className="card">
      <div className="between" style={{ flexWrap: 'wrap', gap: 8 }}>
        <span><a className="bold" style={{ fontSize: 17 }} href={`#/hr/employee/${e.id}`}>{e.full_name}</a> <span className="muted small">{e.job_title || ''}{e.hire_date ? ` · اتعيّن ${dayLabel(e.hire_date)}` : ''}</span></span>
        <button className={`chip ${p.done === p.total ? 'c-green' : 'c-amber'}`} style={{ border: 0, cursor: 'pointer' }} aria-expanded={open} onClick={() => setOpen(!open)}>{p.done} من {p.total} خطوة</button>
      </div>
      <div className="bar"><div style={{ width: `${(p.done / (p.total || 1)) * 100}%` }} /></div>
      {open && <div className="grid2" style={{ alignItems: 'start' }}>
        <div className="stack" style={{ gap: 6 }}><b className="small">السيستم بيعرفها لوحده</b>{p.auto.map(([s, d]) => <div key={s} className={d ? 'green' : 'muted'}>{d ? '✓' : '○'} {s}</div>)}<a className="small" href={`#/hr/employee/${e.id}`}>كمّلها من صفحته</a></div>
        <div className="stack" style={{ gap: 6 }}><b className="small">علّم عليها لما تخلص</b>{p.manual.map(([s, d]) => <label key={s} className="check"><input type="checkbox" checked={d} onChange={() => toggle(s, d)} /> {s}</label>)}</div>
      </div>}
      <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', alignItems: 'end' }}>
        {e.probation_result === 'passed' ? <span className="chip c-green">عدّى فترة الاختبار</span> : <>
          <label className="f">آخر يوم في فترة الاختبار<input type="date" value={end} onChange={(x) => setEnd(x.target.value)} /></label>
          {end && end !== e.probation_end && <button className="btn sm" onClick={() => setProb({ probation_end: end, probation_result: e.probation_end ? 'extended' : null }, 'اتحفظت')}>{e.probation_end ? 'مدّد' : 'احفظ'}</button>}
          {e.probation_end && <button className="btn sm primary" onClick={() => setProb({ probation_result: 'passed' }, 'اتثبّت')}>ثبّته</button>}
          {due && <span className="chip c-red">الفترة خلصت، قرر</span>}{!due && e.probation_result === 'extended' && <span className="chip c-amber">اتمددت</span>}
        </>}
      </div>
    </div>
  );
}

function Steps({ ctx, reload }) {
  const [v, setV] = useState((ctx.settings.onboarding_steps || []).join('\n'));
  async function save() {
    const list = [...new Set(v.split('\n').map((x) => x.trim()).filter(Boolean))];
    const { error } = await supabase.from('hr_settings').update({ onboarding_steps: list }).eq('id', 1);
    if (error) return toast(error.message); toast('اتحفظت الخطوات'); reload();
  }
  return <details className="card"><summary className="bold" style={{ cursor: 'pointer' }}>عدّل الخطوات</summary><label className="f">كل خطوة في سطر<textarea rows={8} value={v} onChange={(e) => setV(e.target.value)} /></label><button className="btn" style={{ alignSelf: 'flex-start' }} onClick={save}>احفظ الخطوات</button></details>;
}

export default function Onboarding({ ctx, reload }) {
  const list = ctx.employees.filter((e) => isNew(ctx, e)).sort((a, b) => ((a.hire_date || '') < (b.hire_date || '') ? 1 : -1));
  return (
    <div className="page">
      <div className="between"><h1>موظفين جداد</h1><a className="btn" href="#/hr/recruitment">التوظيف</a></div>
      <div className="muted">كل اللي اتعيّنوا في آخر 4 شهور، أو لسه في فترة الاختبار. لو حد ناقص، اكتب تاريخ التعيين في بياناته.</div>
      {list.map((e) => <NewCard key={`${e.id}|${e.probation_end}|${e.probation_result}`} e={e} ctx={ctx} reload={reload} />)}
      {!list.length && <div className="card"><div className="empty">مفيش موظفين جداد دلوقتي</div></div>}
      <Steps ctx={ctx} reload={reload} />
    </div>
  );
}
