import React, { useMemo, useState } from 'react';
import { kickPush } from '../../lib/app.js';
import { supabase } from '../lib/supabase.js';
import { employeePeriod, teamName } from '../lib/data.js';
import { periodByKey, periodFor, shiftPeriodKey } from '../lib/engine.js';
import { dayLabel } from '../lib/format.js';
import { Modal, toast } from '../components/ui.jsx';

const grade = (t) => (t >= 85 ? ['ممتاز', 'c-green'] : t >= 70 ? ['كويس', 'c-blue'] : t >= 50 ? ['مقبول', 'c-amber'] : ['ضعيف', 'c-red']);
export const calcTotal = (sc) => { const l = sc.filter((s) => s.score); return l.length ? Math.round((l.reduce((a, s) => a + s.score, 0) / (l.length * 5)) * 100) : null; };
export function ReviewView({ r }) {
  const g = r.total != null ? grade(+r.total) : null;
  return (
    <div className="stack" style={{ gap: 8 }}>
      <div className="between"><span><b>{r.title}</b> <span className="muted small">{dayLabel(r.review_date, false)}</span></span>{g && <span className={`chip ${g[1]}`}>{Math.round(r.total)}% · {g[0]}</span>}</div>
      {(r.scores || []).filter((s) => s.score).map((s) => <div key={s.name} className="between small" style={{ flexWrap: 'nowrap' }}><span>{s.name}</span><span style={{ display: 'flex', alignItems: 'center', gap: 8 }}><span className="bar" style={{ width: 90 }}><div style={{ width: `${s.score * 20}%` }} /></span>{s.score} من 5</span></div>)}
      {r.strengths && <div className="small"><b>نقط القوة:</b> {r.strengths}</div>}
      {r.improve && <div className="small"><b>محتاج يتحسن:</b> {r.improve}</div>}
    </div>
  );
}

// أرقام الحضور في آخر 3 شهور: بتساعد في التقييم ومابتدخلش فيه لوحدها
function Facts({ ctx, emp }) {
  const f = useMemo(() => {
    const cur = periodFor(ctx.today, ctx.settings.payroll_start_day).key; const t = { late: 0, absent: 0, missing: 0 };
    for (const n of [0, -1, -2]) { const p = periodByKey(shiftPeriodKey(cur, n), ctx.settings.payroll_start_day); if (p.from < ctx.since) continue; const x = employeePeriod(ctx, emp, p).totals; t.late += x.late; t.absent += x.absent; t.missing += x.missing; }
    return t;
  }, [ctx, emp]);
  const letters = (ctx.letters || []).filter((l) => l.employee_id === emp.id && ['warning', 'penalty', 'notice'].includes(l.kind)).length;
  return <div className="small muted">آخر 3 شهور: تأخير {f.late} مرة · غياب {f.absent} يوم · بصمة ناقصة {f.missing} · خطابات انضباط {letters}</div>;
}

function ReviewForm({ r, ctx, onClose, reload }) {
  const crit = ctx.settings.review_criteria || [];
  const [f, setF] = useState({ employee_id: r.employee_id || '', title: r.title || `تقييم ${ctx.today.slice(0, 4)}`, strengths: r.strengths || '', improve: r.improve || '', hr_note: r.hr_note || '' });
  const [sc, setSc] = useState(r.scores?.length ? r.scores : crit.map((name) => ({ name, score: 0 }))); const [busy, setBusy] = useState(false);
  const total = calcTotal(sc); const emp = ctx.employees.find((e) => e.id === f.employee_id); const set = (k) => (e) => setF({ ...f, [k]: e.target.value });
  async function save(status) {
    if (!f.employee_id) return toast('اختار الموظف'); if (status === 'final' && sc.some((s) => !s.score)) return toast('قيّم كل البنود الأول');
    setBusy(true); const row = { ...f, title: f.title.trim(), scores: sc, total, status, ...(status === 'final' ? { review_date: ctx.today } : {}) };
    const { error } = r.id ? await supabase.from('hr_reviews').update(row).eq('id', r.id) : await supabase.from('hr_reviews').insert(row); setBusy(false);
    if (error) return toast(error.message); toast(status === 'final' ? 'اتبعت التقييم للموظف' : 'اتحفظ مسودة'); if (status === 'final') kickPush(true); onClose(); reload();
  }
  return (
    <Modal title={r.id ? `تقييم ${emp?.full_name || ''}` : 'تقييم جديد'} onClose={onClose}>
      <div className="grid2">
        <label className="f">الموظف<select disabled={!!r.id} value={f.employee_id} onChange={set('employee_id')}><option value="">اختار</option>{ctx.employees.filter((e) => e.active || e.id === f.employee_id).map((e) => <option key={e.id} value={e.id}>{e.full_name}</option>)}</select></label>
        <label className="f">عن إيه<input maxLength={100} value={f.title} onChange={set('title')} /></label></div>
      {emp && <Facts ctx={ctx} emp={emp} />}
      {sc.map((s, i) => <div key={s.name} className="between"><span>{s.name}</span><span role="group" aria-label={s.name} style={{ display: 'flex', gap: 4 }}>{[1, 2, 3, 4, 5].map((n) => <button key={n} type="button" className={`btn sm ${s.score === n ? 'primary' : ''}`} style={{ minWidth: 36 }} aria-pressed={s.score === n} onClick={() => setSc(sc.map((x, j) => (j === i ? { ...x, score: n } : x)))}>{n}</button>)}</span></div>)}
      <div className="between"><b>النتيجة</b>{total != null ? <span className={`chip ${grade(total)[1]}`}>{total}% · {grade(total)[0]}</span> : <span className="muted">لسه</span>}</div>
      <label className="f">نقط القوة<textarea rows={2} maxLength={2000} value={f.strengths} onChange={set('strengths')} /></label>
      <label className="f">محتاج يتحسن في إيه<textarea rows={2} maxLength={2000} value={f.improve} onChange={set('improve')} /></label>
      <label className="f">ملاحظة ليك انت (الموظف مايشوفهاش)<input maxLength={2000} value={f.hr_note} onChange={set('hr_note')} /></label>
      <div style={{ display: 'flex', gap: 8 }}><button className="btn primary" disabled={busy} onClick={() => save('final')}>اعتمده وابعته للموظف</button><button className="btn" disabled={busy} onClick={() => save('draft')}>احفظ مسودة</button></div>
    </Modal>
  );
}

function Criteria({ ctx, reload }) {
  const [v, setV] = useState((ctx.settings.review_criteria || []).join('\n'));
  async function save() { const l = [...new Set(v.split('\n').map((x) => x.trim()).filter(Boolean))]; if (!l.length) return toast('اكتب بند واحد على الأقل'); const { error } = await supabase.from('hr_settings').update({ review_criteria: l }).eq('id', 1); if (error) return toast(error.message); toast('اتحفظت البنود'); reload(); }
  return <details className="card"><summary className="bold" style={{ cursor: 'pointer' }}>عدّل بنود التقييم</summary><label className="f">كل بند في سطر<textarea rows={6} value={v} onChange={(e) => setV(e.target.value)} /></label><button className="btn" style={{ alignSelf: 'flex-start' }} onClick={save}>احفظ البنود</button></details>;
}

export default function Reviews({ ctx, reload }) {
  const [edit, setEdit] = useState(null); const all = ctx.reviews || [];
  const act = ctx.employees.filter((e) => e.active); const none = act.filter((e) => !all.some((r) => r.employee_id === e.id));
  const list = all.map((r) => ({ r, e: ctx.employees.find((e) => e.id === r.employee_id) })).filter((x) => x.e);
  async function back(r) { const { error } = await supabase.from('hr_reviews').update({ status: 'draft', acknowledged_at: null, employee_note: null }).eq('id', r.id); if (error) return toast(error.message); toast('رجع مسودة'); reload(); }
  async function del(r) { if (!window.confirm('تمسح التقييم؟')) return; const { error } = await supabase.from('hr_reviews').delete().eq('id', r.id); if (error) return toast(error.message); reload(); }
  return (
    <div className="page">
      <div className="between"><h1>تقييم الأداء</h1><button className="btn primary" onClick={() => setEdit({})}>+ تقييم</button></div>
      <div className="muted">التقييم مابيغيّرش المرتب. لو هتدي زيادة أو مكافأة اعملها من صفحة الموظف.</div>
      <div className="grid3" style={{ gridTemplateColumns: 'repeat(auto-fill, minmax(min(100%, 340px), 1fr))', alignItems: 'start' }}>
        {list.map(({ r, e }) => <div className="card" key={r.id}>
          <div className="between"><a className="bold" href={`#/hr/employee/${e.id}`}>{e.full_name}</a><span className={`chip ${r.status === 'draft' ? 'c-gray' : r.acknowledged_at ? 'c-green' : 'c-amber'}`}>{r.status === 'draft' ? 'مسودة' : r.acknowledged_at ? 'الموظف شافه' : 'لسه ماشافهوش'}</span></div>
          <div className="muted small">{teamName(ctx, e.team_id)}</div><ReviewView r={r} />
          {r.employee_note && <div className="small">تعليق الموظف: «{r.employee_note}»</div>}{r.hr_note && <div className="small muted">ملاحظتك: {r.hr_note}</div>}
          <div style={{ display: 'flex', gap: 6 }}>{r.status === 'draft' ? <button className="btn sm" onClick={() => setEdit(r)}>كمّله</button> : <button className="btn sm" onClick={() => back(r)}>رجّعه مسودة</button>}<button className="btn sm danger" onClick={() => del(r)}>امسح</button></div></div>)}
      </div>
      {none.length > 0 && <div className="card"><h3>لسه مااتقيّموش ({none.length})</h3><div className="pills">{none.map((e) => <button key={e.id} className="pill" onClick={() => setEdit({ employee_id: e.id })}>{e.full_name}</button>)}</div></div>}
      <Criteria ctx={ctx} reload={reload} />
      {edit && <ReviewForm r={edit} ctx={ctx} onClose={() => setEdit(null)} reload={reload} />}
    </div>
  );
}
