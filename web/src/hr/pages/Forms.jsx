import React, { useMemo, useState } from 'react';
import { supabase, audit } from '../lib/supabase.js';
import { employeePeriod, teamName } from '../lib/data.js';
import { periodFor } from '../lib/engine.js';
import { money, dayLabel } from '../lib/format.js';
import { printHtml, esc } from '../components/PayExtras.jsx';
import { toast } from '../components/ui.jsx';
import { kickPush } from '../../lib/app.js';

// النماذج والخطابات: كل نموذج يتطبع فاضي (يتملى باليد) أو باسم موظف، واللي زي الإنذار والجزاء يتسجل في ملفه.
const D = (v) => (v ? esc(v) : '<span class="dots"></span>');
const date = (v) => (v ? esc(new Date(`${v}T00:00:00`).toLocaleDateString('ar-EG', { year: 'numeric', month: 'long', day: 'numeric' })) : '<span class="dots"></span>');
const who = (e) => (e ? `السيد/ ${esc(e.full_name)}${e.code ? ` — كود ${esc(e.code)}` : ''}${e.job_title ? ` — ${esc(e.job_title)}` : ''}` : 'السيد/ <span class="dots" style="min-width:240px"></span> — كود <span class="dots" style="min-width:60px"></span>');
const lines = (n) => Array.from({ length: n }, () => '<div class="dots" style="display:block;margin:10px 0"></div>').join('');

// group, kind (للسجل), title, fields, register, body(e, f, ctx)
export const FORMS = [
  { id: 'notice', group: 'الانضباط', kind: 'notice', title: 'لفت نظر', register: true,
    fields: [['subject', 'المخالفة', 'textarea'], ['date', 'التاريخ', 'date']],
    body: (e, f) => `<p>${who(e)}</p><p>نلفت نظرك إلى ما بدر منك بتاريخ ${date(f.date)} وهو:</p><div class="box">${f.subject ? esc(f.subject) : lines(3)}</div>
      <p>ونرجو عدم تكرار ذلك مستقبلاً حرصاً على حسن سير العمل، وفي حالة التكرار سيتم اتخاذ الإجراء المناسب طبقاً للائحة الجزاءات.</p>` },
  { id: 'warning', group: 'الانضباط', kind: 'warning', title: 'إنذار كتابي', register: true,
    fields: [['level', 'الإنذار', 'select', ['أول', 'تاني', 'نهائي']], ['subject', 'المخالفة', 'textarea'], ['date', 'تاريخ المخالفة', 'date']],
    body: (e, f) => `<p>${who(e)}</p><p class="center"><b>إنذار ${D(f.level)}</b></p><p>نظراً لما بدر منك بتاريخ ${date(f.date)} من مخالفة وهي:</p><div class="box">${f.subject ? esc(f.subject) : lines(3)}</div>
      <p>فإننا نوجه إليك هذا الإنذار، ونحذرك من تكرار ذلك، وإلا ستضطر الإدارة لتوقيع الجزاء المناسب طبقاً للائحة الجزاءات وقانون العمل.</p>` },
  { id: 'penalty', group: 'الانضباط', kind: 'penalty', title: 'قرار جزاء', register: true,
    fields: [['subject', 'المخالفة', 'textarea'], ['days', 'الجزاء (خصم أيام)', 'number'], ['date', 'تاريخ المخالفة', 'date']],
    body: (e, f) => `<p class="center"><b>قرار جزاء</b></p><p>بعد الاطلاع على لائحة الجزاءات، وعلى ما نُسب إلى ${who(e)} بتاريخ ${date(f.date)} وهو:</p><div class="box">${f.subject ? esc(f.subject) : lines(3)}</div>
      <p><b>قررنا:</b> مجازاته بخصم ${D(f.days)} يوم من أجره، ويُخطر الموظف بهذا القرار ويُحفظ في ملفه.</p>` },
  { id: 'investigation', group: 'الانضباط', kind: 'investigation', title: 'استدعاء للتحقيق', register: true,
    fields: [['subject', 'موضوع التحقيق', 'textarea'], ['date', 'ميعاد التحقيق', 'date'], ['time', 'الساعة', 'text']],
    body: (e, f) => `<p>${who(e)}</p><p>يُرجى الحضور للتحقيق معك يوم ${date(f.date)} الساعة ${D(f.time)} بمقر الإدارة، وذلك بشأن:</p><div class="box">${f.subject ? esc(f.subject) : lines(3)}</div>
      <p>وفي حالة عدم الحضور يُعتبر ذلك تنازلاً منك عن حقك في الدفاع، ويتم التصرف طبقاً للائحة.</p>` },
  { id: 'investigation_record', group: 'الانضباط', kind: 'investigation', title: 'محضر تحقيق', register: false,
    fields: [['subject', 'الموضوع', 'text'], ['date', 'التاريخ', 'date']],
    body: (e, f) => `<p class="center"><b>محضر تحقيق</b></p><p>إنه في يوم ${date(f.date)}، تم التحقيق مع ${who(e)} بشأن: ${D(f.subject)}</p>
      ${[1, 2, 3, 4].map((i) => `<p><b>س${i}:</b></p>${lines(1)}<p><b>ج${i}:</b></p>${lines(2)}`).join('')}<p><b>رأي المحقق:</b></p>${lines(3)}<p>توقيع المحقق: <span class="dots"></span></p>` },
  { id: 'absence', group: 'الانضباط', kind: 'warning', title: 'إنذار انقطاع عن العمل', register: true,
    fields: [['from', 'منقطع من يوم', 'date'], ['days', 'عدد الأيام', 'number']],
    body: (e, f) => `<p>${who(e)}</p><p>نحيطك علماً بأنك منقطع عن العمل بدون إذن أو عذر مقبول منذ يوم ${date(f.from)}، أي لمدة ${D(f.days)} يوم.</p>
      <p>وعليه نُنذرك بضرورة العودة إلى العمل فوراً وتقديم ما يبرر غيابك، وإلا سنضطر لاتخاذ الإجراءات المنصوص عليها في قانون العمل.</p>` },

  { id: 'debt', group: 'الفلوس والعهد', kind: 'debt', title: 'إقرار مديونية', register: true,
    fields: [['amount', 'المبلغ', 'number'], ['reason', 'السبب', 'textarea'], ['installment', 'هيتسدد بقسط شهري', 'number']],
    body: (e, f) => `<p class="center"><b>إقرار مديونية</b></p><p>أقر أنا ${who(e)} بأنني مدين للشركة بمبلغ ${f.amount ? money(+f.amount) : '<span class="dots"></span>'} جنيه مصري، وذلك قيمة:</p>
      <div class="box">${f.reason ? esc(f.reason) : lines(2)}</div><p>وأتعهد بسداده ${f.installment ? `على أقساط شهرية قيمة كل قسط ${money(+f.installment)} جنيه تُخصم من مرتبي` : 'في موعد أقصاه <span class="dots"></span>'}، وفي حالة تركي العمل يُخصم الباقي من مستحقاتي.</p>
      <p>وهذا إقرار مني بذلك.</p><p>الرقم القومي: <span class="dots" style="min-width:220px"></span></p>` },
  { id: 'loan', group: 'الفلوس والعهد', kind: 'loan', title: 'إقرار استلام سلفة', register: true,
    fields: [['amount', 'مبلغ السلفة', 'number'], ['installment', 'القسط الشهري', 'number'], ['date', 'تاريخ الاستلام', 'date']],
    body: (e, f) => `<p class="center"><b>إقرار استلام سلفة</b></p><p>أقر أنا ${who(e)} بأنني استلمت من الشركة بتاريخ ${date(f.date)} مبلغ ${f.amount ? money(+f.amount) : '<span class="dots"></span>'} جنيه مصري كسلفة،
      وأوافق على خصمها من مرتبي على أقساط شهرية قيمة كل قسط ${f.installment ? money(+f.installment) : '<span class="dots"></span>'} جنيه، وفي حالة تركي العمل يُخصم الباقي من مستحقاتي.</p>` },
  { id: 'custody', group: 'الفلوس والعهد', kind: 'custody', title: 'إقرار استلام عهدة', register: true,
    fields: [['items', 'العهدة (كل بند في سطر)', 'textarea'], ['date', 'التاريخ', 'date']],
    body: (e, f) => `<p class="center"><b>إقرار استلام عهدة</b></p><p>أقر أنا ${who(e)} بأنني استلمت بتاريخ ${date(f.date)} العهدة الآتية بحالة جيدة:</p>
      <table class="grid" style="width:100%"><tr><th>#</th><th>البند</th><th>العدد / الحالة</th></tr>${(f.items ? f.items.split('\n').filter(Boolean) : ['', '', '', '', '']).map((x, i) => `<tr><td class="c">${i + 1}</td><td>${esc(x)}</td><td></td></tr>`).join('')}</table>
      <p>وأتعهد بالمحافظة عليها وتسليمها عند الطلب أو عند ترك العمل، وأتحمل قيمة أي تلف أو فقد بسبب إهمالي.</p>` },
  { id: 'payroll_sheet', group: 'الفلوس والعهد', kind: null, title: 'كشف توقيعات استلام المرتب', noEmployee: true,
    fields: [['month', 'عن شهر', 'text']],
    body: (e, f, ctx) => `<p class="center"><b>كشف استلام مرتبات ${D(f.month)}</b></p><table class="grid" style="width:100%"><tr><th>#</th><th>الاسم</th><th>الكود</th><th>الصافي</th><th>التوقيع</th></tr>
      ${ctx.employees.filter((x) => x.active).map((x, i) => `<tr><td class="c">${i + 1}</td><td>${esc(x.full_name)}</td><td class="c">${esc(x.code || '')}</td><td></td><td style="width:30%"></td></tr>`).join('')}</table>` },

  { id: 'leave_form', group: 'الإجازات والأذونات', kind: null, title: 'طلب إجازة', register: false,
    fields: [['type', 'النوع', 'select', ['اعتيادية', 'عارضة', 'مرضية', 'بدون مرتب']], ['from', 'من', 'date'], ['to', 'لـ', 'date']],
    body: (e, f) => `<p class="center"><b>طلب إجازة</b></p><p>مقدمه: ${who(e)}</p><p>أرجو التكرم بالموافقة على منحي إجازة ${D(f.type)} من يوم ${date(f.from)} إلى يوم ${date(f.to)}.</p>
      <p>السبب:</p>${lines(2)}<p>رأي المدير المباشر: <span class="dots" style="min-width:300px"></span></p><p>☐ موافق &nbsp;&nbsp; ☐ غير موافق</p>` },
  { id: 'permission_form', group: 'الإجازات والأذونات', kind: null, title: 'طلب إذن', register: false,
    fields: [['type', 'النوع', 'select', ['تأخير', 'انصراف بدري', 'خروج أثناء العمل']], ['date', 'اليوم', 'date'], ['time', 'من الساعة / لحد الساعة', 'text']],
    body: (e, f) => `<p class="center"><b>طلب إذن</b></p><p>مقدمه: ${who(e)}</p><p>أرجو الموافقة على إذن ${D(f.type)} يوم ${date(f.date)} ${f.time ? esc(f.time) : 'من الساعة <span class="dots" style="min-width:80px"></span> لحد الساعة <span class="dots" style="min-width:80px"></span>'}.</p>
      <p>السبب:</p>${lines(2)}<p>☐ موافق &nbsp;&nbsp; ☐ غير موافق</p>` },

  { id: 'resignation', group: 'نهاية الخدمة', kind: 'resignation', title: 'استقالة', register: true,
    fields: [['last', 'آخر يوم شغل', 'date']],
    body: (e, f) => `<p>السادة/ إدارة الشركة</p><p>أتقدم أنا ${who(e)} باستقالتي من العمل بالشركة، على أن يكون آخر يوم عمل لي هو ${date(f.last)}، وذلك لظروف خاصة.</p>
      <p>وأتعهد بتسليم ما بعهدتي قبل ذلك التاريخ. وتفضلوا بقبول فائق الاحترام.</p>` },
  { id: 'clearance', group: 'نهاية الخدمة', kind: 'clearance', title: 'إخلاء طرف', register: true,
    fields: [['last', 'آخر يوم شغل', 'date']],
    body: (e, f) => `<p class="center"><b>إخلاء طرف</b></p><p>${who(e)} — آخر يوم عمل: ${date(f.last)}</p>
      <table class="grid" style="width:100%"><tr><th>الجهة</th><th>لا يوجد عليه شيء / الملاحظات</th><th>الاسم والتوقيع</th></tr>
      ${['المدير المباشر', 'المخازن والعهد', 'الحسابات (سُلف ومديونيات)', 'الأجهزة والحسابات (لابتوب، إيميل، كلمات سر)', 'شؤون الموظفين'].map((x) => `<tr><td>${x}</td><td style="width:40%"></td><td style="width:25%"></td></tr>`).join('')}</table>` },
  { id: 'final', group: 'نهاية الخدمة', kind: 'final', title: 'مخالصة نهائية', register: true,
    fields: [['amount', 'المبلغ المستلم', 'number'], ['last', 'آخر يوم شغل', 'date']],
    body: (e, f) => `<p class="center"><b>مخالصة نهائية</b></p><p>أقر أنا ${who(e)} بأنني استلمت من الشركة مبلغ ${f.amount ? money(+f.amount) : '<span class="dots"></span>'} جنيه مصري، وهو كامل مستحقاتي عن فترة عملي حتى ${date(f.last)}
      من أجر وبدلات ورصيد إجازات وأي مستحقات أخرى، وأنه لا يحق لي مطالبة الشركة بأي مبالغ أخرى، وهذه مخالصة نهائية مني بذلك.</p><p>الرقم القومي: <span class="dots" style="min-width:220px"></span></p>` },

  { id: 'experience', group: 'شهادات', kind: 'certificate', title: 'شهادة خبرة', register: true,
    fields: [['to', 'لحد تاريخ (فاضي = لسه شغال)', 'date']],
    body: (e, f) => `<p class="center"><b>شهادة خبرة</b></p><p>تشهد الشركة بأن ${who(e)} قد عمل لديها${e?.job_title ? ` بوظيفة ${esc(e.job_title)}` : ' بوظيفة <span class="dots"></span>'} في الفترة من ${date(e?.hire_date)} ${f.to ? `حتى ${date(f.to)}` : 'وحتى تاريخه'}،
      وكان طوال فترة عمله مثالاً للالتزام وحسن الخلق. وقد أُعطيت له هذه الشهادة بناءً على طلبه دون أدنى مسؤولية على الشركة.</p>` },
  { id: 'salary_cert', group: 'شهادات', kind: 'certificate', title: 'شهادة مفردات مرتب', register: true,
    fields: [['to_whom', 'مقدمة إلى', 'text']],
    body: (e, f, ctx) => {
      const p = e ? employeePeriod(ctx, e, periodFor(ctx.today, ctx.settings.payroll_start_day)) : null;
      const al = (e?.allowances || []).filter((a) => Number(a.amount));
      return `<p class="center"><b>شهادة مفردات مرتب</b></p><p>مقدمة إلى: ${D(f.to_whom || 'من يهمه الأمر')}</p><p>تشهد الشركة بأن ${who(e)} يعمل لديها منذ ${date(e?.hire_date)}، ومفردات مرتبه الشهري كالآتي:</p>
        <table class="grid" style="width:70%"><tr><td>الأساسي</td><td class="c">${e ? money(e.base_salary) : ''}</td></tr>${al.map((a) => `<tr><td>بدل ${esc(a.name)}</td><td class="c">${money(a.amount)}</td></tr>`).join('')}
        <tr><td><b>الإجمالي</b></td><td class="c"><b>${e ? money(Number(e.base_salary || 0) + al.reduce((s, a) => s + Number(a.amount), 0)) : ''}</b></td></tr>${p?.money.statutory ? `<tr><td>الاستقطاعات (تأمينات وضرايب)</td><td class="c">${money(p.money.statutory)}</td></tr>` : ''}</table>
        <p>وقد أُعطيت له هذه الشهادة بناءً على طلبه دون أدنى مسؤولية على الشركة.</p>`;
    } },
  { id: 'to_whom', group: 'شهادات', kind: 'certificate', title: 'خطاب لمن يهمه الأمر', register: true,
    fields: [['purpose', 'الغرض', 'text']],
    body: (e, f) => `<p class="center"><b>إلى من يهمه الأمر</b></p><p>تشهد الشركة بأن ${who(e)} يعمل لديها منذ ${date(e?.hire_date)} وحتى تاريخه${e?.job_title ? ` بوظيفة ${esc(e.job_title)}` : ''}.</p>
      <p>وقد أُعطي هذا الخطاب بناءً على طلبه لتقديمه إلى ${D(f.purpose)} دون أدنى مسؤولية على الشركة.</p>` },
  { id: 'hiring', group: 'شهادات', kind: 'hiring', title: 'قرار تعيين', register: true,
    fields: [['job', 'الوظيفة', 'text'], ['salary', 'المرتب', 'number'], ['start', 'يبدأ من', 'date'], ['probation', 'فترة الاختبار (شهور)', 'number']],
    body: (e, f) => `<p class="center"><b>قرار تعيين</b></p><p>قررت الشركة تعيين ${who(e)} بوظيفة ${D(f.job || e?.job_title)} اعتباراً من ${date(f.start || e?.hire_date)}، بأجر شهري ${f.salary ? money(+f.salary) : e ? money(e.base_salary) : '<span class="dots"></span>'} جنيه،
      ${f.probation ? `وتحت الاختبار لمدة ${esc(f.probation)} شهور` : 'وتحت الاختبار لمدة <span class="dots" style="min-width:40px"></span> شهور'}، وعلى الإدارات المختصة تنفيذ هذا القرار.</p>` },
  { id: 'attendance_sheet', group: 'كشوف', kind: null, title: 'كشف حضور يدوي (شهر)', noEmployee: true,
    fields: [['month', 'الشهر', 'text']],
    body: (e, f, ctx) => `<p class="center"><b>كشف حضور وانصراف ${D(f.month)}</b></p><table class="grid" style="width:100%;font-size:11px"><tr><th>الاسم</th>${Array.from({ length: 31 }, (_, i) => `<th>${i + 1}</th>`).join('')}</tr>
      ${ctx.employees.filter((x) => x.active).map((x) => `<tr><td>${esc(x.full_name)}</td>${'<td></td>'.repeat(31)}</tr>`).join('')}</table>` },
];

export const LETTER_TITLES = Object.fromEntries(FORMS.map((f) => [f.id, f.title]));
const KIND_LABEL = { notice: 'لفت نظر', warning: 'إنذار', penalty: 'جزاء', investigation: 'تحقيق', debt: 'مديونية', loan: 'سلفة', custody: 'عهدة', resignation: 'استقالة', clearance: 'إخلاء طرف', final: 'مخالصة', certificate: 'شهادة', hiring: 'تعيين' };

export function printForm(form, emp, f, ctx) {
  const company = ctx.settings.company_name || '';
  const head = `<div class="head"><b>${esc(company)}</b><span>التاريخ: ${date(f.letter_date || ctx.today)}</span></div><h1 class="center">${esc(form.title)}</h1>`;
  printHtml(`${form.title}${emp ? ` - ${emp.full_name}` : ''}`, head + form.body(emp, f, ctx), { signatures: !form.noEmployee });
}

export function LettersList({ ctx, emp, reload, me }) {
  const list = (ctx.letters || []).filter((l) => !emp || l.employee_id === emp.id);
  async function del(l) {
    if (!confirm(`تمسح «${l.title}» من السجل؟`)) return;
    const { error } = await supabase.from('hr_letters').delete().eq('id', l.id);
    if (error) return toast(error.message);
    await audit(me.id, 'letter_delete', { id: l.id }); reload();
  }
  if (!list.length) return <div className="muted">مفيش خطابات متسجلة.</div>;
  return (
    <div className="scroll"><table className="t">
      <thead><tr><th scope="col">التاريخ</th>{!emp && <th scope="col">الموظف</th>}<th scope="col">النوع</th><th scope="col">الخطاب</th><th scope="col"></th></tr></thead>
      <tbody>{list.map((l) => {
        const e = ctx.employees.find((x) => x.id === l.employee_id);
        const form = FORMS.find((x) => x.id === l.data?.form);
        return (
          <tr key={l.id}>
            <td>{dayLabel(l.letter_date, false)}</td>
            {!emp && <td><a href={`#/hr/employee/${l.employee_id}`}>{e?.full_name || '—'}</a></td>}
            <td><span className={`chip ${['warning', 'penalty', 'notice', 'investigation'].includes(l.kind) ? 'c-amber' : 'c-gray'}`}>{KIND_LABEL[l.kind] || l.kind}</span></td>
            <td>{l.title}{l.body ? <div className="muted small">{l.body}</div> : null}</td>
            <td style={{ whiteSpace: 'nowrap' }}>
              {form && e && <button className="btn sm" onClick={() => printForm(form, e, { ...(l.data?.fields || {}), letter_date: l.letter_date }, ctx)}>اطبع تاني</button>}
              {me && <button className="btn sm" onClick={() => del(l)} aria-label="امسح">✕</button>}
            </td>
          </tr>
        );
      })}</tbody>
    </table></div>
  );
}

export default function Forms({ me, ctx, reload, query }) {
  const [id, setId] = useState(query?.get('f') || 'warning');
  const [empId, setEmpId] = useState(query?.get('e') || '');
  const [f, setF] = useState({});
  const [tab, setTab] = useState('forms');
  const form = FORMS.find((x) => x.id === id) || FORMS[0];
  const emp = ctx.employees.find((e) => e.id === empId) || null;
  const groups = useMemo(() => [...new Set(FORMS.map((x) => x.group))], []);
  const set = (k) => (e) => setF({ ...f, [k]: e.target.value });

  async function register() {
    if (!emp) return toast('اختار الموظف الأول');
    const subject = f.subject || f.reason || f.items || f.purpose || '';
    const title = form.id === 'warning' ? `إنذار ${f.level || ''}`.trim() : form.title;
    const { error } = await supabase.from('hr_letters').insert({
      employee_id: emp.id, kind: form.kind, title, body: subject ? subject.slice(0, 500) : null,
      letter_date: ctx.today, data: { form: form.id, fields: f }, created_by: me.id,
    });
    if (error) return toast(error.message);
    await audit(me.id, 'letter_add', { employee_id: emp.id, form: form.id });
    kickPush(true); toast('اتسجل في ملف الموظف'); reload();
  }
  const warnings = emp ? (ctx.letters || []).filter((l) => l.employee_id === emp.id && ['warning', 'penalty', 'notice'].includes(l.kind)) : [];

  return (
    <div className="page">
      <div className="between"><h1>النماذج والخطابات</h1>
        <div className="pills">{[['forms', 'النماذج'], ['log', `سجل الخطابات (${(ctx.letters || []).length})`]].map(([k, l]) => <button key={k} className={`pill ${tab === k ? 'on' : ''}`} onClick={() => setTab(k)}>{l}</button>)}</div>
      </div>
      {tab === 'log' ? <div className="card"><LettersList ctx={ctx} reload={reload} me={me} /></div> : (
        <div className="row">
          <div className="grow card" style={{ maxWidth: 340 }}>
            {groups.map((g) => (
              <div key={g} className="stack" style={{ gap: 4 }}>
                <div className="muted small bold">{g}</div>
                {FORMS.filter((x) => x.group === g).map((x) => (
                  <button key={x.id} className={`btn sm ${x.id === form.id ? 'primary' : ''}`} style={{ justifyContent: 'flex-start' }} onClick={() => { setId(x.id); setF({}); if (window.innerWidth < 820) setTimeout(() => document.getElementById('form-card')?.scrollIntoView({ behavior: 'smooth' }), 50); }}>{x.title}</button>
                ))}
              </div>
            ))}
          </div>
          <div className="grow2 card" id="form-card" style={{ scrollMarginTop: 70 }}>
            <h2>{form.title}</h2>
            {!form.noEmployee && <label className="f">الموظف
              <select value={empId} onChange={(e) => setEmpId(e.target.value)}>
                <option value="">— فاضي (يتملى باليد) —</option>
                {ctx.employees.filter((e) => e.active || e.id === empId).map((e) => <option key={e.id} value={e.id}>{e.full_name}{e.code ? ` (${e.code})` : ''}{teamName(ctx, e.team_id) ? ` · ${teamName(ctx, e.team_id)}` : ''}</option>)}
              </select></label>}
            {warnings.length > 0 && <div className="amber small">عنده {warnings.length} خطاب انضباط قبل كده: {warnings.map((w) => w.title).join('، ')}</div>}
            {form.fields.map(([k, label, type, opts]) => (
              <label key={k} className="f">{label}
                {type === 'textarea' ? <textarea rows={3} value={f[k] || ''} onChange={set(k)} />
                  : type === 'select' ? <select value={f[k] || ''} onChange={set(k)}><option value="">—</option>{opts.map((o) => <option key={o}>{o}</option>)}</select>
                  : <input type={type} value={f[k] || ''} onChange={set(k)} />}
              </label>
            ))}
            <div className="muted small">اللي تسيبه فاضي بيطلع خط تكتب عليه باليد.</div>
            <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
              <button className="btn" onClick={() => printForm(form, emp, f, ctx)}>اطبع</button>
              {form.register && emp && <button className="btn primary" onClick={() => { printForm(form, emp, f, ctx); register(); }}>اطبع وسجّل في ملفه</button>}
            </div>
            {form.id === 'penalty' && <div className="muted small">الخصم نفسه بيتعمل من صفحة الموظف ← المرتب ← جزاء، عشان يدخل في حساب المرتب.</div>}
          </div>
        </div>
      )}
    </div>
  );
}
