import React, { useMemo, useState } from 'react';
import { kickPush } from '../../lib/app.js';
import { supabase, audit } from '../lib/supabase.js';
import { engineInput } from '../lib/data.js';
import { periodFor, requestImpact, permissionUse, permHours, hoursLabel, mergeRules, tierDays } from '../lib/engine.js';
import { teamOverlap } from '../lib/plan.js';
import { num } from '../lib/format.js';
import { reqTitle, reqWhen, toast, ReqStatus } from './ui.jsx';

export function impactText(ctx, emp, r) {
  try {
    const period = periodFor(ctx.today, ctx.settings.payroll_start_day);
    const input = engineInput(ctx, emp, period.from, period.to);
    input.requests = input.requests.filter((x) => x.id !== r.id);
    if (['late', 'early'].includes(r.type)) {
      const u = permissionUse(input, r.start_date, r.id); const h = permHours(r.minutes || 60);
      const rules = mergeRules(ctx.settings.rules); const rule = rules.permission; const over = Math.min(h, Math.max(0, h - u.left, h - permHours(rule.max_minutes)));
      return over ? { text: `${hoursLabel(h)}، وفاضله ${u.left ? hoursLabel(u.left) : 'صفر'} بس من ${u.limit}: الزيادة خصم ${num(tierDays(rules[r.type].tiers, over * 60))} يوم`, bad: true }
        : { text: `${hoursLabel(h)} من أذوناته، ويفضله ${u.left - h ? hoursLabel(u.left - h) : 'صفر'} من ${u.limit}`, bad: false };
    }
    const i = requestImpact(input, r);
    const parts = [];
    if (i.balance) parts.push(`${num(i.balance)} من الرصيد`);
    if (i.deduct) parts.push(`خصم ${num(i.deduct)} يوم`);
    if (i.penalty) parts.push(`جزاء ${num(i.penalty)} يوم`);
    return { text: parts.length ? parts.join(' + ') : 'مفيش خصم', bad: i.deduct > 0 || i.penalty > 0 };
  } catch { return { text: '', bad: false }; }
}

export default function RequestCard({ r, ctx, me, reload }) {
  const emp = ctx.employees.find((e) => e.id === r.employee_id);
  const [note, setNote] = useState('');
  const [busy, setBusy] = useState(false);
  const imp = useMemo(() => (emp && r.status === 'pending' ? impactText(ctx, emp, r) : null), [ctx, emp, r]);
  async function decide(status, isException = false) {
    if (status === 'approved' && clash.some((c) => c.r.status === 'approved') && !window.confirm(`${clash.filter((c) => c.r.status === 'approved').map((c) => c.e.full_name).join(' و ')} من نفس الفريق إجازة في نفس الأيام. توافق برضه؟`)) return;
    setBusy(true);
    const { error } = await supabase.from('hr_requests').update({ status, is_exception: isException, decided_by: me.id, decided_at: new Date().toISOString(), decision_note: note || null }).eq('id', r.id);
    setBusy(false);
    if (error) return toast(error.message);
    await audit(me.id, `request_${status}`, { request_id: r.id, isException }); kickPush(true);
    toast(status === 'approved' ? 'اتوافق' : 'اترفض');
    reload();
  }
  async function openFile() {
    const { data, error } = await supabase.storage.from('hr-attachments').createSignedUrl(r.attachment_url, 300);
    if (error) toast(error.message); else window.open(data.signedUrl, '_blank');
  }
  if (!emp) return null;
  const clash = r.status === 'pending' ? teamOverlap(ctx, r) : [];
  return (
    <div className="stack" style={{ border: '1px solid #E7EAE6', borderRadius: 12, padding: 12, gap: 8 }}>
      <div className="between"><a className="bold" href={`#/hr/employee/${emp.id}`}>{emp.full_name}</a>{r.status !== 'pending' && <ReqStatus r={r} />}</div>
      <div>{reqTitle(r)}: {reqWhen(r)}</div>
      {r.reason && <div className="muted">«{r.reason}»</div>}
      {r.status !== 'pending' && (r.decided_by_name || r.decision_note) && <div className="small muted">{r.status === 'approved' ? 'وافق' : r.status === 'rejected' ? 'رفض' : 'اتلغى'}{r.decided_by_name ? `: ${r.decided_by_name}` : ''}{r.decided_at ? ` · ${new Date(r.decided_at).toLocaleString('ar-EG', { dateStyle: 'short', timeStyle: 'short' })}` : ''}{r.decision_note ? ` · «${r.decision_note}»` : ''}</div>}
      {r.attachment_url && <button className="btn sm" style={{ alignSelf: 'flex-start' }} onClick={openFile}>افتح المرفق</button>}
      {imp && <div className={`small ${imp.bad ? 'amber' : 'green'}`}>لو اتوافق: {imp.text}</div>}
      {clash.length > 0 && <div className="small amber">⚠️ من نفس فريق {clash[0].team} في نفس الأيام: {clash.map((c) => `${c.e.full_name} (${reqWhen(c.r)}${c.r.status === 'pending' ? '، لسه مستني' : ''})`).join('، ')}</div>}
      {r.status === 'pending' && (
        <>
          <input className="in" placeholder="ملاحظة للموظف (اختياري)" value={note} onChange={(e) => setNote(e.target.value)} />
          <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
            <button className="btn primary sm" disabled={busy} onClick={() => decide('approved')}>وافق</button>
            <button className="btn danger sm" disabled={busy} onClick={() => decide('rejected')}>ارفض</button>
            {r.type !== 'half' && <button className="btn sm" disabled={busy} onClick={() => decide('approved', true)}>وافق كاستثناء</button>}
          </div>
        </>
      )}
    </div>
  );
}
