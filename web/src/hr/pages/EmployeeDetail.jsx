import React, { useMemo, useState } from 'react';
import { supabase, audit } from '../lib/supabase.js';
import { DatedSchedules } from './Shifts.jsx';
import { employeePeriod, empPin, punchBelongs, teamName, scheduleOf } from '../lib/data.js';
import { periodFor, periodByKey, addDays, toMin } from '../lib/engine.js';
import { dayLabel, money, num, timeLabel } from '../lib/format.js';
import { DaysTable, Modal, toast, dayEffect } from '../components/ui.jsx';
import PeriodPicker from '../components/PeriodPicker.jsx';
import { useEmpData, ProfileBody } from './EmpHome.jsx';
import { EmployeeForm, useLinks } from './Employees.jsx';
import { PaySlip } from './MyPay.jsx';
import { LoansBox, DocumentsBox, SettlementModal, printPayslip } from '../components/PayExtras.jsx';
import AssetsBox, { openAssets } from '../components/AssetsBox.jsx';
import { ExceptionButton } from '../components/DayActions.jsx';
import InfoBox from '../components/InfoBox.jsx';
import { ServiceCard } from '../components/ServiceBits.jsx';
import { ReviewView } from './Reviews.jsx';
import { TRAINING_STATUS } from './Trainings.jsx';
import { infoOf, missingOf } from '../lib/info.js';
import { LettersList } from './Forms.jsx';
import { AuditList } from './AuditLog.jsx';

export const ADJ_LABELS = { overtime: 'أوفرتايم', commission: 'عمولة', bonus: 'مكافأة', penalty: 'جزاء', deduction: 'خصم', expense: 'مصروفات راجعاله' };

// إجازة رسمية اتاخدت في يوم تاني (للموظف ده بس)
function HolidaySwap({ d, emp, ctx, me, reload, onClose }) {
  const mine = (ctx.swaps || []).filter((w) => w.employee_id === emp.id);
  const cur = mine.find((w) => w.holiday_day === d.date || w.taken_on === d.date);
  const nameOf = (day) => ctx.holidays.find((h) => h.day === day)?.name || 'إجازة رسمية';
  const isHoliday = ctx.holidays.some((h) => h.day === d.date);
  const near = ctx.holidays.filter((h) => h.day !== d.date && h.day >= addDays(d.date, -90) && h.day <= addDays(d.date, 90) && !mine.some((w) => w.holiday_day === h.day));
  const [other, setOther] = useState(isHoliday ? '' : near.filter((h) => h.day < d.date).pop()?.day || near[0]?.day || '');
  async function save() {
    if (!other) return toast(isHoliday ? 'اختار اليوم اللي أخده بدالها' : 'اختار الإجازة');
    const row = { employee_id: emp.id, holiday_day: isHoliday ? d.date : other, taken_on: isHoliday ? other : d.date, created_by: me.id };
    const { error } = await supabase.from('hr_holiday_swaps').insert(row);
    if (error) return toast(/duplicate/.test(error.message) ? 'الإجازة دي أو اليوم ده متسجل ليه بدل قبل كده' : error.message);
    toast('اتسجل البدل'); await reload(); onClose();
  }
  async function del() {
    const { error } = await supabase.from('hr_holiday_swaps').delete().eq('id', cur.id);
    if (error) return toast(error.message); toast('اتشال البدل'); await reload(); onClose();
  }
  if (cur) return <><h3>بدل إجازة رسمية</h3><div className="between"><span>{nameOf(cur.holiday_day)} ({dayLabel(cur.holiday_day)}) اتاخدت يوم {dayLabel(cur.taken_on)}</span><button className="btn sm danger" onClick={del}>شيل البدل</button></div></>;
  if (!isHoliday && !near.length) return null;
  return (
    <>
      <h3>{isHoliday ? `${nameOf(d.date)}: اشتغل فيها وأخد يوم تاني؟` : 'اليوم ده بدل إجازة رسمية؟'}</h3>
      <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', alignItems: 'end' }}>
        {isHoliday ? <label className="f">أخدها يوم<input type="date" value={other} onChange={(e) => setOther(e.target.value)} /></label>
          : <label className="f">بدل<select value={other} onChange={(e) => setOther(e.target.value)}>{near.map((h) => <option key={h.day} value={h.day}>{h.name} ({dayLabel(h.day)})</option>)}</select></label>}
        <button className="btn" onClick={save}>أيوه، بدلها</button>
      </div>
      <div className="muted small">{isHoliday ? 'يوم الإجازة هيتحسب يوم شغل عادي، واليوم التاني إجازة.' : 'اليوم ده هيتحسب إجازة رسمية، ويوم الإجازة نفسه يوم شغل عادي ليه.'}</div>
    </>
  );
}

export function DayModal({ d, emp, ctx, me, reload, onClose }) {
  const ex = d.exception;
  const [reason, setReason] = useState(ex?.reason || ctx.settings.exception_reasons[0] || 'ظرف طارئ');
  const [wd, setWd] = useState(ex ? ex.waive_deduction : true);
  const [wb, setWb] = useState(ex ? ex.waive_balance : true);
  const [note, setNote] = useState(ex?.note || '');
  const [tin, setTin] = useState(''); const [tout, setTout] = useState('');
  const did = empPin(emp);
  // البصمة بعد نص الليل لحد الحد المسموح بتتعرض في اليوم اللي اتحسبت عليه
  const cut = scheduleOf(ctx, emp, d.date).nightCut; const prevCut = scheduleOf(ctx, emp, addDays(d.date, -1)).nightCut; const next = addDays(d.date, 1);
  const at = (p) => +p.punched_at.slice(11, 13) * 60 + +p.punched_at.slice(14, 16);
  const dayPunches = ctx.punches.filter((p) => punchBelongs(emp, p)
    && ((p.punched_at.startsWith(d.date) && !(prevCut != null && at(p) <= prevCut)) || (cut != null && p.punched_at.startsWith(next) && at(p) <= cut)));
  const outNext = cut != null && tout && toMin(tout) <= cut;
  async function saveEx() {
    const row = { employee_id: emp.id, day: d.date, reason, waive_deduction: wd, waive_balance: wb, note: note || null, created_by: me.id };
    const { error } = await supabase.from('hr_exceptions').upsert(row, { onConflict: 'employee_id,day' });
    if (error) return toast(error.message);
    await audit(me.id, 'exception_set', row); toast('اتحفظ الاستثناء'); await reload(); onClose();
  }
  async function delEx() {
    const { error } = await supabase.from('hr_exceptions').delete().eq('id', ex.id);
    if (error) return toast(error.message);
    await audit(me.id, 'exception_delete', { id: ex.id, day: d.date }); toast('اتشال الاستثناء'); await reload(); onClose();
  }
  async function addPunches() {
    const rows = [[tin, d.date], [tout, outNext ? next : d.date]].filter(([t]) => t).map(([t, day]) => ({ device_sn: emp.device_sn || '', device_user_id: did, punched_at: `${day}T${t}:00`, source: 'manual', created_by: me.id, note: 'تصحيح يدوي' }));
    if (!rows.length) return;
    const { error } = await supabase.from('hr_punches').upsert(rows, { onConflict: 'device_sn,device_user_id,punched_at', ignoreDuplicates: true });
    if (error) return toast(error.message);
    await audit(me.id, 'manual_punch', { employee_id: emp.id, rows }); toast('اتضافت البصمة'); await reload(); onClose();
  }
  async function delPunch(p) {
    const { error } = await supabase.from('hr_punches').delete().eq('id', p.id);
    if (error) return toast(error.message);
    await audit(me.id, 'punch_delete', p); toast('اتمسحت'); await reload(); onClose();
  }
  return (
    <Modal title={`${emp.full_name} · ${dayLabel(d.date)}`} onClose={onClose}>
      <div className="muted">{dayEffect(d) || 'مفيش أثر على المرتب'}{d.flags.length ? ` · ${d.flags.join('، ')}` : ''}</div>
      <h3>البصمات</h3>
      {dayPunches.length === 0 && <div className="muted">مفيش بصمات اليوم ده.</div>}
      {dayPunches.map((p) => (
        <div key={p.id} className="between"><span>{timeLabel(at(p) + (p.punched_at.startsWith(next) ? 1440 : 0))} <span className="muted small">({p.source === 'device' ? 'الجهاز' : p.source === 'upload' ? 'شيت' : 'يدوي'})</span></span>
          <button className="btn sm danger" onClick={() => delPunch(p)}>امسح</button></div>
      ))}
      <div className="grid3">
        <label className="f">ضيف حضور<input type="time" value={tin} onChange={(e) => setTin(e.target.value)} /></label>
        <label className="f">ضيف انصراف<input type="time" value={tout} onChange={(e) => setTout(e.target.value)} /></label>
      </div>
      {outNext && <div className="muted small">هتتسجل {dayLabel(next)} الفجر وتتحسب انصراف اليوم ده.</div>}
      <button className="btn" onClick={addPunches} disabled={!tin && !tout}>ضيف البصمة</button>
      <HolidaySwap d={d} emp={emp} ctx={ctx} me={me} reload={reload} onClose={onClose} />
      <h3>استثناء لليوم ده</h3>
      <label className="f">السبب<select value={reason} onChange={(e) => setReason(e.target.value)}>{ctx.settings.exception_reasons.map((r) => <option key={r}>{r}</option>)}</select></label>
      <label className="check"><input type="checkbox" checked={wd} onChange={(e) => setWd(e.target.checked)} /> مايتخصمش من المرتب</label>
      <label className="check"><input type="checkbox" checked={wb} onChange={(e) => setWb(e.target.checked)} /> مايتنقصش من الرصيد السنوي</label>
      <label className="f">ملاحظة<input value={note} onChange={(e) => setNote(e.target.value)} /></label>
      <div style={{ display: 'flex', gap: 8 }}>
        <button className="btn primary" onClick={saveEx}>احفظ الاستثناء</button>
        {ex && <button className="btn danger" onClick={delEx}>شيل الاستثناء</button>}
      </div>
    </Modal>
  );
}

export function AdjustmentsBox({ emp, ctx, me, reload, periodKey }) {
  const [kind, setKind] = useState('overtime'); const [amount, setAmount] = useState(''); const [days, setDays] = useState(''); const [note, setNote] = useState('');
  const list = ctx.adjustments.filter((a) => a.employee_id === emp.id && a.period_key === periodKey);
  async function add() {
    if (!amount && !days) return toast('اكتب مبلغ أو عدد أيام');
    const row = { employee_id: emp.id, period_key: periodKey, kind, amount: +amount || 0, days: +days || 0, note: note || null, created_by: me.id };
    const { error } = await supabase.from('hr_adjustments').insert(row);
    if (error) return toast(error.message);
    await audit(me.id, 'adjustment_add', row); setAmount(''); setDays(''); setNote(''); toast('اتضاف'); reload();
  }
  async function del(a) {
    const { error } = await supabase.from('hr_adjustments').delete().eq('id', a.id);
    if (error) return toast(error.message);
    await audit(me.id, 'adjustment_delete', a); reload();
  }
  return (
    <div className="stack">
      {list.map((a) => (
        <div key={a.id} className="between"><span><span className={`chip ${['penalty', 'deduction'].includes(a.kind) ? 'c-red' : 'c-green'}`}>{ADJ_LABELS[a.kind]}</span> {a.amount ? `${money(a.amount)} ج.م` : ''}{a.days ? ` ${num(a.days)} يوم` : ''} <span className="muted small">{a.note}</span></span>
          <button className="btn sm danger" onClick={() => del(a)}>امسح</button></div>
      ))}
      <div className="grid3">
        <label className="f">النوع<select value={kind} onChange={(e) => setKind(e.target.value)}>{Object.entries(ADJ_LABELS).map(([k, l]) => <option key={k} value={k}>{l}</option>)}</select></label>
        <label className="f">المبلغ (ج.م)<input type="number" value={amount} onChange={(e) => setAmount(e.target.value)} /></label>
        <label className="f">أو بالأيام<input type="number" step="0.25" value={days} onChange={(e) => setDays(e.target.value)} /></label>
      </div>
      <label className="f">السبب<input value={note} onChange={(e) => setNote(e.target.value)} /></label>
      <button className="btn" style={{ alignSelf: 'flex-start' }} onClick={add}>ضيف</button>
    </div>
  );
}

export default function EmployeeDetail(props) {
  const emp = props.ctx.employees.find((e) => e.id === props.param);
  if (!emp) return <div className="page"><div className="empty">الموظف مش موجود</div></div>;
  return <Detail key={emp.id} {...props} emp={emp} />;
}

// كل اللي متربط بالموظف في مكان واحد: فريقه، حسابه، مشتري نون، أقسام المهام، المراقبة
function LinksCard({ ctx, emp, link }) {
  const team = ctx.teams?.find((t) => t.id === emp.team_id);
  const row = (label, value) => <div className="between"><span className="muted">{label}</span><span>{value}</span></div>;
  return (
    <div className="card">
      <h3>ملفه</h3>
      {row('الفريق', team ? team.name : <span className="amber">من غير فريق</span>)}
      {row('اسمه في Odoo', emp.odoo_name ? <span dir="auto">{emp.odoo_name}{team?.code === 'noon' ? (link?.buyer_linked ? <span className="chip c-green" style={{ marginInlineStart: 6 }}>مشتري نون</span> : <span className="chip c-amber" style={{ marginInlineStart: 6 }}>هيتربط في أول تحديث من Odoo</span>) : null}</span> : '—')}
      {row('حسابه على الموقع', !emp.profile_id ? <span className="muted">مالوش حساب</span> : !link ? '…' : link.account_active ? ({ admin: 'مدير', editor: 'محرر', viewer: 'موظف' }[link.role]) : <span className="amber">مستني تفعيل</span>)}
      {emp.profile_id && row('أقسام المهام', link?.sections?.length ? link.sections.join('، ') : <a href="#/team">مش في أي قسم</a>)}
      {emp.profile_id && row('متابعة الأجهزة', link?.monitored ? <a href="#/monitor">متابَع</a> : <span className="muted">مش متابَع</span>)}
      {row('البصمة', emp.device_sn || emp.device_user_id || emp.code ? `رقم ${empPin(emp)}${emp.device_sn ? ` · ${ctx.devices.find((d) => d.serial === emp.device_sn)?.name || emp.device_sn}` : ''}` : '—')}
    </div>
  );
}

// طلبات الخدمات والتقييمات والتدريب بتاعته
function MoreTab({ ctx, emp, reload }) {
  const mine = (l) => (l || []).filter((x) => x.employee_id === emp.id); const sv = mine(ctx.services); const rv = mine(ctx.reviews); const tr = mine(ctx.trainings);
  return (
    <div className="stack" style={{ gap: 12 }}>
      <div className="between"><h3>السلف والمصروفات والشهادات</h3><a className="btn sm" href="#/hr/services">كل الطلبات</a></div>
      {!sv.length && <div className="muted">مفيش طلبات.</div>}{sv.map((s) => <ServiceCard key={s.id} s={s} ctx={ctx} reload={reload} />)}
      <div className="between"><h3>التقييمات</h3><a className="btn sm" href="#/hr/reviews">تقييم الأداء</a></div>
      {!rv.length && <div className="muted">لسه مااتقيّمش.</div>}{rv.map((r) => <div key={r.id}><ReviewView r={r} />{r.status === 'draft' && <span className="chip c-gray">مسودة</span>}</div>)}
      <div className="between"><h3>التدريب</h3><a className="btn sm" href="#/hr/training">التدريب</a></div>
      {!tr.length && <div className="muted">مفيش تدريبات.</div>}{tr.map((t) => <div key={t.id} className="between"><span>{t.title} <span className="muted small">{dayLabel(t.start_on, false)}</span></span><span className={`chip ${TRAINING_STATUS[t.status][1]}`}>{TRAINING_STATUS[t.status][0]}</span></div>)}
    </div>
  );
}

function Detail({ me, ctx, reload, emp, query }) {
  const [links, reloadLinks] = useLinks(true);
  const reloadAll = async () => { await reload(); reloadLinks(); };
  const cur = periodFor(ctx.today, ctx.settings.payroll_start_day).key;
  const [key, setKey] = useState(cur);
  const [tab, setTab] = useState(query?.get('t') || 'att');
  const [day, setDay] = useState(null);
  const [edit, setEdit] = useState(false);
  const [settle, setSettle] = useState(false);
  const data = useEmpData(ctx, emp);
  const per = useMemo(() => employeePeriod(ctx, emp, periodByKey(key, ctx.settings.payroll_start_day)), [ctx, emp, key]);
  const exList = ctx.exceptions.filter((x) => x.employee_id === emp.id).sort((a, b) => (a.day < b.day ? 1 : -1));
  return (
    <div className="page">
      <div className="between">
        <div className="stack" style={{ gap: 2 }}><h1>{emp.full_name}</h1><span className="muted">{emp.code ? `كود ${emp.code}` : 'مالوش كود'}{teamName(ctx, emp.team_id) ? ` · فريق ${teamName(ctx, emp.team_id)}` : ''}{emp.department ? ` · ${emp.department}` : ''}{emp.job_title ? ` · ${emp.job_title}` : ''}{emp.phone ? ` · ${emp.phone}` : ''}</span></div>
        <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
          <a className="btn" href={`#/hr/request/${emp.id}`}>+ طلب باسمه</a>
          {emp.active && <button className="btn" onClick={() => setSettle(true)}>تسوية نهاية الخدمة</button>}
          <button className="btn primary" onClick={() => setEdit(true)}>تعديل البيانات</button>
        </div>
      </div>
      <div className="row">
        <div className="grow stack" style={{ gap: 16 }}>
          <LinksCard ctx={ctx} emp={emp} link={links[emp.id]} />
          <ProfileBody ctx={ctx} emp={emp} data={data} reload={reload} canCancel={false} overlap={false} />
        </div>
        <div className="grow2 card">
          <div className="between"><div className="tabs">
            {[['att', 'الحضور'], ['pay', 'المرتب'], ['info', missingOf(ctx, emp).missing.length ? `البيانات (${missingOf(ctx, emp).pct}%)` : 'البيانات'], ['loans', `السُلف (${(ctx.loans || []).filter((l) => l.employee_id === emp.id && !l.closed).length})`], ['assets', `العهدة (${openAssets(ctx, emp.id).length})`], ['docs', `الملفات (${(ctx.documents || []).filter((d) => d.employee_id === emp.id).length})`], ['letters', `الخطابات (${(ctx.letters || []).filter((l) => l.employee_id === emp.id).length})`], ['sched', 'المواعيد'], ['ex', `الاستثناءات (${exList.length})`], ['more', 'الطلبات والتقييم'], ['log', 'السجل']].map(([k, l]) => <button key={k} className={tab === k ? 'on' : ''} onClick={() => setTab(k)}>{l}</button>)}
          </div><PeriodPicker value={key} onChange={setKey} startDay={ctx.settings.payroll_start_day} max={cur} /></div>
          {tab === 'att' && <><div className="muted small">لو مش عاوز تخصم يوم، دوس «استثناء» قدامه. ودوس على اليوم نفسه تضيف بصمة.</div><DaysTable days={per.days} onDay={setDay} action={(d) => <ExceptionButton d={d} emp={emp} ctx={ctx} me={me} reload={reload} />} /></>}
          {tab === 'pay' && <><PaySlip line={per.money} st={per.statutoryLines} al={per.allowanceLines} />
            <button className="btn sm" style={{ alignSelf: 'flex-start' }} onClick={() => printPayslip(emp, key, { ...per.money, statutory_lines: per.statutoryLines, allowance_lines: per.allowanceLines }, ctx.settings.company_name)}>قسيمة PDF</button><h3>أوفرتايم وعمولات وجزاءات الفترة دي</h3><AdjustmentsBox emp={emp} ctx={ctx} me={me} reload={reload} periodKey={key} /></>}
          {tab === 'loans' && <LoansBox emp={emp} ctx={ctx} me={me} reload={reload} />}
          {tab === 'docs' && <DocumentsBox emp={emp} ctx={ctx} me={me} reload={reload} />}
          {tab === 'letters' && <><LettersList ctx={ctx} emp={emp} reload={reload} me={me} /><a className="btn sm" style={{ alignSelf: 'flex-start' }} href={`#/hr/forms?e=${emp.id}`}>اكتب خطاب أو اطبع نموذج</a></>}
          {tab === 'assets' && <AssetsBox ctx={ctx} emp={emp} reload={reload} />}
          {tab === 'sched' && <><div className="muted small">مواعيده القديمة والمؤقتة. لتغيير مواعيده دوس «تعديل البيانات» واختار من يوم إيه.</div><DatedSchedules ctx={ctx} me={me} reload={reload} emp={emp} /></>}
          {tab === 'info' && <InfoBox key={infoOf(ctx, emp.id).updated_at || 'new'} ctx={ctx} emp={emp} reload={reload} />}
          {tab === 'more' && <MoreTab ctx={ctx} emp={emp} reload={reload} />}
          {tab === 'log' && <AuditList ctx={ctx} employeeId={emp.id} limit={50} />}
          {tab === 'ex' && (
            <div className="stack">
              {exList.length === 0 && <div className="muted">مفيش استثناءات. تقدر تعمل واحد من تبويب الحضور.</div>}
              {exList.map((x) => <div key={x.id} className="between"><span><b>{dayLabel(x.day)}</b> · {x.reason}{x.note ? ` · ${x.note}` : ''}</span><span className="muted small">{x.waive_deduction ? 'من غير خصم' : ''}{x.waive_deduction && x.waive_balance ? ' · ' : ''}{x.waive_balance ? 'من غير رصيد' : ''}</span></div>)}
            </div>
          )}
        </div>
      </div>
      {day && <DayModal d={day} emp={emp} ctx={ctx} me={me} reload={reload} onClose={() => setDay(null)} />}
      {settle && <SettlementModal emp={emp} ctx={ctx} me={me} reload={reload} onClose={() => setSettle(false)} />}
      {edit && <EmployeeForm emp={emp} ctx={ctx} me={me} reload={reloadAll} link={links[emp.id]} onClose={() => setEdit(false)} />}
    </div>
  );
}
