import React, { useMemo, useState } from 'react';
import { kickPush } from '../../lib/app.js';
import { supabase } from '../lib/supabase.js';
import { engineInput } from '../lib/data.js';
import { periodFor, requestImpact, REQUEST_LABELS, mergeRules, daysBetween } from '../lib/engine.js';
import { num } from '../lib/format.js';
import { toast } from '../components/ui.jsx';
import { go } from '../lib/nav.js';

const TYPES = ['annual', 'casual', 'sick', 'unpaid', 'late', 'early', 'half', 'mission'];

export default function NewRequest({ me, ctx, reload, isHr, param }) {
  const emp = (isHr && param && ctx.employees.find((e) => e.id === param)) || me;
  const [type, setType] = useState('annual');
  const [start, setStart] = useState(ctx.today);
  const [end, setEnd] = useState(ctx.today);
  const [at, setAt] = useState('15:00');
  const [minutes, setMinutes] = useState(60);
  const [half, setHalf] = useState('second');
  const [reason, setReason] = useState('');
  const [file, setFile] = useState(null);
  const [busy, setBusy] = useState(false);
  const isPerm = type === 'late' || type === 'early';
  const rules = mergeRules(ctx.settings.rules);
  const isHalf = type === 'half';
  const endDate = isPerm || isHalf ? start : end;

  const impact = useMemo(() => {
    if (!start || !endDate || endDate < start) return null;
    try {
      const period = periodFor(ctx.today, ctx.settings.payroll_start_day);
      const input = engineInput(ctx, emp, period.from, period.to);
      return requestImpact(input, { type, start_date: start, end_date: endDate, minutes: isPerm ? +minutes : null, half: isHalf ? half : null });
    } catch { return null; }
  }, [ctx, emp, type, start, endDate, minutes, isPerm, isHalf, half]);

  async function submit() {
    if (endDate < start) return toast('تاريخ النهاية قبل البداية');
    if (isPerm && +minutes > rules.permission.max_minutes) return toast(`أقصى مدة للإذن ${rules.permission.max_minutes} دقيقة`);
    setBusy(true);
    try {
      let attachment_url = null;
      if (file) {
        const { data: u } = await supabase.auth.getUser();
        const path = `${u.user.id}/${Date.now()}-${file.name.replace(/[^\w.\-]/g, '_')}`;
        const { error } = await supabase.storage.from('hr-attachments').upload(path, file);
        if (error) throw error;
        attachment_url = path;
      }
      const row = { employee_id: emp.id, type, start_date: start, end_date: endDate, reason, attachment_url,
        at_time: isPerm ? at : null, minutes: isPerm ? +minutes : null, ...(isHalf ? { half } : {}) };
      const { error } = await supabase.from('hr_requests').insert(row);
      if (error) throw error;
      toast('الطلب اتبعت'); kickPush(true);
      await reload();
      go(emp.id === me?.id ? '/hr/me' : `/hr/employee/${emp.id}`);
    } catch (e) { toast(e.message); } finally { setBusy(false); }
  }

  const leaveDays = !isPerm && !isHalf && endDate >= start ? daysBetween(start, endDate) + 1 : 0;
  return (
    <div className="page narrow form-page">
      <div className="between"><h1>طلب جديد</h1>{emp.id !== me.id && <span className="chip c-blue">لـ {emp.full_name}</span>}</div>
      <div className="card">
        <h3>نوع الطلب</h3>
        <div className="pills">{TYPES.map((t) => <button key={t} className={`pill ${type === t ? 'on' : ''}`} onClick={() => setType(t)}>{REQUEST_LABELS[t]}</button>)}</div>
        {isPerm ? (
          <div className="grid2">
            <label className="f">اليوم<input type="date" value={start} onChange={(e) => setStart(e.target.value)} /></label>
            <label className="f">{type === 'late' ? 'هاجي الساعة' : 'همشي الساعة'}<input type="time" value={at} onChange={(e) => setAt(e.target.value)} /></label>
            <label className="f">المدة بالدقايق<input type="number" min="15" step="15" max={rules.permission.max_minutes} value={minutes} onChange={(e) => setMinutes(e.target.value)} /></label>
          </div>
        ) : isHalf ? (
          <>
            <label className="f" style={{ maxWidth: 260 }}>اليوم<input type="date" value={start} onChange={(e) => setStart(e.target.value)} /></label>
            <div className="pills">
              <button className={`pill ${half === 'second' ? 'on' : ''}`} onClick={() => setHalf('second')}>همشي في نص اليوم</button>
              <button className={`pill ${half === 'first' ? 'on' : ''}`} onClick={() => setHalf('first')}>هاجي في نص اليوم</button>
            </div>
            <div className="muted small">بيتخصم نص يوم، ومابيتحسبش من الأذونات ولا من الأيام المسموحة.</div>
          </>
        ) : (
          <div className="grid2">
            <label className="f">من يوم<input type="date" value={start} onChange={(e) => { setStart(e.target.value); if (e.target.value > end) setEnd(e.target.value); }} /></label>
            <label className="f">لحد يوم<input type="date" value={end} min={start} onChange={(e) => setEnd(e.target.value)} /></label>
          </div>
        )}
        <label className="f">السبب<textarea rows="3" value={reason} onChange={(e) => setReason(e.target.value)} /></label>
        <label className="f">مرفق (تقرير طبي مثلاً)<input type="file" accept="image/*,.pdf" onChange={(e) => setFile(e.target.files[0] || null)} /></label>
      </div>

      {impact && (
        <div className="impact">
          <div className="bold" style={{ color: '#6B4300', fontSize: 14 }}>أثر الطلب لو اتوافق عليه</div>
          {!isPerm && !isHalf && <div className="kv"><span>المدة</span><span className="bold">{leaveDays} يوم ({impact.workDays} يوم شغل)</span></div>}
          {impact.balance > 0 && <div className="kv"><span>من الرصيد السنوي</span><span className="bold green">{num(impact.balance)} يوم</span></div>}
          <div className="kv"><span>خصم من المرتب</span><span className={`bold ${impact.deduct ? 'red' : 'green'}`}>{impact.deduct ? `${num(impact.deduct)} يوم` : 'مفيش'}</span></div>
          {impact.penalty > 0 && <div className="kv"><span>جزاء</span><span className="bold red">{num(impact.penalty)} يوم</span></div>}
          {impact.lines.map((l) => <div key={l} className="small" style={{ color: '#6B5A2E' }}>{l}</div>)}
          {!isHalf && <div className="small" style={{ color: '#6B5A2E' }}>لو المدير وافق عليه كاستثناء، مش هيتخصم حاجة.</div>}
        </div>
      )}

      <button className="btn primary block" style={{ minHeight: 52, fontSize: 16 }} disabled={busy} onClick={submit}>{busy ? 'بيتبعت…' : 'ابعت الطلب للمدير'}</button>
    </div>
  );
}
