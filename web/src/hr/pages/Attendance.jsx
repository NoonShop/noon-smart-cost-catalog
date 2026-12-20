import React, { useMemo, useState } from 'react';
import { supabase, audit } from '../lib/supabase.js';
import { employeePeriod, findEmployee, deviceName } from '../lib/data.js';
import { periodFor, addDays } from '../lib/engine.js';
import { parseFile } from '../lib/sheet.js';
import { dayLabel, timeLabel, ago } from '../lib/format.js';
import { DayStatus, dayEffect, toast } from '../components/ui.jsx';
import { DayModal } from './EmployeeDetail.jsx';

function Upload({ ctx, me, reload }) {
  const [file, setFile] = useState(null); const [order, setOrder] = useState('ymd');
  const [res, setRes] = useState(null); const [busy, setBusy] = useState(false);
  const [dev, setDev] = useState(ctx.devices[0]?.serial || '');
  async function read(f, o) {
    if (!f) return;
    try { setRes(await parseFile(f, o)); } catch (e) { toast('مش قادر أقرا الملف: ' + e.message); setRes(null); }
  }
  async function save() {
    setBusy(true);
    try {
      const rows = res.rows.map((r) => ({ ...r, device_sn: dev, source: 'upload', created_by: me.id }));
      for (let i = 0; i < rows.length; i += 500) {
        const { error } = await supabase.from('hr_punches').upsert(rows.slice(i, i + 500), { onConflict: 'device_sn,device_user_id,punched_at', ignoreDuplicates: true });
        if (error) throw error;
      }
      await audit(me.id, 'upload_sheet', { file: file.name, rows: rows.length, device: dev });
      toast(`اترفعت ${rows.length} بصمة (المتكرر اتجاهل)`); setFile(null); setRes(null); await reload();
    } catch (e) { toast(e.message); } finally { setBusy(false); }
  }
  const unknown = res ? [...new Set(res.rows.filter((r) => !findEmployee(ctx, dev, r.device_user_id)).map((r) => r.device_user_id))] : [];
  const range = res?.rows.length ? [res.rows.reduce((a, r) => (r.punched_at < a ? r.punched_at : a), '9'), res.rows.reduce((a, r) => (r.punched_at > a ? r.punched_at : a), '0')] : null;
  return (
    <div className="card">
      <h2>ارفع شيت البصمة</h2>
      <div className="muted small">Excel أو CSV من برنامج البصمة، أو ملف attlog.dat من الـ USB. البصمات المتكررة بتتجاهل، فعادي ترفع نفس الفترة أكتر من مرة.</div>
      <div className="grid2">
        <label className="f">الملف<input type="file" accept=".xlsx,.xls,.csv,.dat,.txt" onChange={(e) => { const f = e.target.files[0]; setFile(f); read(f, order); }} /></label>
        {ctx.devices.length > 0 && <label className="f">الشيت ده من أنهي جهاز؟<select value={dev} onChange={(e) => setDev(e.target.value)}>
          {ctx.devices.map((d) => <option key={d.serial} value={d.serial}>{deviceName(ctx, d.serial)}</option>)}<option value="">من غير جهاز محدد</option>
        </select></label>}
        <label className="f">شكل التاريخ في الملف<select value={order} onChange={(e) => { setOrder(e.target.value); read(file, e.target.value); }}>
          <option value="ymd">سنة-شهر-يوم (2026-12-19)</option><option value="dmy">يوم/شهر/سنة (19/12/2026)</option><option value="mdy">شهر/يوم/سنة (12/19/2026)</option>
        </select></label>
      </div>
      {res && (
        <div className="stack">
          {res.rows.length === 0 ? <div className="err">مالقيتش بصمات في الملف. لازم يكون فيه عمود لرقم الموظف (ID / AC-No / كود) وعمود للوقت.</div> : (
            <>
              <div>لقيت <b>{res.rows.length}</b> بصمة ({res.how}) من {dayLabel(range[0].slice(0, 10))} لـ {dayLabel(range[1].slice(0, 10))}.</div>
              <div className="scroll"><table className="t"><thead><tr><th scope="col">رقم البصمة</th><th scope="col">الموظف</th><th scope="col">الوقت</th></tr></thead>
                <tbody>{res.rows.slice(0, 6).map((r, i) => { const e = findEmployee(ctx, dev, r.device_user_id); return <tr key={i}><td>{r.device_user_id}</td><td>{e?.full_name || <span className="amber">مش متربط</span>}</td><td>{r.punched_at.replace('T', ' ')}</td></tr>; })}</tbody></table></div>
              {unknown.length > 0 && <div className="small amber">أرقام مش متربطة بموظف: {unknown.join('، ')}. هتتحفظ، وتتحسب أول ما تربطها من «أجهزة البصمة».</div>}
              <button className="btn primary" disabled={busy} onClick={save}>{busy ? 'بيرفع…' : 'احفظ البصمات'}</button>
            </>
          )}
        </div>
      )}
    </div>
  );
}

function DeviceLink({ ctx, reload }) {
  const seen = ctx.settings.device_last_seen;
  const ok = seen && Date.now() - new Date(seen).getTime() < 20 * 60000;
  const site = window.location.origin;
  return (
    <div className="card">
      <div className="between"><h2>ربط جهاز البصمة</h2>
        <span className={`chip ${ok ? 'c-green' : seen ? 'c-amber' : 'c-gray'}`}>{ok ? 'متوصل' : seen ? 'مقطوع' : 'لسه ماتربطش'}</span></div>
      <div className="muted small">آخر مرة الجهاز بعت: {ago(seen)}</div>
      <ol style={{ margin: 0, paddingInlineStart: 20, display: 'flex', flexDirection: 'column', gap: 8, fontSize: 14 }}>
        <li>نزّل برنامج الربط على كمبيوتر في المعرض (نفس شبكة جهاز البصمة): <a className="btn sm primary" href="/hr-agent.zip" download>نزّل البرنامج</a></li>
        <li>فك الضغط ودبل كليك على <b>start.bat</b>.</li>
        <li>هيسألك عن رابط الموقع: <code style={{ direction: 'ltr', display: 'inline-block' }}>{site}</code> <button className="btn sm" onClick={() => { navigator.clipboard?.writeText(site); toast('اتنسخ'); }}>انسخ</button></li>
        <li>وعن التوكن: نفس اللي مكتوب في <a href="#/hr/rules">القواعد ← توكن برنامج البصمة</a>.</li>
        <li>وبعدها بيدوّر على أجهزة البصمة لوحده (لو أكتر من جهاز بيسحب منهم كلهم) ويبعت كل البصمات اللي عليهم.</li>
        <li>شغّل <b>install-autostart.bat</b> عشان يفضل شغال لوحده.</li>
        <li>الجهاز اللي فيه Cloud Server (ADMS): Server Address = <code style={{ direction: 'ltr', display: 'inline-block' }}>{window.location.host}</code>، وHTTPS ON.</li>
      </ol>
      <div className="muted small">الحضور بيتسجل من البصمة بس، مش من الدخول على الموقع. ورقم كل موظف على الجهاز لازم يتكتب في بياناته.</div>
      <button className="btn sm" style={{ alignSelf: 'flex-start' }} onClick={reload}>تحديث الحالة</button>
    </div>
  );
}

export default function Attendance({ me, ctx, reload, query }) {
  const [date, setDate] = useState(query.get('d') || ctx.today);
  const [open, setOpen] = useState(null);
  const rows = useMemo(() => {
    const period = periodFor(date, ctx.settings.payroll_start_day);
    return ctx.employees.filter((e) => e.active).map((e) => ({ e, d: employeePeriod(ctx, e, period).days.find((x) => x.date === date) }));
  }, [ctx, date]);
  return (
    <div className="page">
      <div className="between">
        <h1>الحضور</h1>
        <div style={{ display: 'flex', gap: 8, alignItems: 'center', flexWrap: 'wrap' }}>
          <button className="btn sm" onClick={() => setDate(addDays(date, -1))} aria-label="اليوم اللي قبله">›</button>
          <input type="date" className="in" style={{ width: 170 }} value={date} max={ctx.today} onChange={(e) => setDate(e.target.value)} />
          <button className="btn sm" disabled={date >= ctx.today} onClick={() => setDate(addDays(date, 1))} aria-label="اليوم اللي بعده">‹</button>
          <button className="btn sm" onClick={reload}>تحديث</button>
        </div>
      </div>
      <div className="row">
        <div className="grow2 card flat">
          <div style={{ padding: '14px 16px 0' }}><h2>{dayLabel(date)}</h2><div className="muted small">دوس على أي موظف تضيف بصمة ناقصة أو تعمل استثناء.</div></div>
          <div className="scroll"><table className="t">
            <thead><tr><th scope="col">الموظف</th><th scope="col">حضور</th><th scope="col">انصراف</th><th scope="col">الحالة</th><th scope="col">الأثر</th><th scope="col">ملاحظات</th></tr></thead>
            <tbody>{rows.map(({ e, d }) => d && (
              <tr key={e.id} className="click" onClick={() => setOpen({ e, d })}>
                <th scope="row" style={{ fontWeight: 600 }}>{e.full_name}</th>
                <td>{timeLabel(d.in)}</td><td>{timeLabel(d.out)}</td><td><DayStatus d={d} /></td>
                <td className={d.deductDays || d.penaltyDays ? 'red' : 'muted'}>{dayEffect(d) || '—'}</td>
                <td className="muted">{[d.note, ...d.flags.filter((f) => f !== 'في السماح')].filter(Boolean).join(' · ')}</td>
              </tr>
            ))}</tbody>
          </table></div>
        </div>
        <div className="grow stack" style={{ gap: 16 }}>
          <Upload ctx={ctx} me={me} reload={reload} />
          <DeviceLink ctx={ctx} reload={reload} />
        </div>
      </div>
      {open && <DayModal d={open.d} emp={open.e} ctx={ctx} me={me} reload={reload} onClose={() => setOpen(null)} />}
    </div>
  );
}
