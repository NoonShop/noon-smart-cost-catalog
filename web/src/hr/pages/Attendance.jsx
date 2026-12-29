import React, { useMemo, useState } from 'react';
import { supabase, audit } from '../lib/supabase.js';
import { employeePeriod, findEmployee, deviceName } from '../lib/data.js';
import { periodFor, periodByKey, addDays } from '../lib/engine.js';
import PeriodPicker from '../components/PeriodPicker.jsx';
import AttendanceSheet from '../components/AttendanceSheet.jsx';
import { parseFile } from '../lib/sheet.js';
import { dayLabel, timeLabel, ago, periodLabel, money, num } from '../lib/format.js';
import { DayStatus, dayEffect, toast } from '../components/ui.jsx';
import { bucket } from '../lib/info.js';
import { ExceptionButton } from '../components/DayActions.jsx';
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

const WEEK_NAMES = ['الأحد', 'الاتنين', 'التلات', 'الأربع', 'الخميس', 'الجمعة', 'السبت'];
const weekStart = (date) => { const dow = new Date(`${date}T00:00:00Z`).getUTCDay(); return addDays(date, -((dow + 1) % 7)); };   // الأسبوع بيبدأ السبت
const workedMin = (d) => (d && d.in != null && d.out != null && d.out > d.in ? d.out - d.in : 0);
const hours = (min) => (min ? `${Math.floor(min / 60)}:${String(min % 60).padStart(2, '0')}` : '—');

// أيام الموظف في أي مدة (كل يوم بيتحسب جوه فترة المرتب بتاعته عشان المسموح بيه في الشهر)
function useDays(ctx, list, dates) {
  return useMemo(() => {
    const out = new Map();
    for (const e of list) {
      const cache = {}; const m = {};
      for (const date of dates) {
        const per = periodFor(date, ctx.settings.payroll_start_day);
        cache[per.key] ||= employeePeriod(ctx, e, per).days;
        m[date] = cache[per.key].find((x) => x.date === date);
      }
      out.set(e.id, m);
    }
    return out;
  }, [ctx, list, dates]);
}

function WeekView({ ctx, list, date, onDay }) {
  const start = weekStart(date);
  const dates = useMemo(() => Array.from({ length: 7 }, (_, k) => addDays(start, k)), [start]);
  const days = useDays(ctx, list, dates);
  return (
    <div className="scroll"><table className="t att-week">
      <thead><tr><th scope="col">الموظف</th>{dates.map((d, k) => <th scope="col" key={d}>{WEEK_NAMES[(k + 6) % 7]}<div className="muted small">{d.slice(8)}/{d.slice(5, 7)}</div></th>)}
        <th scope="col">ساعات</th><th scope="col">تأخير</th><th scope="col">غياب</th></tr></thead>
      <tbody>{list.map((e) => {
        const m = days.get(e.id) || {};
        const ds = dates.map((d) => m[d]).filter(Boolean);
        return (
          <tr key={e.id}>
            <th scope="row"><a href={`#/hr/employee/${e.id}`}>{e.full_name}</a></th>
            {dates.map((dt) => { const d = m[dt]; return (
              <td key={dt} className={d && d.date <= ctx.today ? 'click' : ''} onClick={() => d && d.date <= ctx.today && onDay({ e, d })}>
                {!d || d.date > ctx.today ? <span className="muted">—</span> : <>
                  <DayStatus d={d} />
                  {(d.in != null || d.out != null) && <div className="small">{timeLabel(d.in)} – {timeLabel(d.out)}</div>}
                </>}
              </td>); })}
            <td>{hours(ds.reduce((a, d) => a + workedMin(d), 0))}</td>
            <td className={ds.some((d) => d.lateMin && !d.flags.includes('في السماح')) ? 'amber' : 'muted'}>{ds.filter((d) => d.lateMin && !d.flags.includes('في السماح')).length || '—'}</td>
            <td className={ds.some((d) => d.status === 'absent') ? 'red' : 'muted'}>{ds.filter((d) => d.status === 'absent').length || '—'}</td>
          </tr>
        );
      })}</tbody>
    </table></div>
  );
}

function MonthView({ ctx, list, periodKey }) {
  const rows = useMemo(() => list.map((e) => {
    const r = employeePeriod(ctx, e, periodByKey(periodKey, ctx.settings.payroll_start_day));
    const past = r.days.filter((d) => d.date <= ctx.today);
    return { e, t: r.totals, m: r.money, worked: past.reduce((a, d) => a + workedMin(d), 0), lateMin: past.reduce((a, d) => a + (d.flags.includes('في السماح') ? 0 : d.lateMin || 0), 0) };
  }), [ctx, list, periodKey]);
  return (
    <div className="scroll"><table className="t">
      <thead><tr><th scope="col">الموظف</th><th scope="col">حضر</th><th scope="col">غياب</th><th scope="col">تأخير</th><th scope="col">دقايق التأخير</th><th scope="col">إجازات</th>
        <th scope="col">بصمة ناقصة</th><th scope="col">أذونات</th><th scope="col">ساعات الشغل</th><th scope="col">أيام جزاء</th><th scope="col">الخصومات</th></tr></thead>
      <tbody>{rows.map(({ e, t, m, worked, lateMin }) => {
        const ded = m.absence + m.late + m.penalties + m.otherDeductions;
        return (
          <tr key={e.id} className="click" onClick={() => { location.hash = `#/hr/employee/${e.id}`; }}>
            <th scope="row">{e.full_name}</th>
            <td>{t.present}</td><td className={t.absent ? 'red' : ''}>{t.absent}</td><td className={t.late ? 'amber' : ''}>{t.late}</td><td>{lateMin || '—'}</td>
            <td>{t.leave + t.sick}</td><td className={t.missing ? 'amber' : ''}>{t.missing}</td><td>{t.permissions}</td><td>{hours(worked)}</td>
            <td className={t.penaltyDays ? 'red' : ''}>{num(t.penaltyDays)}</td><td className={ded ? 'red' : 'muted'}>{ded ? `- ${money(ded)}` : '—'}</td>
          </tr>
        );
      })}</tbody>
    </table></div>
  );
}

export default function Attendance({ me, ctx, reload, query }) {
  const [date, setDate] = useState(query.get('d') || ctx.today);
  const [view, setView] = useState(query.get('v') || 'day');
  const [team, setTeam] = useState(''); const [st, setSt] = useState(query.get('s') || '');
  const cur = periodFor(ctx.today, ctx.settings.payroll_start_day).key;
  const [pkey, setPkey] = useState(cur);
  const [open, setOpen] = useState(null); const [sheet, setSheet] = useState(false);
  const list = useMemo(() => ctx.employees.filter((e) => e.active && (!team || (team === 'none' ? !e.team_id : e.team_id === +team))), [ctx, team]);
  const rows = useMemo(() => {
    if (view !== 'day') return [];
    const period = periodFor(date, ctx.settings.payroll_start_day);
    return list.map((e) => ({ e, d: employeePeriod(ctx, e, period).days.find((x) => x.date === date) }));
  }, [ctx, date, list, view]);
  const F = [['here', 'حاضر'], ['late', 'متأخر'], ['absent', 'غايب'], ['notYet', 'لسه ماحضرش'], ['leave', 'إجازة'], ['ontime', 'في ميعاده'], ['off', 'راحة'], ['noPunch', 'مش على البصمة']];
  const is = (d, k) => { const b = bucket(d); return k === 'here' ? b === 'late' || b === 'ontime' : b === k; };
  const count = (k) => rows.filter((r) => r.d && is(r.d, k)).length;
  const shown = st ? rows.filter((r) => r.d && is(r.d, st)) : rows;
  const step = view === 'week' ? 7 : 1;
  return (
    <div className="page">
      <div className="between">
        <h1>الحضور</h1>
        <div style={{ display: 'flex', gap: 8, alignItems: 'center', flexWrap: 'wrap' }}>
          <div className="pills">{[['day', 'يومي'], ['week', 'أسبوعي'], ['month', 'شهري']].map(([k, l]) => <button key={k} className={`pill ${view === k ? 'on' : ''}`} onClick={() => setView(k)}>{l}</button>)}</div>
          {ctx.teams?.length > 0 && <select className="in" style={{ width: 150 }} value={team} onChange={(e) => setTeam(e.target.value)} aria-label="الفريق">
            <option value="">كل الفرق</option>{ctx.teams.filter((t) => t.active).map((t) => <option key={t.id} value={t.id}>{t.name}</option>)}<option value="none">من غير فريق</option>
          </select>}
          {view === 'month' ? <PeriodPicker value={pkey} onChange={setPkey} startDay={ctx.settings.payroll_start_day} max={cur} /> : <>
            <button className="btn sm" onClick={() => setDate(addDays(date, -step))} aria-label="اللي قبله">›</button>
            <input type="date" className="in" style={{ width: 170 }} value={date} max={ctx.today} onChange={(e) => setDate(e.target.value)} />
            <button className="btn sm" disabled={addDays(view === 'week' ? weekStart(date) : date, step) > ctx.today} onClick={() => setDate(addDays(date, step) > ctx.today ? ctx.today : addDays(date, step))} aria-label="اللي بعده">‹</button>
          </>}
          <button className="btn sm" onClick={reload}>تحديث</button>
          <button className="btn sm primary" onClick={() => setSheet(true)}>نزّل شيت Excel</button>
        </div>
      </div>
      <div className="row">
        <div className="grow2 card flat">
          {view === 'day' && <>
          <div style={{ padding: '14px 16px 0' }}><h2>{dayLabel(date)}</h2><div className="muted small">لو مش عاوز تخصم من حد، دوس «استثناء» قدامه واكتب السبب. ودوس على الموظف نفسه تضيف بصمة ناقصة.</div>
            <div className="pills" style={{ margin: '12px 0' }}><button className={`pill ${st ? '' : 'on'}`} onClick={() => setSt('')}>الكل ({rows.length})</button>{F.filter(([k]) => count(k) || st === k).map(([k, l]) => <button key={k} className={`pill ${st === k ? 'on' : ''}`} onClick={() => setSt(st === k ? '' : k)}>{l} ({count(k)})</button>)}</div></div>
          <div className="scroll"><table className="t">
            <thead><tr><th scope="col">الموظف</th><th scope="col">حضور</th><th scope="col">انصراف</th><th scope="col">ساعات</th><th scope="col">الحالة</th><th scope="col">الأثر</th><th scope="col">ملاحظات</th><th scope="col"></th></tr></thead>
            <tbody>{shown.map(({ e, d }) => d && (
              <tr key={e.id} className="click" onClick={() => setOpen({ e, d })}>
                <th scope="row" style={{ fontWeight: 600 }}>{e.full_name}</th>
                <td>{timeLabel(d.in)}</td><td>{timeLabel(d.out)}</td><td>{hours(workedMin(d))}</td><td><DayStatus d={d} /></td>
                <td className={d.deductDays || d.penaltyDays ? 'red' : 'muted'}>{dayEffect(d) || '—'}</td>
                <td className="muted">{[d.note, ...d.flags.filter((f) => f !== 'في السماح')].filter(Boolean).join(' · ')}</td>
                <td><ExceptionButton d={d} emp={e} ctx={ctx} me={me} reload={reload} /></td>
              </tr>
            ))}</tbody>
          </table>{st && !shown.length && <div className="empty">محدش في الحالة دي يوم {dayLabel(date)}</div>}</div>
          </>}
          {view === 'week' && <>
            <div style={{ padding: '14px 16px 0' }}><h2>أسبوع {dayLabel(weekStart(date), false)} – {dayLabel(addDays(weekStart(date), 6), false)}</h2><div className="muted small">دوس على أي يوم تضيف بصمة أو تعمل استثناء، وعلى الاسم تفتح الموظف.</div></div>
            <WeekView ctx={ctx} list={list} date={date} onDay={setOpen} />
          </>}
          {view === 'month' && <>
            <div style={{ padding: '14px 16px 0' }}><h2>فترة المرتب {periodLabel(pkey)}</h2><div className="muted small">ملخص كل موظف لحد النهارده. دوس على أي موظف تشوف أيامه.</div></div>
            <MonthView ctx={ctx} list={list} periodKey={pkey} />
          </>}
          {list.length === 0 && <div className="empty">مفيش موظفين هنا.</div>}
        </div>
        {view === 'day' && <div className="grow stack" style={{ gap: 16 }}>
          <Upload ctx={ctx} me={me} reload={reload} />
          <DeviceLink ctx={ctx} reload={reload} />
        </div>}
      </div>
      {sheet && <AttendanceSheet ctx={ctx} team={team} onClose={() => setSheet(false)} />}
      {open && <DayModal d={open.d} emp={open.e} ctx={ctx} me={me} reload={reload} onClose={() => setOpen(null)} />}
    </div>
  );
}
