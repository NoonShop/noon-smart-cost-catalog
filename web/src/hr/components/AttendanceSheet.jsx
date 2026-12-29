import React, { useState } from 'react';
import { loadContext } from '../lib/data.js';
import { periodFor, periodByKey, shiftPeriodKey, addDays } from '../lib/engine.js';
import { attendanceRows, downloadAttendance, neededFrom } from '../lib/attSheet.js';
import { Modal, toast } from './ui.jsx';

// نزّل الحضور والانصراف Excel لأي فترة: ملخص لكل موظف + يوم بيوم
export default function AttendanceSheet({ ctx, team: team0 = '', onClose }) {
  const today = ctx.today; const startDay = ctx.settings.payroll_start_day;
  const cur = periodFor(today, startDay); const prev = periodByKey(shiftPeriodKey(cur.key, -1), startDay);
  const week = addDays(today, -((new Date(`${today}T00:00:00Z`).getUTCDay() + 1) % 7));   // من السبت
  const [from, setFrom] = useState(cur.from); const [to, setTo] = useState(today);
  const [team, setTeam] = useState(team0); const [emp, setEmp] = useState('');
  const [busy, setBusy] = useState(false); const [err, setErr] = useState('');
  const quick = [['النهارده', today, today], ['الأسبوع ده', week, today], ['شهر المرتب ده', cur.from, today], ['شهر المرتب اللي فات', prev.from, prev.to]];
  const people = ctx.employees.filter((e) => (e.active || (e.end_date && e.end_date >= from)) && (!team || (team === 'none' ? !e.team_id : e.team_id === +team)));
  const bad = !from || !to ? 'اختار التاريخين.' : from > to ? 'تاريخ البداية بعد النهاية.' : '';
  async function go() {
    setBusy(true); setErr('');
    try {
      await new Promise((r) => setTimeout(r, 30));   // الزرار يبان «بيجهّز» قبل الحساب
      const need = neededFrom(ctx, from);
      const src = need < ctx.since ? await loadContext(need) : ctx;
      const out = attendanceRows(src, { from, to, team, emp });
      if (!out.days.length) { setErr('مفيش أيام في الفترة دي للموظفين اللي اخترتهم.'); return; }
      await downloadAttendance(out, from, to);
      toast(`الشيت نزل: ${out.sums.length} موظف`); onClose();
    } catch (e) { setErr(e.message); } finally { setBusy(false); }
  }
  return (
    <Modal title="نزّل شيت الحضور والانصراف" onClose={onClose}>
      <div className="pills">{quick.map(([l, a, b]) => <button key={l} className={`pill ${from === a && to === b ? 'on' : ''}`} onClick={() => { setFrom(a); setTo(b); }}>{l}</button>)}</div>
      <div className="grid2">
        <label className="f">من يوم<input type="date" value={from} max={today} onChange={(e) => setFrom(e.target.value)} /></label>
        <label className="f">لحد يوم<input type="date" value={to} max={today} onChange={(e) => setTo(e.target.value)} /></label>
        <label className="f">الفريق<select value={team} onChange={(e) => { setTeam(e.target.value); setEmp(''); }}>
          <option value="">كل الفرق</option>{(ctx.teams || []).filter((t) => t.active).map((t) => <option key={t.id} value={t.id}>{t.name}</option>)}<option value="none">من غير فريق</option></select></label>
        <label className="f">الموظف<select value={emp} onChange={(e) => setEmp(e.target.value)}>
          <option value="">كل الموظفين</option>{people.map((e) => <option key={e.id} value={e.id}>{e.full_name}</option>)}</select></label>
      </div>
      <div className="muted small">ملف Excel فيه صفحتين: ملخص لكل موظف، و«يوم بيوم» بميعاد الحضور والانصراف.</div>
      {(bad || err) && <div className="err">{bad || err}</div>}
      <button className="btn primary" disabled={busy || !!bad} onClick={go}>{busy ? 'بيجهّز الشيت…' : 'نزّل Excel'}</button>
    </Modal>
  );
}
