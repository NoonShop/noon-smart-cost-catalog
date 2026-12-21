import { useState } from 'react'
import { teamSectionsInfo, teamSectionSave, teamSectionMember, teamSetAway, getWorkHours, setWorkHours, teamSectionCycleSave, teamSectionMemberCap } from '@api'
import { setWorkCalendar } from '../lib/team.js'
import { useLoad, Loading, ErrorBox, Notice } from '../ui.jsx'
import { errorText } from '../lib/format.js'
import { CHECK_LABEL } from '../lib/work.js'
import './TeamWork.css'

const AUTO_OK = ['rejection', 'content', 'images', 'price', 'buybox', 'cost', 'stagnant']
const ROLE_TEXT = { '': 'مش في القسم', employee: 'موظف', supervisor: 'مشرف' }

// Settings → «أقسام الفريق»: sections, who works in / supervises each, who is away (managers edit, others read)
export default function TeamSections() {
  const info = useLoad(() => teamSectionsInfo(), [])
  const [open, setOpen] = useState(null)
  const [msg, setMsg] = useState(null)
  const [adding, setAdding] = useState('')
  if (info.error) return <ErrorBox error={info.error} onRetry={info.reload} />
  if (info.loading && !info.data) return <Loading />
  const d = info.data; const m = d.me.manager
  const done = (text) => { setMsg({ ok: true, text }); info.reload() }
  const fail = (e) => setMsg({ ok: false, text: errorText(e) })

  return (
    <div className="team-sections">
      <p className="muted">كل قسم ليه موظفين ومشرفين. القسم اللي مفيهوش موظفين محددين، أي حد معاه صلاحية «يستلم مهام» يقدر يشتغل فيه. المشرف يوزّع ويراجع ويعتمد بنود قسمه، والمدير بيعمل كده في كل الأقسام.</p>
      {msg && <Notice tone={msg.ok ? 'ok' : 'bad'}>{msg.text}</Notice>}

      <WorkHours manager={m} onDone={(t) => setMsg({ ok: true, text: t })} onFail={fail} />
      <Holidays />

      <section className="card">
        <h3>الفريق</h3>
        <div className="away-list">
          {d.team.filter((p) => p.can_work).map((p) => (
            <label key={p.id} className="check-inline">
              <input type="checkbox" checked={p.away} disabled={!m}
                onChange={async (e) => {
                  const away = e.target.checked   // read before awaiting: the controlled box snaps back
                  const release = away && window.confirm(`ترجّع بنود ${p.name} المفتوحة للطابور؟`)
                  try { const n = await teamSetAway(p.id, away, release); done(away ? `${p.name} في إجازة${n ? `، ورجع ${n} بند للطابور` : ''}` : `${p.name} رجع من الإجازة`) } catch (er) { fail(er) }
                }} />
              {p.name} في إجازة
            </label>
          ))}
        </div>
        <p className="muted small">اللي في إجازة التوزيع الآلي بيتخطاه، وبنود المنتجات اللي هو صاحبها تروح لزميله في القسم مؤقتًا. اللي ليه إجازة أو مأمورية متوافق عليها في «شؤون الموظفين» بيتعلّم هنا لوحده أول يوم فيها ويرجع لوحده لما تخلص.</p>
      </section>

      {d.sections.map((s) => (
        <SectionCard key={s.id} s={s} team={d.team} manager={m} open={open === s.id} onToggle={() => setOpen(open === s.id ? null : s.id)} onDone={done} onFail={fail} />
      ))}

      {m && (
        <form className="card row-gap" onSubmit={async (e) => { e.preventDefault(); try { await teamSectionSave({ name: adding, sla: 16, active: true, auto: false }); setAdding(''); done('القسم اتضاف') } catch (er) { fail(er) } }}>
          <input value={adding} onChange={(e) => setAdding(e.target.value)} placeholder="اسم قسم جديد" maxLength={60} aria-label="اسم قسم جديد" />
          <button type="submit" className="btn btn-sm" disabled={adding.trim().length < 2}>+ ضيف قسم</button>
          <span className="muted small">الأقسام الجديدة بيراجعها حد من الإدارة.</span>
        </form>
      )}
    </div>
  )
}

function SectionCard({ s, team, manager, open, onToggle, onDone, onFail }) {
  const [f, setF] = useState(null)
  const edit = f || { name: s.name, sla: s.sla_hours, active: s.active, auto: s.auto_create, steps: s.steps.join('\n'), reasons: s.reasons.join('\n') }
  const set = (k, v) => setF({ ...edit, [k]: v })
  const roleOf = (u) => s.members.find((x) => x.user === u)?.role || ''
  const sup = s.members.filter((x) => x.role === 'supervisor').length
  const emp = s.members.filter((x) => x.role === 'employee').length
  const save = async () => {
    try {
      await teamSectionSave({ id: s.id, name: edit.name, sla: Number(edit.sla), active: edit.active, auto: edit.auto,
        steps: edit.steps.split('\n').map((x) => x.trim()).filter(Boolean), reasons: edit.reasons.split('\n').map((x) => x.trim()).filter(Boolean) })
      setF(null); onDone(`«${edit.name}» اتحفظ`)
    } catch (e) { onFail(e) }
  }
  return (
    <section className={`card section-card ${s.active ? '' : 'off'}`}>
      <button type="button" className="section-card-head" onClick={onToggle} aria-expanded={open}>
        <strong>{s.name}</strong>
        {!s.active && <span className="badge">مقفول</span>}
        {s.auto_create && <span className="badge badge-ok">بيعمل بنوده لوحده</span>}
        <span className="muted small">{s.term === 'long' ? 'مهمة طويلة' : 'مهمة قصيرة'}{s.distribute ? ' · توزيع آلي' : ''} · {s.check_kind === 'human' ? 'مراجعة بشرية' : s.check_kind === 'sales' ? 'بتتقاس بالمبيعات' : 'مراجعة أوتوماتيك'} · المهلة {s.sla_hours / 8 >= 1 ? `${+(s.sla_hours / 8).toFixed(1)} يوم شغل` : `${s.sla_hours} ساعة`}</span>
        <span className="muted small">{sup ? `${sup} مشرف` : 'من غير مشرف'} · {emp ? `${emp} موظف` : 'مفتوح لكل الفريق'}</span>
        <span className="muted small">مفتوح {s.open}{s.queue ? ` · في الطابور ${s.queue}` : ''}</span>
      </button>
      {open && (
        <div className="section-card-body">
          <p className="muted small">{CHECK_LABEL[s.check_kind]}</p>
          <div className="member-grid">
            {team.map((p) => (
              <label key={p.id} className="field">{p.name}
                <select value={roleOf(p.id)} disabled={!manager} onChange={async (e) => {
                  const v = e.target.value
                  try { await teamSectionMember(s.id, p.id, v || null); onDone(`${p.name}: ${ROLE_TEXT[v]} في «${s.name}»`) } catch (er) { onFail(er) }
                }}>
                  {Object.entries(ROLE_TEXT).map(([k, l]) => <option key={k} value={k}>{l}</option>)}
                </select>
              </label>
            ))}
          </div>
          <Cycle s={s} team={team} manager={manager} onDone={onDone} onFail={onFail} />
          {manager && (
            <>
              <div className="field-row">
                <label className="field">الاسم<input value={edit.name} onChange={(e) => set('name', e.target.value)} maxLength={60} /></label>
                <label className="field">المهلة (ساعات شغل، اليوم = 8)<input type="number" min="1" max="400" value={edit.sla} onChange={(e) => set('sla', e.target.value)} /></label>
              </div>
              <label className="check-inline"><input type="checkbox" checked={edit.active} onChange={(e) => set('active', e.target.checked)} /> القسم شغّال</label>
              {AUTO_OK.includes(s.code) && (
                <label className="check-inline"><input type="checkbox" checked={edit.auto} onChange={(e) => set('auto', e.target.checked)} />
                  يعمل بنوده لوحده كل ليلة من المشاكل الجديدة (لحد 200 بند في الليلة)</label>
              )}
              <div className="field-row">
                <label className="field">خطوات قبل التسليم (سطر لكل خطوة)<textarea rows={4} value={edit.steps} onChange={(e) => set('steps', e.target.value)} /></label>
                <label className="field">أسباب الرجوع الجاهزة (سطر لكل سبب)<textarea rows={4} value={edit.reasons} onChange={(e) => set('reasons', e.target.value)} /></label>
              </div>
              <div className="row-gap">
                <button type="button" className="btn btn-primary btn-sm" onClick={save} disabled={!f}>احفظ القسم</button>
                {f && <button type="button" className="btn btn-ghost btn-sm" onClick={() => setF(null)}>تراجع</button>}
              </div>
            </>
          )}
        </div>
      )}
    </section>
  )
}

// ---------------------------------------------------------------- the cycle (0097): short/long, Noon review days, waiting period, filling
function Cycle({ s, team, manager, onDone, onFail }) {
  const init = { term: s.term || 'short', review_days: s.review_days ?? '', wait_days: s.wait_days ?? 7, min_units: s.success?.min_units ?? 1,
    min_lift_pct: s.success?.min_lift_pct ?? 20, distribute: !!s.distribute, fill_mode: s.fill_mode || 'order' }
  const [c, setC] = useState(null)
  const v = c || init
  const set = (k, x) => setC({ ...v, [k]: x })
  const emps = s.members.filter((m) => m.role === 'employee').sort((a, b) => (a.sort || 0) - (b.sort || 0))
  const name = (u) => team.find((p) => p.id === u)?.name || 'عضو'
  const save = async () => {
    try {
      await teamSectionCycleSave(s.id, { ...v, review_days: v.review_days === '' ? null : Number(v.review_days), wait_days: Number(v.wait_days),
        min_units: Number(v.min_units), min_lift_pct: Number(v.min_lift_pct) })
      setC(null); onDone(`دورة «${s.name}» اتحفظت`)
    } catch (e) { onFail(e) }
  }
  const cap = async (m, sort, daily) => {
    try { await teamSectionMemberCap(s.id, m.user, sort, daily === '' || daily == null ? null : Number(daily)); onDone(`${name(m.user)} في «${s.name}» اتحفظ`) } catch (e) { onFail(e) }
  }
  const sales = s.check_kind === 'sales'
  return (
    <fieldset className="steps" disabled={!manager}>
      <legend>دورة المهمة والتوزيع</legend>
      <div className="form-grid">
        <label className="field">نوع المهمة
          <select value={v.term} onChange={(e) => set('term', e.target.value)}>
            <option value="short">قصيرة — تتقفل لما نون يأكد</option>
            <option value="long">طويلة — فترة انتظار وقياس للمبيعات</option>
          </select>
        </label>
        {!sales && <label className="field">أيام مراجعة نون (فاضي = الافتراضي 2)<input type="number" min="1" max="30" value={v.review_days} onChange={(e) => set('review_days', e.target.value)} /></label>}
        {sales && v.term === 'long' && (
          <>
            <label className="field">فترة الانتظار (أيام)<input type="number" min="1" max="90" value={v.wait_days} onChange={(e) => set('wait_days', e.target.value)} /></label>
            <label className="field">لو ما كانش بيبيع: النجاح = يبيع (قطع)<input type="number" min="1" value={v.min_units} onChange={(e) => set('min_units', e.target.value)} /></label>
            <label className="field">لو كان بيبيع: النجاح = زيادة %<input type="number" min="0" max="1000" value={v.min_lift_pct} onChange={(e) => set('min_lift_pct', e.target.value)} /></label>
          </>
        )}
      </div>
      <label className="check-inline"><input type="checkbox" checked={v.distribute} onChange={(e) => set('distribute', e.target.checked)} />
        وزّع بنود القسم على الموظفين لوحده (بعد صاحب المنتج)</label>
      {v.distribute && (
        <label className="field">طريقة التوزيع
          <select value={v.fill_mode} onChange={(e) => set('fill_mode', e.target.value)}>
            <option value="order">بالترتيب — املا الأول لحد سعته وبعدين اللي بعده</option>
            <option value="even">بالتساوي — كل واحد بنسبة سعته</option>
          </select>
        </label>
      )}
      {manager && c && (
        <div className="row-gap">
          <button type="button" className="btn btn-primary btn-sm" onClick={save}>احفظ الدورة</button>
          <button type="button" className="btn btn-ghost btn-sm" onClick={() => setC(null)}>تراجع</button>
        </div>
      )}
      {(s.distribute || v.distribute) && (
        emps.length === 0 ? <p className="muted small">حدد موظفين للقسم فوق عشان التوزيع الآلي يشتغل.</p> : (
          <table className="table table-compact">
            <thead><tr><th>الموظف</th><th>الترتيب</th><th>السعة اليومية في القسم</th></tr></thead>
            <tbody>
              {emps.map((m, k) => (
                <MemberCap key={m.user} m={m} k={k} name={name(m.user)} onSave={cap} />
              ))}
            </tbody>
          </table>
        )
      )}
      {(s.distribute || v.distribute) && <p className="muted small">اللي مالوش سعة في القسم ما بيتوزّعش عليه. اللي يزيد عن سعة الكل بيفضل في الطابور.</p>}
    </fieldset>
  )
}

function MemberCap({ m, k, name, onSave }) {
  const [sort, setSort] = useState(m.sort ?? k)
  const [daily, setDaily] = useState(m.daily_cap ?? '')
  const changed = Number(sort) !== Number(m.sort ?? k) || String(daily) !== String(m.daily_cap ?? '')
  return (
    <tr>
      <th scope="row">{name}</th>
      <td><input type="number" min="0" max="99" value={sort} onChange={(e) => setSort(e.target.value)} aria-label={`ترتيب ${name}`} style={{ width: '4.5rem' }} /></td>
      <td className="member-cap">
        <input type="number" min="1" max="10000" value={daily} onChange={(e) => setDaily(e.target.value)} aria-label={`سعة ${name}`} placeholder="—" />
        {changed && <button type="button" className="btn btn-sm" onClick={() => onSave(m, Number(sort), daily)}>احفظ</button>}
      </td>
    </tr>
  )
}

// ---------------------------------------------------------------- مواعيد الشغل
const WEEK = [[6, 'السبت'], [0, 'الأحد'], [1, 'الاتنين'], [2, 'التلات'], [3, 'الأربع'], [4, 'الخميس'], [5, 'الجمعة']]

// one calendar for the company: the sections' deadlines (work hours), the reminders and «رقيب» use it
function WorkHours({ manager, onDone, onFail }) {
  const cal = useLoad(() => getWorkHours(), [])
  const [v, setV] = useState(null)
  const [busy, setBusy] = useState(false)
  if (cal.error) return <ErrorBox error={cal.error} onRetry={cal.reload} />
  if (!cal.data) return <Loading />
  const w = v || cal.data
  const toggle = (day) => setV({ ...w, days: w.days.includes(day) ? w.days.filter((x) => x !== day) : [...w.days, day] })
  async function save() {
    setBusy(true)
    try {
      const saved = await setWorkHours(w.days, w.start, w.end)
      setWorkCalendar(saved); setV(null); cal.reload()
      onDone('اتحفظت مواعيد الشغل — المواعيد النهائية للبنود الجديدة ومتابعة الأجهزة هيمشوا عليها')
    } catch (e) { onFail(e) } finally { setBusy(false) }
  }
  return (
    <section className="card">
      <h3>مواعيد الشغل</h3>
      <div className="away-list">
        {WEEK.map(([day, label]) => (
          <label key={day} className="check-inline">
            <input type="checkbox" checked={w.days.includes(day)} disabled={!manager} onChange={() => toggle(day)} /> {label}
          </label>
        ))}
      </div>
      <div className="row-gap">
        <label className="field">من <input type="time" value={w.start} disabled={!manager} onChange={(e) => setV({ ...w, start: e.target.value })} /></label>
        <label className="field">لـ <input type="time" value={w.end} disabled={!manager} onChange={(e) => setV({ ...w, end: e.target.value })} /></label>
        {manager && v && <button className="btn btn-primary btn-sm" disabled={busy || !w.days.length} onClick={save}>حفظ</button>}
        {manager && v && <button className="btn btn-ghost btn-sm" disabled={busy} onClick={() => setV(null)}>إلغاء</button>}
      </div>
      <p className="muted small">ساعات الشغل اللي بتتحسب بيها مدة كل بند والتنبيهات، وهي نفسها مواعيد الشغل في «متابعة الأجهزة» (الحضور والتأخير).</p>
    </section>
  )
}

// ---------------------------------------------------------------- الإجازات الرسمية
const dayName = new Intl.DateTimeFormat('ar-EG-u-nu-latn', { weekday: 'long', day: 'numeric', month: 'long', year: 'numeric' })
const fmtDay = (s) => dayName.format(new Date(`${s}T12:00:00`))
const today = () => new Date(Date.now() - new Date().getTimezoneOffset() * 6e4).toISOString().slice(0, 10)

// read here, kept in «شؤون الموظفين»: official holidays (القواعد) and approved leaves (الطلبات) — entered once
function Holidays() {
  const cal = useLoad(() => getWorkHours(), [])
  if (cal.error) return <ErrorBox error={cal.error} onRetry={cal.reload} />
  if (!cal.data) return <Loading />
  const list = (cal.data.holidays || []).filter((h) => h.day >= today())
  return (
    <section className="card holidays-card">
      <h3>الإجازات الرسمية والإجازات</h3>
      {list.length ? (
        <ul className="holiday-list">
          {list.map((h) => <li key={h.day}><strong>{fmtDay(h.day)}</strong> <span>{h.name}</span></li>)}
        </ul>
      ) : <p className="muted">مفيش إجازات رسمية جاية متسجّلة.</p>}
      <p className="muted small">
        بتتسجّل في «شؤون الموظفين»: الإجازات الرسمية من <a href="#/hr/rules">القواعد</a>، وإجازات الموظفين من <a href="#/hr/requests">الطلبات</a>.
        الإجازة الرسمية مش يوم شغل للكل (المهل والتنبيهات بتتخطاها و«متابعة الأجهزة» مش بتحسب فيها غياب)،
        واللي إجازته اتوافق عليها بيبقى «في إجازة» في الفريق، و«متابعة الأجهزة» بتكتب نوع الإجازة مكان «غياب».
      </p>
    </section>
  )
}
