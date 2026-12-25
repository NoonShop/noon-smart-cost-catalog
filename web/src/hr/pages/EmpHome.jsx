import React, { useMemo, useState } from 'react';
import { supabase } from '../lib/supabase.js';
import AppSetup from '../components/AppSetup.jsx';
import MyWork from '../components/MyWork.jsx';
import MyAnnouncements from '../components/MyAnnouncements.jsx';
import { openAssets } from '../components/AssetsBox.jsx';
import { MyPolicies } from './MyFile.jsx';
import { missingOf, policyRead } from '../lib/info.js';
import LeaveYearCard from '../components/LeaveYearCard.jsx';
import { employeePeriod, employeeBalance, teamName, scheduleOf } from '../lib/data.js';
import { periodFor, mergeRules, computeDays } from '../lib/engine.js';
import { dayLabel, timeLabel, money, num, periodLabel } from '../lib/format.js';
import { DayStatus, ReqStatus, reqTitle, reqWhen, toast } from '../components/ui.jsx';

export function useEmpData(ctx, emp) {
  return useMemo(() => {
    const period = periodFor(ctx.today, ctx.settings.payroll_start_day);
    const p = employeePeriod(ctx, emp, period);
    const bal = employeeBalance(ctx, emp);
    const todayRec = p.days.find((d) => d.date === ctx.today);
    const rules = mergeRules(ctx.settings.rules);
    // الأذونات الفاضلة هتشيل قد إيه من الخصومات آخر الشهر (لو الشهر خلص يبقى اتشالت خلاص)
    const settled = ctx.today >= period.to ? null : computeDays({ ...p.input, settle: true });
    const willWaive = settled ? settled.reduce((n, d) => n + (d.settledDays || 0), 0) : 0;
    const usedAllowance = p.days.filter((d) => d.counted).length;
    const reqs = ctx.requests.filter((r) => r.employee_id === emp.id);
    return { willWaive, period, ...p, bal, todayRec, rules, usedAllowance, reqs, sch: scheduleOf(ctx, emp, ctx.today) };
  }, [ctx, emp]);
}

export function ProfileBody({ ctx, emp, data, reload, canCancel, overlap = true, afterToday = null }) {
  const { totals, money: m, bal, rules, usedAllowance, reqs, period, todayRec, sch, willWaive } = data;
  const left = Math.max(0, rules.absence.allowance_per_month - usedAllowance);
  async function cancel(r) {
    const { error } = await supabase.from('hr_requests').update({ status: 'cancelled' }).eq('id', r.id);
    if (error) toast(error.message); else { toast('اتلغى الطلب'); reload(); }
  }
  return (
    <div className="emp-body">
      <div className="emp-main">
      <div className={`card${overlap ? ' overlap' : ''}`} style={{ boxShadow: '0 2px 10px rgba(14,59,48,.08)' }}>
        <div className="between"><h3>بصمة النهارده · {dayLabel(ctx.today)}</h3>{todayRec && <DayStatus d={todayRec} />}</div>
        <div className="grid3" style={{ gridTemplateColumns: 'repeat(3,1fr)', textAlign: 'center' }}>
          <div><div className="muted">الحضور</div><div className="bold" style={{ fontSize: 20 }}>{timeLabel(todayRec?.in)}</div></div>
          <div><div className="muted">الانصراف</div><div className="bold" style={{ fontSize: 20 }}>{timeLabel(todayRec?.out)}</div></div>
          <div><div className="muted">التأخير</div><div className="bold" style={{ fontSize: 20 }}>{todayRec?.lateMin ? `${todayRec.lateMin} د` : '—'}</div></div>
        </div>
        <div className="muted small">الحضور بيتسجل من جهاز البصمة بس. مواعيدك: {timeLabel(sch.start)} لـ {timeLabel(sch.end)} · سماح {sch.grace} دقيقة{sch.season ? ` · ${sch.season}` : ''}{rules.flex.enabled && todayRec?.status === 'present' && todayRec.in != null && todayRec.dueOut != null ? <> · <b>انصرافك النهارده من {timeLabel(todayRec.dueOut)}</b></> : null}</div>
      </div>

      {afterToday}
      {canCancel && <LeaveYearCard ctx={ctx} emp={emp} reload={reload} />}
      <div className="grid2">
        <div className="stat"><div className="muted">رصيد الإجازات السنوي</div><div className="v green">{num(bal.remaining)} <small>من {num(bal.entitlement)} يوم</small></div>{bal.carried > 0 && <div className="muted small">منهم {num(bal.carried)} مترحّلين من السنة اللي فاتت</div>}
          <div className="bar"><div style={{ width: `${Math.min(100, (bal.remaining / (bal.entitlement || 1)) * 100)}%` }} /></div></div>
        <div className="stat"><div className="muted">المسموح الشهر ده</div><div className="v green">{left} <small>من {rules.absence.allowance_per_month} يوم فاضل</small></div>
          <div className="small amber">بعدها: خصم {num(rules.absence.beyond_deduct_days)} + جزاء {num(rules.absence.beyond_penalty_days)}</div></div>
      </div>

      <div className="card">
        <div className="between"><h3>فترة {periodLabel(period.key)}</h3><span className="muted small">{dayLabel(period.from, false)} – {dayLabel(period.to, false)}</span></div>
        <div className="grid3" style={{ gridTemplateColumns: 'repeat(4,1fr)', textAlign: 'center' }}>
          <div><div className="bold" style={{ fontSize: 18 }}>{totals.absent}</div><div className="muted small">غياب</div></div>
          <div><div className="bold" style={{ fontSize: 18 }}>{totals.late}</div><div className="muted small">تأخير</div></div>
          <div><div className="bold" style={{ fontSize: 18 }}>{totals.permHours} <small>من {rules.permission.hours_per_month}</small></div><div className="muted small">ساعات أذونات</div></div>
          <div><div className={`bold ${totals.penaltyDays ? 'red' : ''}`} style={{ fontSize: 18 }}>{num(totals.penaltyDays)}</div><div className="muted small">أيام جزاء</div></div>
        </div>
        <div className="between" style={{ borderTop: '1px solid #EEF0ED', paddingTop: 10 }}>
          <span className="muted">الخصومات والجزاءات لحد النهارده</span>
          {(() => { const t = m.absence + m.late + m.penalties + m.otherDeductions; return <span className={`bold ${t ? 'red' : 'green'}`}>{t ? `- ${money(t)} ج.م` : 'مفيش'}</span>; })()}
        </div>
        {willWaive > 0 && <div className="small green">الأذونات الفاضلة هتشيل خصم {num(willWaive)} يوم آخر الشهر، لو مااستخدمتهاش قبلها.</div>}
      </div>

      </div>
      <div className="emp-side">
      <div className="between"><h3>الطلبات</h3>{canCancel && <a className="btn yellow" href="#/hr/request">+ طلب جديد</a>}</div>
      <div className="card flat list">
        {reqs.length === 0 && <div className="empty">مفيش طلبات</div>}
        {reqs.slice(0, 15).map((r) => (
          <div key={r.id} className="item">
            <div className="stack" style={{ gap: 2 }}>
              <div className="bold">{reqTitle(r)}</div>
              <div className="muted small">{reqWhen(r)}{r.decided_by_name && r.status !== 'pending' ? ` · ${r.status === 'approved' ? 'وافق' : r.status === 'rejected' ? 'رفض' : ''} ${r.decided_by_name}` : ''}{r.decision_note ? ` · «${r.decision_note}»` : ''}</div>
            </div>
            <div className="stack" style={{ alignItems: 'flex-end', gap: 6 }}>
              <ReqStatus r={r} />
              {canCancel && r.status === 'pending' && <button className="btn sm" onClick={() => cancel(r)}>إلغاء</button>}
            </div>
          </div>
        ))}
      </div>
      </div>
    </div>
  );
}

// حساب جديد: الموظف يكتب اسمه وموبايله، والباقي الـ HR بيكمّله
function CompleteInfo({ me, reload }) {
  const [name, setName] = useState(me.full_name.includes('@') ? '' : me.full_name);
  const [phone, setPhone] = useState(me.phone || '');
  const [busy, setBusy] = useState(false);
  async function save() {
    setBusy(true);
    const { error } = await supabase.rpc('hr_update_my_info', { p_full_name: name, p_phone: phone });
    setBusy(false);
    if (error) return toast(error.message);
    toast('اتحفظ'); reload();
  }
  return (
    <div className="card overlap" style={{ borderInlineStart: '4px solid #E8B931' }}>
      <h3>كمّل بياناتك</h3>
      <div className="muted small">اكتب اسمك بالكامل ورقم موبايلك. الكود والفريق والمواعيد بيكمّلها مسؤول شؤون الموظفين.</div>
      <div className="grid2">
        <label className="f">اسمك بالكامل<input value={name} onChange={(e) => setName(e.target.value)} /></label>
        <label className="f">رقم الموبايل<input value={phone} onChange={(e) => setPhone(e.target.value)} inputMode="tel" dir="ltr" /></label>
      </div>
      <button className="btn primary" style={{ alignSelf: 'flex-start' }} disabled={busy || name.trim().length < 2} onClick={save}>{busy ? 'بيحفظ…' : 'احفظ'}</button>
    </div>
  );
}

// مدخل واحد لكل اللي الموظف محتاجه من شؤون الموظفين
function Tiles({ ctx, me }) {
  const wait = (ctx.services || []).filter((s) => s.employee_id === me.id && s.status === 'pending').length;
  const file = missingOf(ctx, me); const own = file.missing.filter((m) => ['الرقم القومي', 'تاريخ الميلاد', 'العنوان', 'رقم للطوارئ', 'طريقة صرف المرتب'].includes(m)).length;
  const T = [['#/hr/request', '🌴', 'إجازة أو إذن'], ['#/hr/my-services', '💵', 'سلفة أو مصروفات', wait ? `${wait} مستني` : ''], ['#/hr/my-services', '📄', 'شهادة أو شكوى'], ['#/hr/my-file', '👤', 'ملفي', own ? 'كمّل بياناتك' : '']];
  return <div className="me-tiles">{T.map(([h, i, l, s]) => <a key={l} href={h}><span aria-hidden="true">{i}</span><b>{l}</b>{s && <span className="amber small">{s}</span>}</a>)}</div>;
}

export default function EmpHome({ me, ctx, reload }) {
  const data = useEmpData(ctx, me);
  const newPolicy = (ctx.policies || []).some((p) => p.active && !policyRead(ctx, p, me.id));
  const incomplete = !me.phone || me.full_name.includes('@');
  return (
    <>
      <div className="hero"><div className="hero-in">
        <div style={{ display: 'flex', gap: 12, alignItems: 'center' }}>
          <div className="avatar">{me.full_name.slice(0, 1)}</div>
          <div><div className="bold" style={{ fontSize: 18 }}>أهلاً، {me.full_name}</div>
            <div className="small" style={{ color: '#B9D3CA' }}>{me.code ? `كود ${me.code}` : 'لسه مالكش كود'}{teamName(ctx, me.team_id) ? ` · فريق ${teamName(ctx, me.team_id)}` : ''}{me.department ? ` · ${me.department}` : ''}{me.job_title ? ` · ${me.job_title}` : ''}</div></div>
        </div>
      </div></div>
      <div className="page narrow me-page" style={{ paddingTop: 0 }}>
        <MyAnnouncements ctx={ctx} emp={me} reload={reload} />
        <MyPolicies ctx={ctx} me={me} reload={reload} onlyNew />
        {incomplete && <CompleteInfo me={me} reload={reload} />}
        <ProfileBody ctx={ctx} emp={me} data={data} reload={reload} canCancel overlap={!incomplete && !newPolicy && !(ctx.announcements || []).length} afterToday={<><Tiles ctx={ctx} me={me} /><MyWork /></>} />
        {openAssets(ctx, me.id).length > 0 && <div className="card"><h3>العهدة اللي معاك</h3>{openAssets(ctx, me.id).map((a) => <div key={a.id}>{a.name}{a.serial ? <span className="muted"> ({a.serial})</span> : null} <span className="muted small">من {dayLabel(a.given_on)}</span></div>)}</div>}
        <AppSetup compact />
      </div>
    </>
  );
}
