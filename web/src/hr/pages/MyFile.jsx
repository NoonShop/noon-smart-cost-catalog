import React, { useCallback, useEffect, useState } from 'react';
import { supabase } from '../lib/supabase.js';
import { infoOf, LABELS, policyRead } from '../lib/info.js';
import { dayLabel } from '../lib/format.js';
import InfoBox from '../components/InfoBox.jsx';
import { ReviewView } from './Reviews.jsx';
import { TRAINING_STATUS } from './Trainings.jsx';
import { toast } from '../components/ui.jsx';

export function MyPolicies({ ctx, me, reload, onlyNew = false }) {
  const [open, setOpen] = useState(null);
  const list = (ctx.policies || []).filter((p) => p.active && (!onlyNew || !policyRead(ctx, p, me.id)));
  if (!list.length) return null;
  async function ok(p) { const { error } = await supabase.rpc('hr_policy_read', { p_id: p.id }); if (error) return toast(error.message); toast('اتسجل إنك قريتها'); reload(); }
  return (
    <div className="card" style={onlyNew ? { borderInlineStart: '4px solid #E8B931' } : undefined}>
      <h2>{onlyNew ? 'لوايح محتاج تقراها' : 'لوايح الشركة'}</h2>
      {list.map((p) => { const done = policyRead(ctx, p, me.id); return (
        <div key={p.id} className="stack" style={{ gap: 8, borderTop: '1px solid #EEF0ED', paddingTop: 10 }}>
          <div className="between"><button className="btn btn-link" aria-expanded={open === p.id} onClick={() => setOpen(open === p.id ? null : p.id)}>{p.title}</button><span className={`chip ${done ? 'c-green' : 'c-amber'}`}>{done ? 'قريتها' : 'لسه'}</span></div>
          {open === p.id && <><div style={{ whiteSpace: 'pre-wrap', lineHeight: 1.9 }}>{p.body}</div>{!done && <button className="btn primary" style={{ alignSelf: 'flex-start' }} onClick={() => ok(p)}>قريت وموافق</button>}</>}
        </div>); })}
    </div>
  );
}

export default function MyFile({ ctx, me, reload }) {
  const [reviews, setReviews] = useState([]); const [note, setNote] = useState('');
  const load = useCallback(() => supabase.rpc('hr_my_reviews').then(({ data }) => setReviews(data || [])), []);
  useEffect(() => { load(); }, [load]);
  async function ack(r) { const { error } = await supabase.rpc('hr_review_ack', { p_id: r.id, p_note: note || null }); if (error) return toast(error.message); toast('اتسجل'); setNote(''); load(); }
  const i = infoOf(ctx, me.id); const boss = ctx.employees.find((e) => e.id === i.manager_id);
  const courses = (ctx.trainings || []).filter((t) => t.employee_id === me.id);
  const row = (k, v) => v ? <div className="between"><span className="muted">{k}</span><span>{v}</span></div> : null;
  return (
    <div className="page narrow me-page">
      <h1>ملفي</h1>
      <div className="emp-body">
        <div className="emp-main">
          <MyPolicies ctx={ctx} me={me} reload={reload} />
          <div className="card"><InfoBox key={i.updated_at || 'new'} ctx={ctx} emp={me} reload={reload} self /></div>
        </div>
        <div className="emp-side">
          <div className="card"><h2>شغلي في الشركة</h2>
            {row('الوظيفة', me.job_title)}{row('اتعيّنت', me.hire_date && `${dayLabel(me.hire_date, false)} ${me.hire_date.slice(0, 4)}`)}{row('العقد', LABELS.contract_type[i.contract_type])}{row('العقد بيخلص', i.contract_end && `${dayLabel(i.contract_end, false)} ${i.contract_end.slice(0, 4)}`)}{row('مديري', boss?.full_name)}
            {!me.job_title && !me.hire_date && !i.contract_type && <div className="muted">لسه شؤون الموظفين مسجلوش بياناتك.</div>}</div>
          <div className="card"><h2>تقييماتي</h2>{!reviews.length && <div className="muted">لسه مفيش تقييم.</div>}
            {reviews.map((r) => <div key={r.id} className="stack" style={{ borderTop: '1px solid #EEF0ED', paddingTop: 10 }}><ReviewView r={r} />
              {r.acknowledged_at ? <div className="muted small">اطّلعت عليه{r.employee_note ? ` · «${r.employee_note}»` : ''}</div>
                : <><label className="f">تعليقك (اختياري)<input maxLength={1000} value={note} onChange={(e) => setNote(e.target.value)} /></label><button className="btn primary sm" style={{ alignSelf: 'flex-start' }} onClick={() => ack(r)}>اطّلعت عليه</button></>}</div>)}</div>
          <div className="card"><h2>تدريباتي</h2>{!courses.length && <div className="muted">لسه مفيش تدريبات.</div>}
            {courses.map((t) => <div key={t.id} className="between"><span><b>{t.title}</b> <span className="muted small">{dayLabel(t.start_on)}{t.provider ? ` · ${t.provider}` : ''}</span></span><span className={`chip ${TRAINING_STATUS[t.status][1]}`}>{TRAINING_STATUS[t.status][0]}</span></div>)}</div>
        </div>
      </div>
    </div>
  );
}
