// محرك القواعد: بيحوّل البصمات والطلبات والاستثناءات لحالة كل يوم، وبيطلع الخصومات والمرتب.
// كل التواريخ نصوص 'YYYY-MM-DD' وكل الأوقات بتوقيت القاهرة.

export const DEFAULT_RULES = {
  absence: { allowance_per_month: 2, beyond_deduct_days: 1, beyond_penalty_days: 1, leave_counts_in_allowance: true },
  late: { tiers: [{ up_to: 60, days: 0.25 }, { up_to: 120, days: 0.5 }, { up_to: 100000, days: 1 }], warning_at: 5 },
  early: { tiers: [{ up_to: 60, days: 0.25 }, { up_to: 120, days: 0.5 }, { up_to: 100000, days: 1 }] },
  // الأذونات (تأخير أو انصراف بدري) بالساعة الكاملة: 5 دقايق = ساعة، وساعة و5 دقايق = ساعتين.
  // الزيادة بتتحسب بقاعدة التأخير/الانصراف. واللي مااتستخدمش بيشيل أكبر خصومات تأخير وانصراف آخر الشهر
  permission: { hours_per_month: 4, max_minutes: 120 },
  // الانصراف من وقت الحضور: جه بدري يمشي بدري. وآخر ميعاد انصراف هو المكتوب في الوردية: اللي اتأخر مابيعوّضش
  flex: { enabled: true },
  missing_punch_days: 0,
  annual: { default_days: 21, min_notice_days: 0, carry_over_max: null, cash_month_days: 14 },   // الترحيل: null = من غير حد؛ الفلوس: كل كام يوم رصيد = شهر مرتب (والأقل باليوم)
  sick_deducts: false,
  unpaid_deduct_days: 1,
  // الأوفرتايم من البصمة: الدقايق بعد ميعاد الانصراف (بعد أول after_min)، مقرّبة لـ round_to، × النسبة من أجر الساعة
  // بصمة بعد نص الليل لحد الساعة دي = انصراف اليوم اللي قبله (للورديات والموظفين اللي متعلّم عليهم)
  night: { until: '02:00' },
  // نص يوم: إذن نص يوم، أو مشي بعد ما كمّل نص يومه على الأقل = خصم نص يوم بس. مابيتحسبش من الأذونات ولا الاستثناءات
  half_day: { deduct_days: 0.5, auto: true },
  // تنبيهات الحضور (بتتبعت من السيرفر: 0119)
  alerts: { enabled: true, in_after: 15, manager_after: 30, out_after: 30, summary_hour: 10 },
  overtime: { enabled: false, after_min: 30, round_to: 30, multiplier: 1.5, off_day_multiplier: 2 },
};

export function mergeRules(r) {
  const out = JSON.parse(JSON.stringify(DEFAULT_RULES));
  if (!r) return out;
  for (const k of Object.keys(r)) {
    if (r[k] && typeof r[k] === 'object' && !Array.isArray(r[k]) && out[k] && typeof out[k] === 'object') out[k] = { ...out[k], ...r[k] };
    else out[k] = r[k];
  }
  return out;
}

// ---------- أدوات التاريخ ----------
const pad = (n) => String(n).padStart(2, '0');
export const ymd = (d) => `${d.getUTCFullYear()}-${pad(d.getUTCMonth() + 1)}-${pad(d.getUTCDate())}`;
export const parseDate = (s) => { const [y, m, d] = s.slice(0, 10).split('-').map(Number); return new Date(Date.UTC(y, m - 1, d)); };
export const addDays = (s, n) => { const d = parseDate(s); d.setUTCDate(d.getUTCDate() + n); return ymd(d); };
export const weekday = (s) => parseDate(s).getUTCDay(); // 0 = الأحد
export const daysBetween = (a, b) => Math.round((parseDate(b) - parseDate(a)) / 86400000);
export function eachDay(from, to) { const out = []; for (let d = from; d <= to; d = addDays(d, 1)) out.push(d); return out; }
export const toMin = (t) => { if (!t) return null; const [h, m] = t.split(':').map(Number); return h * 60 + (m || 0); };
export const fmtMin = (m) => (m == null ? '—' : `${Math.floor(m / 60)}:${pad(m % 60)}`);
export function cairoToday() {
  const parts = new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Cairo', year: 'numeric', month: '2-digit', day: '2-digit' }).format(new Date());
  return parts; // YYYY-MM-DD
}
export function cairoNowMinutes() {
  const s = new Intl.DateTimeFormat('en-GB', { timeZone: 'Africa/Cairo', hour: '2-digit', minute: '2-digit', hour12: false }).format(new Date());
  return toMin(s);
}

// فترة المرتب: من يوم startDay لحد اليوم اللي قبله في الشهر اللي بعده. المفتاح = شهر نهاية الفترة.
export function periodFor(date, startDay = 28) {
  const d = parseDate(date);
  let y = d.getUTCFullYear(), m = d.getUTCMonth();
  if (startDay <= 1) {
    const from = `${y}-${pad(m + 1)}-01`;
    const to = ymd(new Date(Date.UTC(y, m + 1, 0)));
    return { key: `${y}-${pad(m + 1)}`, from, to };
  }
  if (d.getUTCDate() >= startDay) { m += 1; if (m > 11) { m = 0; y += 1; } }
  const end = new Date(Date.UTC(y, m, startDay - 1));
  const start = new Date(Date.UTC(y, m - 1, startDay));
  return { key: `${y}-${pad(m + 1)}`, from: ymd(start), to: ymd(end) };
}
export function periodByKey(key, startDay = 28) {
  const [y, m] = key.split('-').map(Number);
  if (startDay <= 1) return periodFor(`${y}-${pad(m)}-01`, 1);
  return periodFor(ymd(new Date(Date.UTC(y, m - 1, startDay - 1))), startDay);
}
// سنة الإجازات ماشية مع شهور المرتب: سنة 2027 = من أول فترة «يناير 2027» (28 ديسمبر) لآخر فترة «ديسمبر 2027» (27 ديسمبر)
export const leaveYearOf = (date, startDay = 28) => Number(periodFor(date, startDay).key.slice(0, 4));
export function leaveYearRange(year, startDay = 28) {
  return { from: periodByKey(`${year}-01`, startDay).from, to: periodByKey(`${year}-12`, startDay).to };
}
export function shiftPeriodKey(key, delta) {
  const [y, m] = key.split('-').map(Number);
  const d = new Date(Date.UTC(y, m - 1 + delta, 1));
  return `${d.getUTCFullYear()}-${pad(d.getUTCMonth() + 1)}`;
}

// جدول الموظف الفعلي (وردية + تعديلاته الخاصة)
export function scheduleFor(emp, shift, settings) {
  const weekend = settings?.weekend_days ?? [5];
  const work_days = emp.custom_work_days?.length ? emp.custom_work_days
    : shift?.work_days?.length ? shift.work_days
    : [0, 1, 2, 3, 4, 5, 6].filter((d) => !weekend.includes(d));
  return {
    start: toMin(emp.custom_start || shift?.start_time || '09:00'),
    end: toMin(emp.custom_end || shift?.end_time || '17:00'),
    grace: emp.custom_grace ?? shift?.grace_minutes ?? 15,
    work_days,
  };
}

// جدول الموظف في يوم معين: وردية المدة دي (لو متسجلة) ← ورديته الحالية ← المواعيد المؤقتة (رمضان).
// ctx: { emp, shift, shifts, assignments, seasons, settings } — نفس حساب app_private.hr_schedule في قاعدة البيانات (0119).
export function scheduleOn(ctx, d) {
  const { emp, shifts = [], assignments = [], seasons = [], settings } = ctx;
  let who = emp; let shift = ctx.shift;
  const a = assignments.filter((x) => x.from_date <= d && x.to_date >= d)
    .sort((x, y) => (!!x.is_history !== !!y.is_history ? (x.is_history ? 1 : -1) : x.from_date === y.from_date ? (x.created_at < y.created_at ? 1 : -1) : x.from_date < y.from_date ? 1 : -1))[0];
  if (a) { who = a; shift = shifts.find((s) => s.id === a.shift_id) || null; }
  const sch = scheduleFor(who, shift, settings);
  const own = who.custom_start || who.custom_end;
  for (const z of seasons.filter((x) => x.from_date <= d && x.to_date >= d).sort((x, y) => (x.from_date < y.from_date ? 1 : -1))) {
    const rows = (z.hours || []).filter((h) => h.start && h.end);
    const row = (!own && shift && rows.find((h) => h.shift_id === shift.id)) || rows.find((h) => !h.shift_id);
    if (row) { sch.start = toMin(row.start); sch.end = toMin(row.end); sch.season = z.name; break; }
  }
  sch.shiftName = shift?.name || null;
  const until = toMin(mergeRules(settings?.rules).night.until || '02:00');
  if (sch.end <= sch.start) { sch.nightCut = Math.max(until, sch.end + 120); sch.end += 1440; }   // بتخلص تاني يوم
  else sch.nightCut = shift?.past_midnight || who.custom_past_midnight ? until : null;
  return sch;
}

export function tierDays(tiers, minutes) {
  for (const t of tiers) if (minutes <= t.up_to) return t.days;
  return tiers.length ? tiers[tiers.length - 1].days : 0;
}

export const REQUEST_LABELS = {
  annual: 'إجازة سنوية', casual: 'إجازة عارضة', sick: 'إجازة مرضية', unpaid: 'إجازة بدون مرتب',
  late: 'إذن تأخير', early: 'إذن انصراف بدري', half: 'إذن نص يوم', mission: 'مأمورية',
};
export const STATUS_LABELS = {
  present: 'حاضر', absent: 'غياب', leave: 'إجازة', sick: 'مرضي', unpaid: 'بدون مرتب', mission: 'مأمورية',
  off: 'إجازة أسبوعية', holiday: 'إجازة رسمية', future: '—', before_hire: 'قبل التعيين', today: 'لسه مابصمش', after_end: 'بعد ترك الشغل', no_punch: 'مش على البصمة',
};

/**
 * يحسب أيام موظف واحد.
 * input: { emp, shift, settings, from, to, today, punches[], requests[], exceptions[], holidays[] }
 * punches: [{punched_at:'YYYY-MM-DDTHH:MM:SS'}] — بصمات الموظف بس
 * firstPunch: يوم أول بصمة للموظف من الجهاز ('YYYY-MM-DD')، أو null لو عمره ما بصم.
 *   زي المؤشر: أيام الشغل اللي من غير بصمة قبل أول بصمة بتبقى «مش على البصمة» مش غياب (من غير خصم ولا رصيد).
 *   لو مش متبعت خالص (undefined) بيتحسب الغياب زي الأول.
 * requests: طلبات الموظف (المتوافق عليها بس بتتحسب)
 * الرصيد السنوي بيتحسب من أول السنة، عشان كده بنبدأ الحساب من 1 يناير ونرجّع الفترة المطلوبة بس.
 */
export function computeDays(input) {
  const { emp, shift, settings, from, to, punches = [], requests = [], exceptions = [], holidays = [] } = input;
  const today = input.today || cairoToday();
  const nowMin = input.nowMin ?? cairoNowMinutes();
  const rules = mergeRules(settings?.rules);
  const startDay = settings?.payroll_start_day ?? 28;
  const schedCache = new Map();
  const schOn = (d) => { if (!schedCache.has(d)) schedCache.set(d, scheduleOn(input, d)); return schedCache.get(d); };

  const byDay = new Map();
  for (const p of punches) {
    let d = p.punched_at.slice(0, 10);
    let t = toMin(p.punched_at.slice(11, 16));
    // بعد نص الليل لحد الحد المسموح: تبع اليوم اللي قبله
    if (t < 720) { const y = addDays(d, -1); const cut = schOn(y).nightCut; if (cut != null && t <= cut) { d = y; t += 1440; } }
    if (!byDay.has(d)) byDay.set(d, []);
    byDay.get(d).push(t);
  }
  for (const v of byDay.values()) v.sort((a, b) => a - b);

  const approved = requests.filter((r) => r.status === 'approved');
  const leaveOn = (d) => approved.find((r) => !['late', 'early', 'half'].includes(r.type) && r.start_date <= d && r.end_date >= d);
  const permsOn = (d, type) => approved.filter((r) => r.type === type && r.start_date <= d && r.end_date >= d);
  const exOn = new Map(exceptions.map((x) => [x.day, x]));
  const holidayOn = new Map(holidays.map((h) => [h.day, h.official_day && h.official_day !== h.day ? `${h.name} (بدل ${h.official_day.slice(8)}/${h.official_day.slice(5, 7)})` : h.name]));
  // بدل إجازة رسمية للموظف ده: اليوم الرسمي بقى يوم شغل، واليوم اللي أخده بقى إجازة
  for (const w of input.swaps || []) { const n = holidayOn.get(w.holiday_day) || 'إجازة رسمية'; holidayOn.delete(w.holiday_day); holidayOn.set(w.taken_on, `بدل ${n}`); }

  // سنة الإجازات بتبدأ مع أول فترة مرتب في السنة (لو المرتب من 28: يوم 28 ديسمبر)
  const yearStart = leaveYearRange(leaveYearOf(from, startDay), startDay).from;
  const realFrom = yearStart < from ? yearStart : from;
  const entitlement = Number(emp.annual_leave_days ?? rules.annual.default_days ?? 21);
  let curYear = String(leaveYearOf(realFrom, startDay));
  const firstYear = curYear;
  // رصيد أول السنة = السنوي + المترحّل من اللي قبلها − اللي اتاخد قبل السيستم (في سنته بس)
  const opening = (y) => entitlement + carriedInto(input, y) - openingUsed(emp, y, firstYear);
  let balance = opening(curYear);
  const allowanceUsed = {}; const permUsed = {}; const lateCount = {};

  const out = [];
  for (const d of eachDay(realFrom, to)) {
    const pk = periodFor(d, startDay).key;
    if (pk.slice(0, 4) !== curYear) { curYear = pk.slice(0, 4); balance = opening(curYear); }
    const sch = schOn(d);
    const day = { date: d, period: pk, status: 'present', in: null, out: null, lateMin: 0, earlyMin: 0,
      deductDays: 0, penaltyDays: 0, balanceDays: 0, permissionDays: 0, permHours: 0, flags: [], note: '', exception: exOn.get(d) || null };
    const isWork = sch.work_days.includes(weekday(d));
    const holiday = holidayOn.get(d);
    const pts = byDay.get(d) || [];
    const ex = day.exception;

    if (emp.hire_date && d < emp.hire_date) {
      day.status = 'before_hire'; day.deductDays = 1; out.push(day); continue;
    }
    if (emp.end_date && d > emp.end_date) {
      day.status = 'after_end'; day.deductDays = 1; out.push(day); continue;
    }
    day.schedMin = Math.max(0, sch.end - sch.start);
    if (d > today) { day.status = 'future'; out.push(day); continue; }

    if (pts.length && pts[0] >= 1440) day.out = pts[pts.length - 1];   // انصراف بعد نص الليل من غير بصمة حضور
    else if (pts.length) { day.in = pts[0]; if (pts.length > 1 && pts[pts.length - 1] - pts[0] >= 30) day.out = pts[pts.length - 1]; }

    if (!isWork || holiday) {
      day.status = holiday ? 'holiday' : 'off';
      if (holiday) day.note = holiday;
      if (pts.length) day.flags.push('شغال يوم إجازة');
      if (day.in != null && day.out != null) { day.otMin = day.out - day.in; day.otOffDay = true; }
      out.push(day); continue;
    }

    const lv = leaveOn(d);
    const countAllowance = (kind) => {
      allowanceUsed[pk] = (allowanceUsed[pk] || 0) + 1; day.counted = true;
      const within = allowanceUsed[pk] <= rules.absence.allowance_per_month;
      if (within && balance >= 1) { day.balanceDays = 1; balance -= 1; }
      else if (within) { day.deductDays = 1; day.flags.push('الرصيد السنوي خلص'); }
      else {
        day.deductDays = rules.absence.beyond_deduct_days; day.penaltyDays = rules.absence.beyond_penalty_days;
        day.flags.push(`${kind} رقم ${allowanceUsed[pk]} في الشهر`);
      }
    };

    if (lv && lv.type !== 'mission' && !pts.length) {
      // إجازة متوافق عليها
      if (lv.is_exception) { day.status = lv.type === 'mission' ? 'mission' : 'leave'; day.note = 'استثناء'; out.push(day); continue; }
      if (lv.type === 'mission') { day.status = 'mission'; out.push(day); continue; }
      if (lv.type === 'sick') {
        day.status = 'sick';
        if (rules.sick_deducts) countAllowance('إجازة');
        out.push(day); continue;
      }
      if (lv.type === 'unpaid') { day.status = 'unpaid'; day.deductDays = rules.unpaid_deduct_days; out.push(day); continue; }
      day.status = 'leave';
      if (ex) { applyException(day, ex, () => { if (balance >= 1 && !ex.waive_balance) { day.balanceDays = 1; balance -= 1; } }); out.push(day); continue; }
      if (rules.absence.leave_counts_in_allowance) countAllowance('إجازة');
      else if (balance >= 1) { day.balanceDays = 1; balance -= 1; } else { day.deductDays = 1; day.flags.push('الرصيد السنوي خلص'); }
      out.push(day); continue;
    }
    if (lv && lv.type === 'mission') { day.status = 'mission'; out.push(day); continue; }

    if (!pts.length) {
      if (input.firstPunch !== undefined && (input.firstPunch == null || d < input.firstPunch)) { day.status = 'no_punch'; out.push(day); continue; }
      if (d === today && nowMin < sch.end) { day.status = 'today'; out.push(day); continue; }
      day.status = 'absent';
      if (ex) {
        applyException(day, ex, () => {
          if (!ex.waive_balance) { if (balance >= 1) { day.balanceDays = 1; balance -= 1; } else day.deductDays = 1; }
          else if (!ex.waive_deduction) day.deductDays = 1;
        });
        out.push(day); continue;
      }
      countAllowance('غياب');
      out.push(day); continue;
    }

    // إذن نص يوم: ميعاده بيبدأ أو يخلص في نص الوردية، والخصم ثابت (مش من الأذونات ولا المسموح)
    const mid = Math.round((sch.start + sch.end) / 2);
    const half = permsOn(d, 'half')[0];
    const startAt = half?.half === 'first' ? mid : sch.start;
    const endAt = half && half.half !== 'first' ? mid : sch.end;
    if (half) { day.flags.push('نص يوم'); day.halfDays = Number(rules.half_day.deduct_days || 0); }

    // حاضر: التأخير من بداية الوردية، والانصراف من وقت حضوره (chargeDay)
    const c = { in: day.in, out: day.out, startAt, endAt, grace: sch.grace, half: !!half, rules, covLate: 0, covEarly: 0 };
    // لسه ممكن يبصم انصراف: النهارده، أو امبارح لو ورديته بتعدّي نص الليل ولسه الحد ماجاش
    const open = d === today || (sch.nightCut != null && d === addDays(today, -1) && nowMin <= sch.nightCut);
    // إذن متوافق عليه: بيغطي بالساعة الكاملة من ساعات الشهر الفاضلة؛ اللي يزيد عنها بيتحسب بقاعدة التأخير/الانصراف العادية
    const usePerm = (type, actual, missing) => {
      const p = permsOn(d, type)[0];
      if (!p) return 0;
      const name = type === 'late' ? 'إذن تأخير' : 'إذن انصراف';
      if (p.is_exception) { day.flags.push(name); return permHours(p.minutes || rules.permission.max_minutes) * 60; }
      const minutes = missing ? Number(p.minutes || 60) : actual;      // بصمة الانصراف ناقصة: المدة اللي طلبها
      if (minutes <= 0) return 0;
      const h = permHours(minutes);
      const cov = Math.min(h, Math.max(0, rules.permission.hours_per_month - (permUsed[pk] || 0)), permHours(rules.permission.max_minutes));
      permUsed[pk] = (permUsed[pk] || 0) + cov; day.permHours += cov;
      day.flags.push(cov ? `${name} ${hoursLabel(cov)}${h > cov ? ' (والباقي زيادة)' : ''}` : 'ساعات الأذونات خلصت');
      return cov * 60;
    };
    c.covLate = usePerm('late', chargeDay(c).late, false);
    c.covEarly = usePerm('early', chargeDay(c).early, day.out == null && day.in != null && !open);
    c.canLate = !permsOn(d, 'late').length; c.canEarly = !permsOn(d, 'early').length;
    const r = chargeDay(c);
    day.dueOut = r.due; day.charge = c;

    if (r.lateLeft > sch.grace) {
      day.lateMin = r.lateLeft;
      lateCount[pk] = (lateCount[pk] || 0) + 1;
      if (rules.late.warning_at && lateCount[pk] >= rules.late.warning_at) day.flags.push(`تأخير رقم ${lateCount[pk]} (إنذار)`);
    } else if (r.late > 0) day.lateMin = r.late, day.flags.push('في السماح');
    if (day.out == null || day.in == null) {
      if (!open || day.out != null) { day.flags.push('بصمة ناقصة'); day.deductDays += rules.missing_punch_days || 0; }
    } else if (r.earlyLeft > sch.grace) {
      day.earlyMin = r.earlyLeft;
      if (r.halfAuto) day.flags.push('مشي نص اليوم');
    }
    day.deductDays += r.days;
    if (day.halfDays) day.deductDays += day.halfDays;
    // الأوفرتايم: اللي فوق ساعات الوردية من وقت حضوره (جه 9 بدل 10 ومشي 7 = ساعة)، واللي جه متأخر: اللي بعد ميعاد الوردية
    const otFrom = half ? Math.max(sch.end, r.due) : r.due;
    if (day.out != null && day.out > otFrom) day.otMin = day.out - otFrom;
    if (ex) applyException(day, ex, () => {});
    out.push(day);
  }
  // آخر الشهر: ساعات الأذونات اللي مااستخدمهاش بتشيل خصومات التأخير والانصراف. settle: true = احسبها دلوقتي (المرتبات)، false = لأ
  const byPeriod = new Map();
  for (const x of out) { if (!byPeriod.has(x.period)) byPeriod.set(x.period, []); byPeriod.get(x.period).push(x); }
  for (const [pk, list] of byPeriod) {
    if (input.settle === false || (!input.settle && today < periodByKey(pk, startDay).to)) continue;
    const ahead = approved.filter((r) => ['late', 'early'].includes(r.type) && !r.is_exception && r.start_date > today && periodFor(r.start_date, startDay).key === pk)
      .reduce((n, r) => n + permHours(r.minutes || 60), 0);
    settlePermissions(list, rules, Math.max(0, rules.permission.hours_per_month - (permUsed[pk] || 0) - ahead));
  }
  return out.filter((x) => x.date >= from);
}

// خصم التأخير والانصراف البدري في يوم حضور، بعد الدقايق اللي الإذن غطاها (covLate / covEarly).
// التأخير من بداية الوردية المكتوبة؛ والانصراف من وقت حضوره + ساعات الوردية: جه 9 بدل 10 يمشي 6 بدل 7. واللي جه متأخر بيمشي في ميعاد الوردية.
function chargeDay(c) {
  const { rules } = c; const len = c.endAt - c.startAt;
  const late = c.in != null ? Math.max(0, c.in - c.startAt) : 0;
  const lateLeft = Math.max(0, late - c.covLate);
  let due = c.endAt;
  if (c.in != null && rules.flex.enabled) due = Math.min(c.in, c.startAt) + len;
  const early = c.out != null && c.in != null ? Math.max(0, due - c.out) : 0;
  const earlyLeft = Math.max(0, early - c.covEarly);
  const lateDays = lateLeft > c.grace ? tierDays(rules.late.tiers, lateLeft) : 0;
  let earlyDays = earlyLeft > c.grace ? tierDays(rules.early.tiers, earlyLeft) : 0;
  // مشي بعد نص اليوم: نص يوم بالكتير
  const halfAuto = !c.half && rules.half_day.auto && earlyDays > rules.half_day.deduct_days && c.out >= due - len / 2 - c.grace;
  if (halfAuto) earlyDays = Number(rules.half_day.deduct_days);
  return { late, lateLeft, early, earlyLeft, due, halfAuto, days: Math.min(1, lateDays + earlyDays) };   // يوم حضور مايتخصمش أكتر من يوم
}

// الساعات الفاضلة تشيل أكبر خصم تقدر تغطيه الأول؛ ولو اتنين زي بعض، اللي محتاج ساعات أقل
function settlePermissions(days, rules, left) {
  const max = permHours(rules.permission.max_minutes);
  while (left > 0) {
    let best = null;
    for (const d of days) {
      const c = d.charge;
      if (!c || !d.deductDays || d.exception?.waive_deduction) continue;
      const now = chargeDay(c);
      const L = c.canLate && !c.covLate && now.lateLeft > c.grace ? permHours(now.lateLeft) : 0;
      const tryIt = (l, e) => {
        if (l > max || e > max || !(l + e) || l + e > left) return;
        const n = { ...c, covLate: c.covLate + l * 60, covEarly: c.covEarly + e * 60 };
        const gain = now.days - chargeDay(n).days;
        if (gain > 0 && (!best || gain > best.gain || (gain === best.gain && l + e < best.h))) best = { d, n, gain, h: l + e };
      };
      const E = (x) => (c.canEarly && !c.covEarly && x.earlyLeft > c.grace ? permHours(x.earlyLeft) : 0);
      if (L) { tryIt(L, 0); tryIt(L, E(chargeDay({ ...c, covLate: L * 60 }))); }
      tryIt(0, E(now));
    }
    if (!best) return;
    const { d, n, gain, h } = best;
    d.charge = n; d.deductDays = round2(d.deductDays - gain); d.permHours += h; left -= h;
    d.settledDays = round2((d.settledDays || 0) + gain); d.settledHours = (d.settledHours || 0) + h;
    d.flags = d.flags.filter((f) => !f.startsWith('اتشال')).concat(`اتشال خصم ${d.settledDays} يوم بـ ${hoursLabel(d.settledHours)} من أذوناته`);
  }
}

// الإذن بالساعة الكاملة: أي جزء من ساعة = ساعة
export const permHours = (min) => Math.ceil(Number(min || 0) / 60);
export const hoursLabel = (h) => (h === 1 ? 'ساعة' : h === 2 ? 'ساعتين' : h >= 3 && h <= 10 ? `${h} ساعات` : `${h} ساعة`);
// ساعات الأذونات في شهر المرتب اللي فيه اليوم ده: اللي اتاخد فعلاً + المتوافق عليه ولسه ماجاش
// withPending: واللي لسه مستني الموافقة كمان (وهو بيقدّم طلب جديد)
export function permissionUse(input, date, skipId = null, withPending = false) {
  const rules = mergeRules(input.settings.rules);
  const p = periodFor(date, input.settings.payroll_start_day);
  const today = input.today || cairoToday();
  const requests = (input.requests || []).filter((r) => r.id == null || r.id !== skipId);
  const done = new Map(computeDays({ ...input, requests, from: p.from, to: p.to, settle: false }).map((d) => [d.date, d.permHours || 0]));
  let used = 0; for (const h of done.values()) used += h;
  for (const r of requests) {
    if (r.is_exception || !['late', 'early'].includes(r.type) || r.start_date < p.from || r.start_date > p.to) continue;
    if (r.status === 'approved' ? r.start_date >= today && !done.get(r.start_date) : withPending && r.status === 'pending') used += permHours(r.minutes || 60);
  }
  const limit = Number(rules.permission.hours_per_month);
  return { limit, used, left: Math.max(0, limit - used), key: p.key };
}

function applyException(day, ex, rest) {
  rest();
  if (ex.waive_deduction) { day.deductDays = 0; day.penaltyDays = 0; day.permissionDays = 0; }
  if (ex.waive_balance) day.balanceDays = 0;
  day.note = `استثناء: ${ex.reason}`;
}

// قسط السلفة في فترة: القسط لحد ما المبلغ يخلص، والشهور المؤجلة مابتتحسبش
// السلفة شهر بشهر: الشهور المعتمدة باللي اتخصم فعلاً (loan.paid من 0112)، والباقي بالقسط المعتاد.
// كده القسط اللي المرتب ما شالوش بيتأجل لوحده لآخر السلفة.
function loanWalk(loan, periodKey) {
  const skips = loan.skips || []; const paid = loan.paid || {};
  let left = Number(loan.amount); let due = 0; let taken = 0;
  for (let k = loan.start_period; k <= periodKey; k = shiftPeriodKey(k, 1)) {
    due = skips.includes(k) || left <= 0 ? 0 : Math.min(Number(loan.installment), left);
    taken = paid[k] != null ? Number(paid[k]) : due;
    if (k < periodKey) left -= taken;
  }
  return { leftBefore: Math.max(0, left), due, taken };
}
// الشهور المعتمدة اللي اتخصم فيها أقل من القسط (الفرق اتأجل لآخر السلفة)
export function loanDeferrals(loan) {
  return Object.keys(loan.paid || {}).sort().map((k) => ({ key: k, ...loanWalk(loan, k) }))
    .filter((w) => w.taken < w.due).map((w) => ({ key: w.key, due: w.due, taken: w.taken, deferred: w.due - w.taken }));
}
// القسط المطلوب في الشهر ده
export function loanInstallment(loan, periodKey) {
  if (loan.closed || periodKey < loan.start_period) return 0;
  return loanWalk(loan, periodKey).due;
}
// الباقي بعد الشهر ده (لو الشهر معتمد: بعد اللي اتخصم فعلاً)
export function loanLeft(loan, periodKey) {
  if (loan.closed) return 0;
  if (periodKey < loan.start_period) return Number(loan.amount);
  const w = loanWalk(loan, periodKey);
  return Math.max(0, w.leftBefore - w.taken);
}

// ملخص فترة + المرتب. extras: { periodKey, loans }
export function summarize(days, emp, settings, adjustments = [], extras = {}) {
  const divisor = Number(settings?.daily_divisor || 30);
  const rules = mergeRules(settings?.rules);
  const payType = emp.pay_type || 'monthly';
  const schedMin = days.find((d) => d.schedMin)?.schedMin || 480;
  const rate = payType === 'daily' ? Number(emp.daily_rate || 0)
    : payType === 'hourly' ? Number(emp.hourly_rate || 0) * (schedMin / 60)
    : Number(emp.base_salary || 0) / divisor;
  const hourRate = payType === 'hourly' ? Number(emp.hourly_rate || 0) : rate / (schedMin / 60);
  const t = { present: 0, absent: 0, leave: 0, sick: 0, late: 0, early: 0, missing: 0, permissions: 0, permHours: 0,
    absenceDeductDays: 0, lateDeductDays: 0, otherDeductDays: 0, penaltyDays: 0, balanceDays: 0, exceptions: 0,
    paidDays: 0, workedMin: 0, otMin: 0 };
  const ot = rules.overtime || {};
  let otPay = 0;
  for (const d of days) {
    if (d.status === 'present' || d.status === 'mission') t.present++;
    if (d.status === 'absent') t.absent++;
    if (d.status === 'leave') t.leave++;
    if (d.status === 'sick') t.sick++;
    if (d.lateMin && !d.flags.includes('في السماح')) t.late++;
    if (d.earlyMin) t.early++;
    if (d.flags.includes('بصمة ناقصة')) t.missing++;
    if (d.flags.some((f) => f.startsWith('إذن'))) t.permissions++;
    t.permHours += d.permHours || 0;
    if (d.exception) t.exceptions++;
    if (['absent', 'leave', 'unpaid', 'before_hire', 'after_end'].includes(d.status)) t.absenceDeductDays += d.deductDays;
    else if (d.status === 'present') t.lateDeductDays += d.deductDays;
    else t.otherDeductDays += d.deductDays;
    t.otherDeductDays += d.permissionDays;
    t.penaltyDays += d.penaltyDays;
    t.balanceDays += d.balanceDays;
    if (['present', 'mission'].includes(d.status) || d.balanceDays > 0 || (d.status === 'sick' && !d.deductDays) || (d.exception && d.exception.waive_deduction && d.status !== 'off')) t.paidDays++;
    if (d.in != null && d.out != null && d.out > d.in && ['present', 'mission'].includes(d.status)) t.workedMin += d.out - d.in;
    if (ot.enabled && d.otMin) {
      const raw = d.otOffDay ? d.otMin : d.otMin - Number(ot.after_min || 0);
      if (raw > 0) {
        const step = Number(ot.round_to || 1);
        const mins = d.otOffDay ? raw : Math.floor(raw / step) * step;
        t.otMin += mins;
        otPay += (mins / 60) * hourRate * Number((d.otOffDay ? ot.off_day_multiplier : ot.multiplier) || 1);
      }
    }
  }
  const sum = (k) => adjustments.filter((a) => a.kind === k).reduce((s, a) => s + Number(a.amount || 0) + Number(a.days || 0) * rate, 0);
  const allowances = (emp.allowances || []).filter((a) => Number(a.amount));
  const allowTotal = allowances.reduce((s, a) => s + Number(a.amount), 0);
  const allowExempt = allowances.filter((a) => a.taxable === false).reduce((s, a) => s + Number(a.amount), 0);
  const base = payType === 'daily' ? rate * t.paidDays
    : payType === 'hourly' ? Number(emp.hourly_rate || 0) * (t.workedMin / 60)
    : Number(emp.base_salary || 0);
  const money = {
    base, rate,
    allowances: allowTotal,
    overtime: sum('overtime'), overtimeAuto: otPay, commission: sum('commission'), bonus: sum('bonus'),
    // اللي بياخد باليوم أو بالساعة: الغياب مش متحسوب أصلاً، فمابيتخصمش تاني
    absence: payType === 'monthly' ? t.absenceDeductDays * rate : 0,
    late: payType === 'hourly' ? t.otherDeductDays * rate : (t.lateDeductDays + t.otherDeductDays) * rate,
    penalties: t.penaltyDays * rate + sum('penalty'),
    otherDeductions: sum('deduction'),
  };
  money.net = money.base + money.allowances + money.overtime + money.overtimeAuto + money.commission + money.bonus
    - money.absence - money.late - money.penalties - money.otherDeductions;
  // الاستقطاعات (تأمينات، ضرايب…): بتتحسب على المستحق بعد الخصومات، والبدلات المعفية برة وعاء الضريبة
  const st = statutory(emp, settings, Math.max(0, money.net), Math.max(0, money.net - allowExempt));
  money.gross = money.net;
  money.statutory = st.total;
  money.employerShare = st.employer;
  for (const l of st.lines) money[`st_${l.id}`] = l.amount;
  money.net -= st.total;
  // أقساط السُلف: بيتخصم اللي المرتب يشيله بس، والباقي (loansShort) بيظهر عشان الـ HR يأجّل القسط
  // كل سلفة لوحدها (الأقدم الأول)، واللي اتخصم منها بيتسجل لما الشهر يتعتمد (loan_lines)
  const loans = (extras.loans || []).filter((l) => l.employee_id === emp.id);
  let room = Math.max(0, money.net);
  const loanLines = extras.periodKey ? loans.map((l) => {
    const due = loanInstallment(l, extras.periodKey);
    const taken = Math.round(Math.min(due, room) * 100) / 100; room -= taken;
    return { id: l.id, due, taken };
  }).filter((l) => l.due > 0) : [];
  money.loans = loanLines.reduce((s, l) => s + l.taken, 0);
  money.loansShort = loanLines.reduce((s, l) => s + l.due - l.taken, 0);
  money.net -= money.loans;
  // الصافي مابيقلش عن صفر: الخصومات اللي أكتر من المرتب مابتتاخدش (cut)، ومابتتنقلش للشهر اللي بعده
  money.cut = money.net < 0 ? -money.net : 0;
  money.net = Math.max(0, money.net);
  // مصروفات دفعها للشغل: بترجعله كاملة، من غير ضرايب ولا تأمينات ولا خصومات
  money.expenses = sum('expense');
  money.net += money.expenses;
  for (const k of Object.keys(money)) money[k] = Math.round(money[k] * 100) / 100;
  return {
    totals: t, money,
    statutoryLines: st.lines.map((l) => ({ ...l, amount: Math.round(l.amount * 100) / 100, employer: Math.round(l.employer * 100) / 100 })),
    allowanceLines: allowances.map((a) => ({ name: a.name, amount: Number(a.amount) })),
    loanLines,
  };
}

// الرصيد السنوي المتبقي لحد تاريخ معين
export function annualBalance(input) {
  const startDay = input.settings?.payroll_start_day ?? 28;
  const year = String(leaveYearOf(input.to || cairoToday(), startDay));
  const days = computeDays({ ...input, from: leaveYearRange(year, startDay).from });
  const rules = mergeRules(input.settings?.rules);
  const carried = carriedInto(input, year);
  const entitlement = Number(input.emp.annual_leave_days ?? rules.annual.default_days ?? 21) + carried;
  const used = days.reduce((s, d) => s + d.balanceDays, 0) + openingUsed(input.emp, year, year);
  return { entitlement, carried, used, remaining: Math.max(0, entitlement - used) };
}

// أيام مترحّلة لسنة معينة (اللي الـ HR اعتمدها من رصيد السنة اللي قبلها)
function carriedInto(input, year) {
  const y = (input.leaveYears || []).find((r) => r.status === 'approved' && Number(r.year) === Number(year) - 1);
  return y ? Number(y.carry_days || 0) : 0;
}
// «اتاخد قبل السيستم» بيتخصم من سنته بس
function openingUsed(emp, year, firstYear) {
  return Number(emp.opening_leave_year || firstYear) === Number(year) ? Number(emp.opening_leave_used || 0) : 0;
}

// رصيد السنة اللي خلصت بالفلوس: كل 14 يوم كاملين (من القاعدة) = شهر مرتب، والباقي كل يوم بيوميته العادية (المرتب ÷ 30)
export function leaveCash(emp, settings, days) {
  const n = Number(mergeRules(settings?.rules).annual.cash_month_days || settings?.daily_divisor || 30);
  const divisor = Number(settings?.daily_divisor || 30);
  const month = emp.pay_type === 'daily' ? Number(emp.daily_rate || 0) * divisor
    : emp.pay_type === 'hourly' ? Number(emp.hourly_rate || 0) * 8 * divisor : Number(emp.base_salary || 0);
  const full = Math.floor(days / n);
  return Math.round((full * month + (days - full * n) * (month / divisor)) * 100) / 100;
}

// أثر طلب قبل ما يتبعت: بنحسب الفترة مرة من غير الطلب ومرة كأنه اتوافق عليه
export function requestImpact(input, req) {
  const from = req.start_date < input.from ? req.start_date : input.from;
  const to = req.end_date > input.to ? req.end_date : input.to;
  const farFuture = to > (input.today || cairoToday()) ? to : (input.today || cairoToday());
  const base = { ...input, from, to, today: farFuture, nowMin: 24 * 60, settle: false };
  // الأيام الجاية مالهاش بصمات، فنعتبرها حضور عادي في الحالتين عشان الفرق يبقى أثر الطلب بس
  const fake = [];
  for (const d of eachDay(addDays(input.today || cairoToday(), 1), farFuture)) {
    const sch = scheduleOn(input, d);
    fake.push({ punched_at: `${d}T${fmtHM(sch.start)}:00` }, { punched_at: `${sch.end >= 1440 ? addDays(d, 1) : d}T${fmtHM(sch.end % 1440)}:00` });
  }
  const isLeave = !['late', 'early', 'half'].includes(req.type);
  const strip = (ps) => isLeave ? ps.filter((p) => p.punched_at.slice(0, 10) < req.start_date || p.punched_at.slice(0, 10) > req.end_date) : ps;
  const before = computeDays({ ...base, punches: [...input.punches, ...fake] });
  const r2 = { ...req, status: 'approved' };
  const after = computeDays({ ...base, punches: strip([...input.punches, ...fake]), requests: [...input.requests, r2] });
  const lines = [];
  let workDays = 0, balance = 0, deduct = 0, penalty = 0;
  for (let i = 0; i < after.length; i++) {
    const a = after[i], b = before[i];
    if (a.date < req.start_date || a.date > req.end_date) continue;
    if (isLeave && ['leave', 'sick', 'unpaid', 'mission'].includes(a.status)) workDays++;
    balance += a.balanceDays - b.balanceDays;
    deduct += (a.deductDays + a.permissionDays) - (b.deductDays + b.permissionDays);
    penalty += a.penaltyDays - b.penaltyDays;
    if (a.flags.length && isLeave) lines.push(`${a.date}: ${a.flags.join('، ')}`);
  }
  return { workDays, balance, deduct: round2(deduct), penalty: round2(penalty), lines, after };
}
const round2 = (n) => Math.round(n * 100) / 100;
const fmtHM = (m) => `${pad(Math.floor(m / 60))}:${pad(m % 60)}`;

// ---------- الاستقطاعات: تأمينات وضرايب وأي قاعدة تانية ----------
// قاعدة: { id, name, active, kind: 'percent'|'fixed'|'tax', base: 'insured'|'gross'|'base', rate, employer_rate,
//   min_base, max_base, amount, pre_tax, brackets: [{ upto, rate }] (سنوي), exemption (سنوي), scope: 'all'|'selected', employees: [] }
// والموظف: insured_wage (أجر الاشتراك) و deduction_overrides: { [id]: { off } | { amount } | { rate } }
export function ruleApplies(rule, emp) {
  if (!rule.active) return false;
  const o = emp.deduction_overrides?.[rule.id];
  if (o?.off) return false;
  if (o?.on) return true;
  return rule.scope !== 'selected' || (rule.employees || []).includes(emp.id);
}

export function progressiveTax(annual, brackets) {
  let tax = 0; let low = 0;
  for (const b of brackets || []) {
    const top = b.upto == null || b.upto === '' ? Infinity : Number(b.upto);
    if (annual > low) tax += (Math.min(annual, top) - low) * Number(b.rate || 0) / 100;
    if (annual <= top) break;
    low = top;
  }
  return tax;
}

export function statutory(emp, settings, gross, taxGross = gross) {
  const rules = (settings?.deductions || []).filter((r) => ruleApplies(r, emp));
  const lines = []; let preTax = 0;
  const clamp = (v, r) => Math.min(r.max_base ? Number(r.max_base) : Infinity, Math.max(r.min_base ? Number(r.min_base) : 0, v));
  const baseOf = (r) => (r.base === 'insured' ? clamp(Number(emp.insured_wage ?? emp.base_salary ?? 0), r) : r.base === 'base' ? Number(emp.base_salary || 0) : gross);
  // الأول اللي مش ضريبة (التأمينات بتتخصم من وعاء الضريبة)، وبعدين الضريبة
  for (const r of rules.filter((x) => x.kind !== 'tax')) {
    const o = emp.deduction_overrides?.[r.id] || {};
    const amount = o.amount != null && o.amount !== '' ? Number(o.amount)
      : r.kind === 'fixed' ? Number(r.amount || 0) : baseOf(r) * Number(o.rate ?? r.rate ?? 0) / 100;
    const employer = r.kind === 'percent' && r.employer_rate ? baseOf(r) * Number(r.employer_rate) / 100 : 0;
    if (r.pre_tax) preTax += amount;
    lines.push({ id: r.id, name: r.name, amount, employer });
  }
  for (const r of rules.filter((x) => x.kind === 'tax')) {
    const o = emp.deduction_overrides?.[r.id] || {};
    const annual = Math.max(0, (taxGross - preTax) * 12 - Number(r.exemption || 0));
    const amount = o.amount != null && o.amount !== '' ? Number(o.amount) : progressiveTax(annual, r.brackets) / 12;
    lines.push({ id: r.id, name: r.name, amount, employer: 0 });
  }
  return { lines, total: lines.reduce((a, l) => a + l.amount, 0), employer: lines.reduce((a, l) => a + l.employer, 0) };
}
