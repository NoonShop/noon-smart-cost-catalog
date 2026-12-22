import React, { useMemo, useState } from 'react';
import { kickPush } from '../../lib/app.js';
import { supabase } from '../lib/supabase.js';
import { engineInput, scheduleOf } from '../lib/data.js';
import { periodFor, requestImpact, REQUEST_LABELS, mergeRules, daysBetween, permissionUse, permHours, hoursLabel } from '../lib/engine.js';
import { num, timeLabel, periodLabel } from '../lib/format.js';
import { toast } from '../components/ui.jsx';
import { go } from '../lib/nav.js';

const TYPES = ['annual', 'casual', 'sick', 'unpaid', 'late', 'early', 'half', 'mission'];

export default function NewRequest({ me, ctx, reload, isHr, param }) {
  const emp = (isHr && param && ctx.employees.find((e) => e.id === param)) || me;
  const [type, setType] = useState('annual');
  const [start, setStart] = useState(ctx.today);
  const [end, setEnd] = useState(ctx.today);
  const [hrs, setHrs] = useState(1);
  const [half, setHalf] = useState('second');
  const [reason, setReason] = useState('');
  const [file, setFile] = useState(null);
  const [busy, setBusy] = useState(false);
  const isPerm = type === 'late' || type === 'early';
  const rules = mergeRules(ctx.settings.rules);
  // الإذن بالساعة الكاملة، وميعاده بيتحسب من مواعيد الموظف
  const maxHours = Math.max(1, permHours(rules.permission.max_minutes));
  const minutes = hrs * 60;
  const use = useMemo(() => { if (!isPerm || !start) return null; try { return permissionUse(engineInput(ctx, emp, start, start), start, null, true); } catch { return null; } }, [ctx, emp, start, isPerm]);
  const over = use ? Math.max(0, hrs - use.left) : 0;
  const atMin = useMemo(() => { if (!isPerm || !start) return null; const s = scheduleOf(ctx, emp, start); return type === 'late' ? s.start + minutes : s.end - minutes; }, [ctx, emp, start, type, minutes, isPerm]);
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
    if (isPerm && over && !isHr) return toast(use.left ? `فاضلك ${hoursLabel(use.left)} بس في الشهر ده` : 'ساعات الأذونات بتاعتك في الشهر ده خلصت');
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
        at_time: isPerm && atMin != null ? `${String(Math.floor(atMin / 60) % 24).padStart(2, '0')}:${String(atMin % 60).padStart(2, '0')}` : null, minutes: isPerm ? +minutes : null, ...(isHalf ? { half } : {}) };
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
          <>
            <label className="f" style={{ maxWidth: 260 }}>اليوم<input type="date" value={start} onChange={(e) => setStart(e.target.value)} /></label>
            <div className="pills">{Array.from({ length: maxHours }, (_, i) => i + 1).map((h) => <button key={h} className={`pill ${hrs === h ? 'on' : ''}`} onClick={() => setHrs(h)}>{hoursLabel(h)}</button>)}</div>
            {atMin != null && <div>{type === 'late' ? 'هتيجي' : 'هتمشي'} الساعة <b>{timeLabel(atMin)}</b></div>}
            <div className="muted small">الإذن بالساعة الكاملة: لو زاد 5 دقايق عن الساعة بيتحسب ساعتين.</div>
          </>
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

      {isPerm && use && (
        <div className="impact">
          <div className="kv"><span>أذونات {periodLabel(use.key)}</span><span className="bold">اتاخد أو اتطلب {num(use.used)} من {num(use.limit)} ساعات</span></div>
          <div className="kv"><span>{over ? 'الفاضل دلوقتي' : 'هيفضل بعد الإذن ده'}</span><span className={`bold ${over ? 'red' : 'green'}`}>{(over ? use.left : use.left - hrs) || 'صفر'}{(over ? use.left : use.left - hrs) ? ' ساعة' : ''}</span></div>
          {over > 0 && <div className="small red">{isHr ? `زيادة ${hoursLabel(over)}: خصم ${num(over * rules.permission.over_limit_days)} يوم لو اتوافق عليه من غير استثناء.` : 'الساعات الفاضلة مش مكفية الطلب ده.'}</div>}
        </div>
      )}
      {impact && !isPerm && (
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

      <button className="btn primary block" style={{ minHeight: 52, fontSize: 16 }} disabled={busy || (isPerm && over > 0 && !isHr)} onClick={submit}>{busy ? 'بيتبعت…' : 'ابعت الطلب للمدير'}</button>
    </div>
  );
}
