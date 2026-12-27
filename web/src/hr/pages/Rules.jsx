import React, { useEffect, useMemo, useState } from 'react';
import { supabase, audit } from '../lib/supabase.js';
import { mergeRules, periodFor, periodByKey, shiftPeriodKey, computeDays, summarize } from '../lib/engine.js';
import { engineInput } from '../lib/data.js';
import { money, num, periodLabel } from '../lib/format.js';
import { toast } from '../components/ui.jsx';
import { DaysPicker } from './Employees.jsx';
import { Holidays, Seasons } from '../components/Calendar.jsx';
import Deductions from '../components/Deductions.jsx';

function N({ label, value, onChange, step = 1, hint }) {
  return <label className="f">{label}<input type="number" step={step} value={value} onChange={(e) => onChange(e.target.value === '' ? '' : +e.target.value)} />{hint && <span className="small">{hint}</span>}</label>;
}

function Tiers({ tiers, onChange }) {
  const set = (i, k, v) => onChange(tiers.map((t, j) => (j === i ? { ...t, [k]: +v } : t)));
  return (
    <div className="stack">
      {tiers.map((t, i) => (
        <div key={i} className="grid3" style={{ alignItems: 'end' }}>
          <label className="f">لحد (دقيقة)<input type="number" value={t.up_to >= 100000 ? '' : t.up_to} placeholder="أكتر من كده" onChange={(e) => set(i, 'up_to', e.target.value === '' ? 100000 : e.target.value)} /></label>
          <label className="f">الخصم (يوم)<input type="number" step="0.25" value={t.days} onChange={(e) => set(i, 'days', e.target.value)} /></label>
          <button className="btn sm danger" onClick={() => onChange(tiers.filter((_, j) => j !== i))}>شيل</button>
        </div>
      ))}
      <button className="btn sm" style={{ alignSelf: 'flex-start' }} onClick={() => onChange([...tiers.slice(0, -1), { up_to: 180, days: 0.5 }, tiers[tiers.length - 1] || { up_to: 100000, days: 1 }])}>+ شريحة</button>
    </div>
  );
}

function DeviceToken({ me }) {
  const [token, setToken] = useState(''); const [saved, setSaved] = useState(null); const [show, setShow] = useState(false);
  useEffect(() => { supabase.from('hr_device_config').select('token').eq('id', 1).maybeSingle().then(({ data }) => { setSaved(data?.token || ''); setToken(data?.token || ''); }); }, []);
  async function save() {
    if (token && token.length < 8) return toast('التوكن لازم 8 حروف أو أكتر');
    const { error } = await supabase.from('hr_device_config').update({ token: token || null, updated_at: new Date().toISOString() }).eq('id', 1);
    if (error) return toast(error.message);
    await audit(me.id, 'device_token_set', {}); setSaved(token); toast('اتحفظ التوكن');
  }
  return (
    <div className="card">
      <h2>توكن برنامج البصمة</h2>
      <div className="muted small">برنامج البصمة اللي على كمبيوتر المعرض بيبعت بيه. لازم يبقى نفس اللي مكتوب في البرنامج. الأجهزة اللي بتبعت لوحدها (Cloud Server) مش محتاجاه.</div>
      <div style={{ display: 'flex', gap: 8 }}>
        <input className="in" type={show ? 'text' : 'password'} dir="ltr" value={token} onChange={(e) => setToken(e.target.value)} placeholder="8 حروف أو أكتر" autoComplete="off" />
        <button className="btn sm" onClick={() => setShow(!show)}>{show ? 'خبّي' : 'اعرض'}</button>
      </div>
      <button className="btn" style={{ alignSelf: 'flex-start' }} disabled={token === saved} onClick={save}>احفظ التوكن</button>
      {saved === '' && <div className="small amber">لسه مفيش توكن، فبرنامج الكمبيوتر مش هيقدر يبعت.</div>}
    </div>
  );
}

function TryRules({ ctx, draft }) {
  const active = ctx.employees.filter((e) => e.active);
  const [empId, setEmpId] = useState(active[0]?.id || '');
  const prevKey = shiftPeriodKey(periodFor(ctx.today, ctx.settings.payroll_start_day).key, -1);
  const result = useMemo(() => {
    const emp = ctx.employees.find((e) => e.id === empId);
    if (!emp) return null;
    const run = (settings) => {
      const p = periodByKey(prevKey, settings.payroll_start_day);
      const c = { ...ctx, settings };
      const input = engineInput(c, emp, p.from, p.to);
      const adj = ctx.adjustments.filter((a) => a.employee_id === emp.id && a.period_key === prevKey);
      return summarize(computeDays(input), emp, settings, adj).money.net;
    };
    try { return { before: run(ctx.settings), after: run(draft) }; } catch { return null; }
  }, [ctx, draft, empId, prevKey]);
  return (
    <div className="card" style={{ background: '#0E3B30', color: '#fff' }}>
      <h2>جرّب القواعد قبل ما تحفظها</h2>
      <div className="small" style={{ color: '#CFE3DC' }}>المرتب في {periodLabel(prevKey)} بالقواعد الحالية قصاد اللي انت بتعدّله دلوقتي.</div>
      <select className="in" value={empId} onChange={(e) => setEmpId(e.target.value)}>{active.map((e) => <option key={e.id} value={e.id}>{e.full_name}</option>)}</select>
      {result && <div className="between"><span>دلوقتي: <b>{money(result.before)}</b></span><span>بعد التعديل: <b style={{ color: '#FEEE00' }}>{money(result.after)}</b></span><span>الفرق: <b>{money(result.after - result.before)}</b></span></div>}
    </div>
  );
}

export default function Rules({ me, ctx, reload }) {
  const s = ctx.settings;
  const [f, setF] = useState({ company_name: s.company_name, payroll_start_day: s.payroll_start_day, daily_divisor: s.daily_divisor, weekend_days: s.weekend_days, exception_reasons: s.exception_reasons.join('، ') });
  const [r, setR] = useState(mergeRules(s.rules));
  const [ded, setDed] = useState(s.deductions || []);
  const setRule = (sec, k) => (v) => setR({ ...r, [sec]: { ...r[sec], [k]: v } });
  const draft = useMemo(() => ({ ...s, ...f, rules: r, deductions: ded, exception_reasons: s.exception_reasons }), [s, f, r, ded]);
  async function save() {
    const row = { company_name: f.company_name, payroll_start_day: +f.payroll_start_day, daily_divisor: +f.daily_divisor, weekend_days: f.weekend_days,
      exception_reasons: f.exception_reasons.split(/[،,]/).map((x) => x.trim()).filter(Boolean), rules: r, ...(s.deductions !== undefined ? { deductions: ded } : {}), updated_at: new Date().toISOString() };
    const { error } = await supabase.from('hr_settings').update(row).eq('id', 1);
    if (error) return toast(error.message);
    await audit(me.id, 'rules_update', row); toast('اتحفظت القواعد'); reload();
  }
  return (
    <div className="page">
      <div className="between"><div className="stack" style={{ gap: 4 }}><h1>القواعد والإعدادات</h1><div className="muted">كل قاعدة بتتطبق لوحدها على الحضور والطلبات وبتطلع في المرتب. الشهور المعتمدة مابتتغيرش.</div></div>
        <button className="btn primary" onClick={save}>احفظ كل التعديلات</button></div>
      <TryRules ctx={ctx} draft={draft} />
      {s.deductions === undefined
        ? <div className="card"><h2>الاستقطاعات (تأمينات وضرايب)</h2><div className="amber">شغّل تحديث قاعدة البيانات 0094 الأول.</div></div>
        : <Deductions value={ded} onChange={setDed} employees={ctx.employees.filter((e) => e.active)} />}
      <Holidays ctx={ctx} me={me} reload={reload} />
      <Seasons ctx={ctx} reload={reload} />
      <div className="grid3" style={{ gridTemplateColumns: 'repeat(auto-fit, minmax(340px, 1fr))', alignItems: 'start' }}>
        <div className="card">
          <h2>الشهر والمرتب</h2>
          <N label="الشهر بيبدأ يوم" value={f.payroll_start_day} onChange={(v) => setF({ ...f, payroll_start_day: v })} hint={`يعني الفترة من ${f.payroll_start_day} لحد ${f.payroll_start_day > 1 ? f.payroll_start_day - 1 : 'آخر الشهر'} في الشهر اللي بعده`} />
          <N label="اليومية = المرتب ÷" value={f.daily_divisor} onChange={(v) => setF({ ...f, daily_divisor: v })} />
          <label className="f">اسم الشركة<input value={f.company_name} onChange={(e) => setF({ ...f, company_name: e.target.value })} /></label>
          <span className="muted small">الإجازة الأسبوعية (للي مالوش وردية)</span>
          <DaysPicker value={f.weekend_days} onChange={(v) => setF({ ...f, weekend_days: v })} />
        </div>
        <div className="card">
          <h2>الغياب</h2>
          <N label="أيام مسموحة في الشهر (من الرصيد السنوي)" value={r.absence.allowance_per_month} onChange={setRule('absence', 'allowance_per_month')} />
          <div className="grid2">
            <N label="بعدها: خصم (يوم)" step={0.25} value={r.absence.beyond_deduct_days} onChange={setRule('absence', 'beyond_deduct_days')} />
            <N label="+ جزاء (يوم)" step={0.25} value={r.absence.beyond_penalty_days} onChange={setRule('absence', 'beyond_penalty_days')} />
          </div>
          <label className="check"><input type="checkbox" checked={r.absence.leave_counts_in_allowance} onChange={(e) => setRule('absence', 'leave_counts_in_allowance')(e.target.checked)} /> الإجازة السنوية والعارضة بتتحسب من المسموح في الشهر</label>
          <div className="muted small">مثال: لو المسموح 2، اليوم التالت = خصم {num(r.absence.beyond_deduct_days)} + جزاء {num(r.absence.beyond_penalty_days)}.</div>
        </div>
        <div className="card">
          <h2>التأخير</h2>
          <div className="muted small">فترة السماح بتتحدد في الوردية أو للموظف. بعدها:</div>
          <Tiers tiers={r.late.tiers} onChange={setRule('late', 'tiers')} />
          <N label="إنذار من التأخير رقم (في الشهر)" value={r.late.warning_at} onChange={setRule('late', 'warning_at')} />
        </div>
        <div className="card">
          <h2>الانصراف بدري</h2>
          <Tiers tiers={r.early.tiers} onChange={setRule('early', 'tiers')} />
          <N label="بصمة ناقصة (حضور من غير انصراف): خصم يوم" step={0.25} value={r.missing_punch_days} onChange={(v) => setR({ ...r, missing_punch_days: v })} />
        </div>
        <div className="card">
          <h2>ساعات العمل والانصراف</h2>
          <label className="check"><input type="checkbox" checked={!!r.flex.enabled} onChange={(e) => setRule('flex', 'enabled')(e.target.checked)} /> الانصراف بيتحسب من وقت الحضور: وردية 10 لـ 7، اللي ييجي 9 يمشي 6</label>
          <div className="muted small">التأخير دايماً من بداية الوردية المكتوبة. وآخر ميعاد انصراف هو المكتوب، فاللي ييجي متأخر مابيعوّضش. عدد الساعات = طول الوردية نفسها.</div>
        </div>
        <div className="card">
          <h2>نص يوم</h2>
          <N label="إذن نص يوم: خصم (يوم)" step={0.25} value={r.half_day.deduct_days} onChange={setRule('half_day', 'deduct_days')} hint="ثابت: مابيتحسبش من الأذونات ولا من أي استثناء" />
          <label className="check"><input type="checkbox" checked={!!r.half_day.auto} onChange={(e) => setRule('half_day', 'auto')(e.target.checked)} /> اللي يمشي بعد نص اليوم من غير إذن يتخصم له نص يوم بس (مش يوم كامل)</label>
        </div>
        <div className="card">
          <h2>البصمة بعد نص الليل</h2>
          <label className="f">البصمة لحد الساعة<input type="time" value={r.night.until} onChange={(e) => setRule('night', 'until')(e.target.value || '02:00')} /></label>
          <div className="muted small">لحد الساعة دي بتتحسب انصراف اليوم اللي قبله، وبعدها بصمة يوم جديد. بتتطبق على الورديات والموظفين اللي متعلّم عندهم «بعد نص الليل». ولو الوردية نفسها بتخلص تاني يوم، الحد بيبقى بعد نهايتها بساعتين لو ده أكتر.</div>
        </div>
        <div className="card">
          <h2>تنبيهات الحضور</h2>
          <label className="check"><input type="checkbox" checked={!!r.alerts.enabled} onChange={(e) => setRule('alerts', 'enabled')(e.target.checked)} /> شغّل التنبيهات</label>
          <N label="المدير: مين اتأخر ومين ماجاش، بعد السماح بـ (دقيقة)" value={r.alerts.manager_after} onChange={setRule('alerts', 'manager_after')} />
          <label className="f">المدير: ملخص الصبح (الحضور والطلبات والمواعيد)<select value={r.alerts.summary_hour ?? 10} onChange={(e) => setRule('alerts', 'summary_hour')(+e.target.value)}><option value={-1}>مقفول</option>{[8, 9, 10, 11, 12].map((h) => <option key={h} value={h}>الساعة {h}</option>)}</select></label>
          <N label="الموظف: «مفيش بصمة حضور ليك»، بعد السماح بـ (دقيقة)" value={r.alerts.in_after} onChange={setRule('alerts', 'in_after')} />
          <N label="الموظف: «نسيت تبصم انصراف؟»، بعد ميعاده بـ (دقيقة)" value={r.alerts.out_after} onChange={setRule('alerts', 'out_after')} />
          <div className="muted small">تذكير بس، مابيخصمش حاجة. مابيتبعتش في الإجازات، ولا لو جهاز البصمة مقطوع.</div>
        </div>
        <div className="card">
          <h2>الأوفرتايم من البصمة</h2>
          <label className="check"><input type="checkbox" checked={!!r.overtime?.enabled} onChange={(e) => setRule('overtime', 'enabled')(e.target.checked)} /> احسب الأوفرتايم لوحده من البصمة</label>
          <div className="grid2">
            <N label="يبدأ بعد ميعاد انصرافه بـ (دقيقة)" hint="ميعاد انصرافه = وقت حضوره + ساعات الوردية. اللي ييجي ساعة بدري ويمشي في ميعاد الوردية ليه ساعة" value={r.overtime.after_min} onChange={setRule('overtime', 'after_min')} />
            <N label="يتقرّب لأقل (دقيقة)" value={r.overtime.round_to} onChange={setRule('overtime', 'round_to')} />
            <N label="الساعة × (يوم شغل)" step={0.25} value={r.overtime.multiplier} onChange={setRule('overtime', 'multiplier')} />
            <N label="الساعة × (يوم إجازة)" step={0.25} value={r.overtime.off_day_multiplier} onChange={setRule('overtime', 'off_day_multiplier')} />
          </div>
          <div className="muted small">مثال: انصرف 7:10 وميعاده 5:00 = 130 دقيقة − {num(r.overtime.after_min)} = {Math.max(0, 130 - r.overtime.after_min)} ← {Math.floor(Math.max(0, 130 - r.overtime.after_min) / (r.overtime.round_to || 1)) * (r.overtime.round_to || 1)} دقيقة × أجر الساعة × {num(r.overtime.multiplier)}. ولو بصم في يوم إجازته، كل ساعاته × {num(r.overtime.off_day_multiplier)}. أجر الساعة = اليومية ÷ ساعات الوردية.</div>
        </div>
        <div className="card">
          <h2>الأذونات</h2>
          <N label="ساعات الأذونات لكل موظف في الشهر" value={r.permission.hours_per_month} onChange={setRule('permission', 'hours_per_month')} hint="تأخير وانصراف بدري مع بعض، بالساعة الكاملة: 5 دقايق = ساعة، وساعة و5 دقايق = ساعتين" />
          <N label="أقصى مدة للإذن الواحد (ساعة)" value={r.permission.max_minutes === '' ? '' : r.permission.max_minutes / 60} onChange={(v) => setRule('permission', 'max_minutes')(v === '' ? '' : v * 60)} />
          <div className="muted small">اللي يزيد عن ساعاته بيتحسب تأخير أو انصراف بدري بالقاعدة العادية. والساعات اللي مااستخدمهاش بتشيل خصومات التأخير والانصراف آخر الشهر، الأكبر الأول.</div>
        </div>
        <div className="card">
          <h2>الإجازات</h2>
          <N label="الرصيد السنوي الافتراضي (يوم)" value={r.annual.default_days} onChange={setRule('annual', 'default_days')} hint="تقدر تغيّره لكل موظف من بياناته" />
          <label className="check"><input type="checkbox" checked={r.sick_deducts} onChange={(e) => setR({ ...r, sick_deducts: e.target.checked })} /> الإجازة المرضية بتتحسب زي الغياب</label>
          <N label="رصيد آخر السنة بالفلوس: كام يوم = شهر مرتب" value={r.annual.cash_month_days ?? 14} onChange={setRule('annual', 'cash_month_days')} hint={`اللي فاضله ${num(r.annual.cash_month_days || 14)} يوم ياخد شهر، وأقل من كده كل يوم بيوميته العادية (المرتب ÷ ${num(+f.daily_divisor || 30)})`} />
          <N label="أقصى أيام تترحّل للسنة الجديدة (فاضي = من غير حد)" value={r.annual.carry_over_max ?? ''} onChange={(v) => setRule('annual', 'carry_over_max')(v === '' ? null : v)} hint="الترحيل أو الفلوس بيتحددوا لكل موظف من «رصيد السنة»" />
          <N label="الإجازة بدون مرتب: خصم (يوم)" step={0.25} value={r.unpaid_deduct_days} onChange={(v) => setR({ ...r, unpaid_deduct_days: v })} />
        </div>
        <div className="card">
          <h2>أسباب الاستثناء</h2>
          <label className="f">افصل بينهم بفاصلة<textarea rows="3" value={f.exception_reasons} onChange={(e) => setF({ ...f, exception_reasons: e.target.value })} /></label>
        </div>
        <DeviceToken me={me} />
      </div>
    </div>
  );
}
