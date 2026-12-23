import React, { useCallback, useEffect, useState } from 'react';
import { supabase, audit } from '../lib/supabase.js';
import { dayLabel, timeLabel, money } from '../lib/format.js';
import { Modal, Loading, toast } from '../components/ui.jsx';

export const STAGES = { new: 'جديد', interview: 'مقابلة', offer: 'عرض', hired: 'اتعيّن', rejected: 'اترفض' };
const CHIP = { new: 'c-blue', interview: 'c-purple', offer: 'c-amber', hired: 'c-green', rejected: 'c-gray' };
const when = (t) => `${dayLabel(t.slice(0, 10))} · ${timeLabel(+t.slice(11, 13) * 60 + +t.slice(14, 16))}`;

function CandidateForm({ c, me, onClose, onSaved }) {
  const [f, setF] = useState({ full_name: '', job: '', phone: '', email: '', source: '', expected_salary: '', stage: 'new', interview_at: '', rating: '', note: '', ...Object.fromEntries(Object.entries(c || {}).map(([k, v]) => [k, v ?? ''])) });
  const [file, setFile] = useState(null); const [busy, setBusy] = useState(false);
  const set = (k) => (e) => setF({ ...f, [k]: e.target.value }); const nul = (v) => (v === '' || v == null ? null : v);
  async function save() {
    if (f.full_name.trim().length < 2) return toast('اكتب الاسم');
    if (file && file.size > 10 * 1024 * 1024) return toast('الملف أكبر من 10 ميجا');
    setBusy(true);
    const row = { full_name: f.full_name.trim(), job: f.job.trim(), phone: nul(f.phone.trim()), email: nul(f.email.trim()), source: nul(f.source.trim()), expected_salary: f.expected_salary === '' ? null : +f.expected_salary,
      stage: f.stage === 'new' && f.interview_at ? 'interview' : f.stage, interview_at: nul(f.interview_at), rating: f.rating === '' ? null : +f.rating, note: nul(f.note.trim()) };
    if (file) {
      const path = `${me.id}/cv/${Date.now()}-${file.name.replace(/[^\w.\-]+/g, '_')}`;
      const up = await supabase.storage.from('hr-attachments').upload(path, file);
      if (up.error) { setBusy(false); return toast(up.error.message); }
      row.cv_path = path; row.cv_name = file.name;
    }
    const { error } = c ? await supabase.from('hr_candidates').update(row).eq('id', c.id) : await supabase.from('hr_candidates').insert(row);
    setBusy(false);
    if (error) return toast(error.message);
    if (file && c?.cv_path) await supabase.storage.from('hr-attachments').remove([c.cv_path]);
    toast('اتحفظ'); onSaved();
  }
  return (
    <Modal title={c ? c.full_name : 'متقدم جديد'} onClose={onClose}>
      <div className="grid2">
        <label className="f">الاسم<input value={f.full_name} onChange={set('full_name')} /></label>
        <label className="f">الوظيفة<input value={f.job} onChange={set('job')} /></label>
        <label className="f">الموبايل<input dir="ltr" inputMode="tel" value={f.phone} onChange={set('phone')} /></label>
        <label className="f">الإيميل<input dir="ltr" value={f.email} onChange={set('email')} /></label>
        <label className="f">جه منين<input value={f.source} onChange={set('source')} placeholder="إعلان، ترشيح…" /></label>
        <label className="f">المرتب اللي طالبه<input type="number" min="0" value={f.expected_salary} onChange={set('expected_salary')} /></label>
        <label className="f">ميعاد المقابلة<input type="datetime-local" value={(f.interview_at || '').slice(0, 16)} onChange={set('interview_at')} /></label>
        <label className="f">التقييم<select value={f.rating} onChange={set('rating')}><option value="">لسه</option>{[5, 4, 3, 2, 1].map((n) => <option key={n} value={n}>{n} من 5</option>)}</select></label>
      </div>
      <label className="f">ملاحظات<textarea rows={3} value={f.note} onChange={set('note')} /></label>
      <label className="f">الـ CV{c?.cv_name ? ` (${c.cv_name})` : ''}<input type="file" accept=".pdf,.doc,.docx,image/*" onChange={(e) => setFile(e.target.files[0] || null)} /></label>
      <button className="btn primary" disabled={busy} onClick={save}>{busy ? 'بيحفظ…' : 'احفظ'}</button>
    </Modal>
  );
}

export default function Recruitment({ ctx, me, reload }) {
  const [list, setList] = useState(null); const [stage, setStage] = useState('open'); const [edit, setEdit] = useState(null); const [busy, setBusy] = useState(false);
  const load = useCallback(() => supabase.from('hr_candidates').select('*').order('created_at', { ascending: false }).then(({ data, error }) => { if (error) toast(error.message); setList(data || []); }), []);
  useEffect(() => { load(); }, [load]);
  if (!list) return <Loading />;
  const is = (c, s) => (s === 'open' ? ['new', 'interview', 'offer'].includes(c.stage) : c.stage === s);
  const shown = list.filter((c) => is(c, stage)).sort((a, b) => (a.interview_at || '9').localeCompare(b.interview_at || '9'));
  async function move(c, s) { const { error } = await supabase.from('hr_candidates').update({ stage: s }).eq('id', c.id); if (error) return toast(error.message); load(); }
  async function cv(c) { const { data, error } = await supabase.storage.from('hr-attachments').createSignedUrl(c.cv_path, 300); if (error) return toast(error.message); window.open(data.signedUrl, '_blank', 'noopener'); }
  async function del(c) {
    if (!window.confirm(`تمسح ${c.full_name} والـ CV بتاعه؟`)) return;
    if (c.cv_path) await supabase.storage.from('hr-attachments').remove([c.cv_path]);
    const { error } = await supabase.from('hr_candidates').delete().eq('id', c.id); if (error) return toast(error.message); load();
  }
  async function hire(c) {
    if (!window.confirm(`تعيّن ${c.full_name}؟ هيتفتحله ملف موظف وتكمّل بياناته.`)) return;
    setBusy(true);
    const { data, error } = await supabase.from('hr_employees').insert({ full_name: c.full_name, phone: c.phone || null, email: c.email || null, job_title: c.job || null, hire_date: ctx.today }).select('id').single();
    if (error) { setBusy(false); return toast(/duplicate/.test(error.message) ? 'فيه موظف بنفس الموبايل أو الإيميل' : error.message); }
    const { error: e2 } = await supabase.from('hr_candidates').update({ stage: 'hired', employee_id: data.id }).eq('id', c.id);
    await audit(me.id, 'candidate_hired', { employee_id: data.id }); setBusy(false);
    if (e2) toast(e2.message);
    await reload(); window.location.hash = `/hr/employee/${data.id}`;
  }
  return (
    <div className="page">
      <div className="between"><h1>التوظيف</h1><button className="btn primary" onClick={() => setEdit({})}>+ متقدم جديد</button></div>
      <div className="pills">{[['open', 'شغالين عليهم'], ...Object.entries(STAGES)].map(([k, l]) => <button key={k} className={`pill ${stage === k ? 'on' : ''}`} onClick={() => setStage(k)}>{l} ({list.filter((c) => is(c, k)).length})</button>)}</div>
      <div className="grid3" style={{ gridTemplateColumns: 'repeat(auto-fill, minmax(300px, 1fr))', alignItems: 'start' }}>
        {shown.map((c) => (
          <div className="card" key={c.id}>
            <div className="between"><b>{c.full_name}</b><span className={`chip ${CHIP[c.stage]}`}>{STAGES[c.stage]}</span></div>
            <div className="muted small">{[c.job, c.source && `من ${c.source}`, c.expected_salary != null && `طالب ${money(+c.expected_salary)} ج.م`, c.rating && `${c.rating} من 5`].filter(Boolean).join(' · ')}</div>
            {c.phone && <a dir="ltr" style={{ alignSelf: 'flex-start' }} href={`tel:${c.phone}`}>{c.phone}</a>}
            {c.interview_at && <div className={c.interview_at.slice(0, 10) === ctx.today ? 'amber bold' : ''}>المقابلة: {when(c.interview_at)}</div>}
            {c.note && <div className="small" style={{ whiteSpace: 'pre-wrap' }}>{c.note}</div>}
            <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap' }}>
              {c.cv_path && <button className="btn sm" onClick={() => cv(c)}>الـ CV</button>}
              <button className="btn sm" onClick={() => setEdit(c)}>تعديل</button>
              {c.stage === 'interview' && <button className="btn sm" onClick={() => move(c, 'offer')}>قدّمله عرض</button>}
              {['interview', 'offer'].includes(c.stage) && <button className="btn sm primary" disabled={busy} onClick={() => hire(c)}>عيّنه</button>}
              {!['hired', 'rejected'].includes(c.stage) && <button className="btn sm danger" onClick={() => move(c, 'rejected')}>ارفض</button>}
              {c.stage === 'rejected' && <><button className="btn sm" onClick={() => move(c, 'new')}>رجّعه</button><button className="btn sm danger" onClick={() => del(c)}>امسح</button></>}
              {c.employee_id && <a className="btn sm" href={`#/hr/employee/${c.employee_id}`}>ملفه</a>}
            </div>
          </div>
        ))}
      </div>
      {!shown.length && <div className="card"><div className="empty">مفيش متقدمين هنا</div></div>}
      {edit && <CandidateForm c={edit.id ? edit : null} me={me} onClose={() => setEdit(null)} onSaved={() => { setEdit(null); load(); }} />}
    </div>
  );
}
