import { useMemo, useState } from 'react'
import {
  teamItemDetail, teamItemAction, teamRules, teamRuleSave, teamRuleAction, teamRulesDryRun, teamRulesRun, teamSettingsSave,
  teamItemsReport,
} from '@api'
import { useLoad, Loading, ErrorBox, Empty, Stat } from '../ui.jsx'
import { dateTime, errorText } from '../lib/format.js'
import { HOLD_REASONS, ago } from '../lib/team.js'
import {
  ITEM_STATUS, CHECK_LABEL, EVENT_TEXT, OUTCOME, SUBMITTED, itemDeadline, itemLate, isMineActive, msText, pct, spreadEvenly, STAG_LABEL,
} from '../lib/work.js'
import './TeamWork.css'

// ctx: { me, info, items, sec(id), name(uid), sup(sectionId), manager, follower, writer, reload }
export function workCtx({ me, info, items, writer, reload }) {
  const secMap = Object.fromEntries((info?.sections || []).map((s) => [s.id, s]))
  const team = info?.team || []
  const supIds = new Set(info?.me?.supervises || [])
  return {
    me, info, items: items || [], writer, reload,
    sec: (id) => secMap[id],
    name: (u) => (u ? team.find((p) => p.id === u)?.name || 'عضو' : 'النظام'),
    sup: (sid) => supIds.has(sid),
    manager: !!info?.me?.manager,
    follower: !!info?.me?.manager || !!info?.me?.viewer || supIds.size > 0,
    worksIn: new Set(info?.me?.works_in || []),
    workers: (sid) => {
      const s = secMap[sid]; if (!s) return []
      const emp = s.members.filter((m) => m.role === 'employee').map((m) => m.user)
      return team.filter((p) => p.can_work && (emp.length === 0 || s.members.some((m) => m.user === p.id)))
    },
  }
}

const openCount = (items, u) => items.filter((i) => i.assignee === u && isMineActive(i)).length

// ================================================================ شغلي
export function Mine({ ctx }) {
  const mine = ctx.items.filter((i) => i.assignee === ctx.me && isMineActive(i))
  const queue = ctx.items.filter((i) => i.status === 'queue' && ctx.worksIn.has(i.section_id))
  const checking = ctx.items.filter((i) => i.assignee === ctx.me && SUBMITTED.includes(i.status))
  const bySec = groupBy(mine, (i) => i.section_id)
  const secIds = Object.keys(bySec).map(Number).sort((a, b) => (ctx.sec(a)?.sort || 0) - (ctx.sec(b)?.sort || 0))
  const [pick, setPick] = useState(null)
  const shown = pick && bySec[pick] ? pick : secIds[0]
  const returned = mine.filter((i) => i.returned).length
  const late = mine.filter((i) => itemLate(i, ctx.sec(i.section_id))).length

  return (
    <>
      <div className="stats stats-small">
        <Stat label="عندك" value={mine.length} />
        <Stat label="راجعلك" value={returned} tone={returned ? 'warn' : undefined} />
        <Stat label="متأخر" value={late} tone={late ? 'bad' : undefined} />
        <Stat label="قيد التحقق والمراجعة والانتظار" value={checking.length} />
      </div>
      {mine.length === 0 ? <Empty>مفيش بنود عندك دلوقتي. أي منتج يتبعتلك هيظهر هنا متقسّم حسب القسم.</Empty> : (
        <>
          <div className="sec-tiles" role="tablist" aria-label="أقسامي">
            {secIds.map((id) => {
              const list = bySec[id]; const back = list.filter((i) => i.returned).length
              const lt = list.filter((i) => itemLate(i, ctx.sec(id))).length
              return (
                <button key={id} type="button" role="tab" aria-selected={shown === id} className={shown === id ? 'sec-tile active' : 'sec-tile'} onClick={() => setPick(id)}>
                  <span className="sec-tile-n">{list.length}</span>
                  <span className="sec-tile-name">{ctx.sec(id)?.name}</span>
                  {(back > 0 || lt > 0) && <span className="sec-tile-sub">{back > 0 && <span className="warn-text">راجعلك {back}</span>}{lt > 0 && <span className="bad-text">متأخر {lt}</span>}</span>}
                </button>
              )
            })}
          </div>
          {shown && <ItemList key={shown} items={sortMine(bySec[shown], ctx)} ctx={ctx} section={ctx.sec(shown)} bulk={['start', 'submit', 'hold']} />}
        </>
      )}
      {queue.length > 0 && (
        <section className="task-section">
          <div className="section-head"><h2>طابور أقسامك</h2><span className="muted small">بنود من غير اسم، تقدر تاخد منها</span></div>
          <ItemList items={queue} ctx={ctx} showSection bulk={['take']} />
        </section>
      )}
      {checking.length > 0 && (
        <section className="task-section">
          <h2>سلّمتها ومستنية التأكيد</h2>
          <ItemList items={checking} ctx={ctx} showSection />
        </section>
      )}
      <MyNumbers ctx={ctx} />
    </>
  )
}

function sortMine(list, ctx) {
  return list.slice().sort((a, b) => (b.returned - a.returned) || (b.urgent - a.urgent)
    || (itemLate(b, ctx.sec(b.section_id)) - itemLate(a, ctx.sec(a.section_id))) || (itemDeadline(a, ctx.sec(a.section_id)) - itemDeadline(b, ctx.sec(b.section_id))))
}

// each employee sees their own week, not compared with anyone
function MyNumbers({ ctx }) {
  const range = useMemo(() => [new Date(Date.now() - 7 * 864e5).toISOString(), new Date().toISOString()], [])
  const r = useLoad(() => teamItemsReport(range[0], range[1]), [])
  const me = (r.data?.people || []).find((p) => p.u === ctx.me)
  if (!me || (!me.submitted && !me.confirmed)) return null
  return (
    <section className="task-section">
      <h2>أرقامك آخر 7 أيام</h2>
      <div className="stats stats-small">
        <Stat label="سلّمت" value={me.submitted} />
        <Stat label="اتأكد" value={me.confirmed} />
        <Stat label="صح من أول مرة" value={pct(me.first_ok, me.confirmed)} />
        <Stat label="رجع" value={me.returned} tone={me.returned ? 'warn' : undefined} />
        <Stat label="متوسط الوقت للبند" value={msText(me.avg_ms)} />
      </div>
    </section>
  )
}

// ================================================================ a list of items with bulk actions
function ItemList({ items, ctx, section, showSection, bulk = [], empty }) {
  const [sel, setSel] = useState(new Set())
  const [form, setForm] = useState(null)
  const [busy, setBusy] = useState(false)
  const [msg, setMsg] = useState(null)
  const ids = items.map((i) => i.id)
  const chosen = items.filter((i) => sel.has(i.id))
  const toggle = (id) => { const s = new Set(sel); if (s.has(id)) s.delete(id); else s.add(id); setSel(s) }
  const run = async (action, body = null, to = null, data = null) => {
    setBusy(true); setMsg(null)
    try {
      const n = await teamItemAction(chosen.map((i) => i.id), action, body, to, data)
      setMsg({ ok: true, text: `تم على ${n} بند` }); setSel(new Set()); setForm(null); ctx.reload()
    } catch (e) { setMsg({ ok: false, text: errorText(e) }) } finally { setBusy(false) }
  }
  if (!items.length) return <Empty>{empty || 'مفيش بنود هنا.'}</Empty>
  const steps = section?.steps || []
  return (
    <div className="item-list">
      {ctx.writer && bulk.length > 0 && (
        <div className="bulk-bar">
          <label className="check-inline"><input type="checkbox" checked={ids.length > 0 && ids.every((id) => sel.has(id))} onChange={() => setSel(ids.every((id) => sel.has(id)) ? new Set() : new Set(ids))} /> علّم الكل</label>
          <span className="muted small">{chosen.length ? `${chosen.length} متعلّم` : 'علّم على بنود عشان تعمل عليها مرة واحدة'}</span>
          {chosen.length > 0 && bulk.includes('take') && <button type="button" className="btn btn-sm btn-primary" disabled={busy} onClick={() => run('take')}>خدهم</button>}
          {chosen.length > 0 && bulk.includes('start') && <button type="button" className="btn btn-sm" disabled={busy} onClick={() => run('start')}>ابدأ</button>}
          {chosen.length > 0 && bulk.includes('submit') && <button type="button" className="btn btn-sm btn-primary" disabled={busy} onClick={() => setForm('submit')}>تم التسليم</button>}
          {chosen.length > 0 && bulk.includes('hold') && <button type="button" className="btn btn-sm" disabled={busy} onClick={() => setForm('hold')}>انتظار</button>}
          {chosen.length > 0 && bulk.includes('assign') && <button type="button" className="btn btn-sm btn-primary" disabled={busy} onClick={() => setForm('assign')}>وزّع</button>}
          {chosen.length > 0 && bulk.includes('even') && <button type="button" className="btn btn-sm" disabled={busy} onClick={() => setForm('even')}>وزّع بالتساوي</button>}
          {chosen.length > 0 && bulk.includes('approve') && <button type="button" className="btn btn-sm btn-primary" disabled={busy} onClick={() => run('approve')}>اعتمد</button>}
        </div>
      )}
      {form === 'submit' && <SubmitForm steps={steps} busy={busy} onCancel={() => setForm(null)} onSubmit={(note, done) => run('submit', note, null, { steps: done })} />}
      {form === 'hold' && <ReasonForm title="سبب الانتظار" options={HOLD_REASONS} busy={busy} onCancel={() => setForm(null)} onSubmit={(r) => run('hold', r)} label="حطهم في الانتظار" />}
      {form === 'assign' && <AssignForm ctx={ctx} sectionId={chosen[0]?.section_id} busy={busy} onCancel={() => setForm(null)} onSubmit={(u) => run('assign', null, u)} />}
      {form === 'even' && (
        <EvenForm ctx={ctx} chosen={chosen} busy={busy} onCancel={() => setForm(null)}
          onDone={(n) => { setMsg({ ok: true, text: `اتوزّع ${n} بند` }); setSel(new Set()); setForm(null); ctx.reload() }} onError={(e) => setMsg({ ok: false, text: errorText(e) })} />
      )}
      {msg && <p className={msg.ok ? 'ok-text small' : 'bad-text small'} role="status">{msg.text}</p>}
      {items.map((i) => (
        <ItemRow key={i.id} item={i} ctx={ctx} showSection={showSection} selectable={ctx.writer && bulk.length > 0} checked={sel.has(i.id)} onCheck={() => toggle(i.id)} />
      ))}
    </div>
  )
}

function ItemRow({ item: i, ctx, showSection, selectable, checked, onCheck }) {
  const [open, setOpen] = useState(false)
  const s = ctx.sec(i.section_id)
  const late = itemLate(i, s)
  const tone = i.escalated ? 'tone-late' : i.returned && isMineActive(i) ? 'tone-hold' : late ? 'tone-late' : i.urgent ? 'tone-urgent'
    : i.status === 'doing' ? 'tone-doing' : SUBMITTED.includes(i.status) ? 'tone-review' : i.status === 'confirmed' ? 'tone-done' : ''
  return (
    <article className={`task-card item-card ${tone}`}>
      <div className="item-head">
        {selectable && <input type="checkbox" checked={checked} onChange={onCheck} aria-label={`علّم ${i.sku}`} />}
        <button type="button" className="task-head" onClick={() => setOpen(!open)} aria-expanded={open}>
          <div className="task-title">
            <bdi dir="ltr" className="mono strong">{i.sku}</bdi>
            <span className="item-name">{i.product_name}</span>
            <span className={`badge task-st st-${i.status}`}>{ITEM_STATUS[i.status]}</span>
            {i.urgent && <span className="badge badge-urgent">عاجل</span>}
            {i.returns > 0 && <span className="badge badge-back">رجع {i.returns === 1 ? 'مرة' : `${i.returns} مرات`}</span>}
            {i.escalated && <span className="badge badge-urgent">للمشرف</span>}
            {i.status === 'hold' && <span className="badge badge-hold">{i.hold_reason}</span>}
            {i.bounces > 0 && isMineActive(i) && <span className="badge badge-back">نون ما اتغيّرش{i.bounces > 1 ? ` ×${i.bounces}` : ''}</span>}
            {i.outcome && OUTCOME[i.outcome] && <span className={`badge outcome-${OUTCOME[i.outcome][1] || 'n'}`}>{OUTCOME[i.outcome][0]}</span>}
            {i.audit === 'bad' && <span className="badge badge-urgent">العينة: مش سليم</span>}
          </div>
          {i.returned && isMineActive(i) && i.result && <div className="item-back">رجع: {i.result}</div>}
          {i.reason && <div className="item-reason">{i.reason}</div>}
          <div className="task-meta">
            {showSection && <span><b>{s?.name}</b></span>}
            <span>{i.assignee ? ctx.name(i.assignee) : 'في الطابور'}</span>
            {i.target?.price && <span>المطلوب: سعر {i.target.price}</span>}
            {i.target?.qty && <span>الكمية: {i.target.qty}</span>}
            {i.attempt > 1 && <span>المحاولة {i.attempt}</span>}
            {isMineActive(i) && <span className={late ? 'bad-text' : ''}>المهلة {dateTime(itemDeadline(i, s))}</span>}
            {i.status === 'checking' && i.result && <span>آخر فحص: {i.result}</span>}
            {i.status === 'waiting' && i.wait_until && <span>القياس {dateTime(i.wait_until)}{i.sales_before != null ? ` · مبيعات قبل: ${i.sales_before}` : ''}</span>}
            {i.cover_for && <span className="muted">بدل {ctx.name(i.cover_for)}</span>}
            {i.owner && i.owner !== i.assignee && <span className="muted">صاحب المنتج: {ctx.name(i.owner)}</span>}
            {i.status === 'confirmed' && <span>اتأكد {ago(i.confirmed_at)}</span>}
            {i.status === 'queue' && <span>من {ago(i.created_at)}</span>}
          </div>
        </button>
      </div>
      {open && <ItemDetail id={i.id} ctx={ctx} />}
    </article>
  )
}

// ================================================================ one item: before / now, steps, actions, history
function ItemDetail({ id, ctx }) {
  const d = useLoad(() => teamItemDetail(id), [id])
  const [form, setForm] = useState(null)
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState(null)
  const [comment, setComment] = useState('')
  if (d.loading && !d.data) return <div className="task-body"><Loading /></div>
  if (d.error) return <div className="task-body"><ErrorBox error={d.error} onRetry={d.reload} /></div>
  const i = d.data; const s = ctx.sec(i.section_id)
  const mine = i.assignee === ctx.me; const sup = ctx.sup(i.section_id)
  const act = async (action, body = null, to = null, data = null) => {
    setBusy(true); setErr(null)
    try { await teamItemAction([i.id], action, body, to, data); setForm(null); setComment(''); d.reload(); ctx.reload() } catch (e) { setErr(e) } finally { setBusy(false) }
  }
  const w = ctx.writer
  return (
    <div className="task-body">
      {i.note && <p className="task-note">{i.note}</p>}
      <BeforeNow before={i.before} after={i.after} now={i.now} />
      <p className="muted small">{CHECK_LABEL[s?.check_kind]}</p>
      {i.status === 'waiting' && (
        <p className="task-note">فترة انتظار لحد {dateTime(i.wait_until)} — بعدها الموقع يقارن المبيعات: مبيعات {s?.wait_days || 7} يوم قبل التسليم {i.sales_before ?? '—'} قطعة.
          النجاح: {Number(i.sales_before) > 0 ? `زيادة ${s?.success?.min_lift_pct ?? 20}% على الأقل` : `بيع ${s?.success?.min_units ?? 1} قطعة على الأقل`}.</p>
      )}
      {i.sales_after != null && ['confirmed', 'closed'].includes(i.status) && <p className="muted small">المبيعات: قبل {i.sales_before ?? '—'} ← بعد {i.sales_after}</p>}
      {err && <ErrorBox error={err} />}
      {w && (
        <div className="task-actions">
          {i.status === 'queue' && ctx.worksIn.has(i.section_id) && <button type="button" className="btn btn-primary btn-sm" disabled={busy} onClick={() => act('take')}>خدها</button>}
          {mine && i.status === 'todo' && <button type="button" className="btn btn-primary btn-sm" disabled={busy} onClick={() => act('start')}>ابدأ</button>}
          {mine && ['todo', 'doing'].includes(i.status) && <button type="button" className="btn btn-primary btn-sm" disabled={busy} onClick={() => setForm('submit')}>تم التسليم</button>}
          {(mine || sup) && ['todo', 'doing'].includes(i.status) && <button type="button" className="btn btn-sm" disabled={busy} onClick={() => setForm('hold')}>محتاج حاجة</button>}
          {(mine || sup) && i.status === 'hold' && <button type="button" className="btn btn-primary btn-sm" disabled={busy} onClick={() => act('resume')}>كمّل الشغل</button>}
          {mine && ['todo', 'doing', 'hold'].includes(i.status) && <button type="button" className="btn btn-sm" disabled={busy} onClick={() => setForm('notmine')}>مش قسمي</button>}
          {sup && ['review', 'checking'].includes(i.status) && <button type="button" className="btn btn-primary btn-sm" disabled={busy} onClick={() => setForm('approve')}>اعتمد</button>}
          {sup && ['review', 'checking', 'confirmed'].includes(i.status) && <button type="button" className="btn btn-sm" disabled={busy} onClick={() => setForm('return')}>رجّعه</button>}
          {sup && !['confirmed', 'closed', 'checking', 'waiting'].includes(i.status) && <button type="button" className="btn btn-sm" disabled={busy} onClick={() => setForm('assign')}>{i.assignee ? 'حوّل لحد تاني' : 'وزّعه'}</button>}
          {sup && ['todo', 'doing', 'hold', 'review'].includes(i.status) && i.assignee && <button type="button" className="btn btn-sm" disabled={busy} onClick={() => act('unassign')}>رجّعه للطابور</button>}
          {sup && !['confirmed', 'closed'].includes(i.status) && <button type="button" className="btn btn-sm btn-danger" disabled={busy} onClick={() => setForm('close')}>اقفله</button>}
          {sup && i.status === 'closed' && <button type="button" className="btn btn-sm" disabled={busy} onClick={() => act('reopen')}>افتحه تاني</button>}
        </div>
      )}
      {form === 'submit' && <SubmitForm steps={s?.steps || []} busy={busy} onCancel={() => setForm(null)} onSubmit={(note, done) => act('submit', note, null, { steps: done })} human={s?.check_kind === 'human'} section={s} />}
      {form === 'hold' && <ReasonForm title="محتاج إيه؟ (العداد هيقف)" options={HOLD_REASONS} busy={busy} onCancel={() => setForm(null)} onSubmit={(r) => act('hold', r)} label="حطه في الانتظار" />}
      {form === 'notmine' && <ReasonForm title="ليه مش قسمك؟" options={['المشكلة في قسم تاني', 'مش من شغلي']} busy={busy} onCancel={() => setForm(null)} onSubmit={(r) => act('notmine', r)} label="رجّعه للطابور" />}
      {form === 'close' && <ReasonForm title="سبب القفل" options={['المنتج اتشال من نون', 'مش محتاج شغل', 'اتبعت بالغلط']} busy={busy} onCancel={() => setForm(null)} onSubmit={(r) => act('close', r)} label="اقفله" />}
      {form === 'approve' && <ApproveForm busy={busy} onCancel={() => setForm(null)} onSubmit={(q) => act('approve', q)} />}
      {form === 'return' && <ReturnForm ctx={ctx} item={i} reasons={s?.reasons || []} busy={busy} onCancel={() => setForm(null)} onSubmit={(r, to) => act('return', r, to)} />}
      {form === 'assign' && <AssignForm ctx={ctx} sectionId={i.section_id} busy={busy} onCancel={() => setForm(null)} onSubmit={(u) => act('assign', null, u)} />}
      <History events={i.events} ctx={ctx} />
      {w && (
        <form className="comment-form" onSubmit={(e) => { e.preventDefault(); if (comment.trim()) act('comment', comment.trim()) }}>
          <input placeholder="اكتب تعليق…" value={comment} onChange={(e) => setComment(e.target.value)} maxLength={2000} />
          <button type="submit" className="btn btn-sm" disabled={busy || !comment.trim()}>علّق</button>
        </form>
      )}
    </div>
  )
}

const ROWS = [['price', 'السعر'], ['margin', 'الربح %'], ['live', 'Live'], ['buy_box', 'Buy Box %'], ['stock', 'مخزون نون'], ['cost', 'التكلفة'], ['issues', 'أسباب نون']]
const show = (k, v) => (v == null || v === '' ? '—' : k === 'live' ? (v ? 'أيوه' : 'لأ') : v)
function BeforeNow({ before = {}, after = null, now = {} }) {
  const rows = ROWS.filter(([k]) => (before?.[k] ?? after?.[k] ?? now?.[k]) != null)
  if (!rows.length) return null
  const cls = (k) => (k === 'issues' ? 'small' : 'num')
  return (
    <div className="table-wrap">
      <table className="table table-compact before-now">
        <thead><tr><th /><th>وقت الإرسال</th>{after && <th>وقت التسليم</th>}<th>دلوقتي</th></tr></thead>
        <tbody>
          {rows.map(([k, label]) => {
            const a = show(k, before?.[k]); const m = show(k, after?.[k]); const b = show(k, now?.[k]); const changed = String(a) !== String(b)
            return <tr key={k}><th scope="row">{label}</th><td className={cls(k)}>{a}</td>{after && <td className={`${cls(k)} ${String(a) !== String(m) ? 'changed' : ''}`}>{m}</td>}<td className={`${cls(k)} ${changed ? 'changed' : ''}`}>{b}</td></tr>
          })}
        </tbody>
      </table>
    </div>
  )
}

function History({ events, ctx }) {
  return (
    <ol className="timeline">
      {events.map((e) => (
        <li key={e.id} className={e.kind === 'comment' ? 'ev-comment' : `ev-${e.kind}`}>
          <span className="muted small">{dateTime(e.created_at)}</span>
          <b>{ctx.name(e.actor)}</b>
          <span>{EVENT_TEXT[e.kind] || e.kind}{e.to_user && ['assign', 'auto_assign', 'created', 'take', 'return', 'bounced'].includes(e.kind) ? ` ← ${ctx.name(e.to_user)}` : ''}</span>
          {e.attempt > 1 && ['submit', 'return'].includes(e.kind) && <span className="muted small">(المحاولة {e.attempt})</span>}
          {e.data?.ms != null && e.kind === 'submit' && <span className="muted small">{msText(e.data.ms)}</span>}
          {e.data?.quality && <span className="muted small">تقييم {e.data.quality}/5</span>}
          {e.body && <span className="ev-text">— {e.body}</span>}
        </li>
      ))}
    </ol>
  )
}

// ================================================================ small forms
function SubmitForm({ steps, busy, onCancel, onSubmit, human, section }) {
  const waits = section?.term === 'long' && section?.check_kind === 'sales'
  const [done, setDone] = useState(new Set())
  const [note, setNote] = useState('')
  const all = steps.every((_, k) => done.has(k))
  return (
    <div className="task-form">
      {steps.length > 0 && (
        <fieldset className="steps">
          <legend>قبل ما تسلّم، اتأكد من:</legend>
          {steps.map((st, k) => (
            <label key={k} className="check-inline"><input type="checkbox" checked={done.has(k)} onChange={() => { const x = new Set(done); if (x.has(k)) x.delete(k); else x.add(k); setDone(x) }} /> {st}</label>
          ))}
        </fieldset>
      )}
      <label className="field">ملاحظة (اختياري)
        <input value={note} onChange={(e) => setNote(e.target.value)} maxLength={500} placeholder="غيّرت العنوان والخصائص…" />
      </label>
      <p className="muted small">{human ? 'هيروح لحد من الإدارة يراجعه.'
        : waits ? `هيدخل فترة انتظار ${section.wait_days || 7} يوم، وبعدها الموقع يقارن المبيعات قبل وبعد. لو اتحسّن يتقفل لصالحك، ولو لأ يتقفل ويتفتح بند جديد بخطة جديدة.`
        : 'الموقع هيقرا المنتج من نون تاني ويتأكد. لو ما اتغيّرش على نون هيرجعلك، ولو المشكلة لسه موجودة بعد المهلة هيرجعلك بالسبب.'}</p>
      <div className="row-gap">
        <button type="button" className="btn btn-primary btn-sm" disabled={busy || !all} onClick={() => onSubmit(note.trim() || null, [...done])}>تم التسليم</button>
        <button type="button" className="btn btn-sm btn-ghost" onClick={onCancel}>إلغاء</button>
      </div>
    </div>
  )
}

function ReasonForm({ title, options, busy, onCancel, onSubmit, label }) {
  const [text, setText] = useState(options[0] || '')
  const other = !options.includes(text)
  return (
    <div className="task-form">
      <label className="field">{title}
        <select value={other ? 'other' : text} onChange={(e) => setText(e.target.value === 'other' ? '' : e.target.value)}>
          {options.map((r) => <option key={r} value={r}>{r}</option>)}
          <option value="other">سبب تاني…</option>
        </select>
      </label>
      {other && <input placeholder="اكتب السبب" value={text} onChange={(e) => setText(e.target.value)} maxLength={300} />}
      <div className="row-gap">
        <button type="button" className="btn btn-primary btn-sm" disabled={busy || !text.trim()} onClick={() => onSubmit(text.trim())}>{label}</button>
        <button type="button" className="btn btn-sm btn-ghost" onClick={onCancel}>إلغاء</button>
      </div>
    </div>
  )
}

function ApproveForm({ busy, onCancel, onSubmit }) {
  const [q, setQ] = useState(0)
  return (
    <div className="task-form">
      <span>التقييم (اختياري)</span>
      <div className="stars" role="radiogroup" aria-label="التقييم">
        {[1, 2, 3, 4, 5].map((n) => <button key={n} type="button" role="radio" aria-checked={q === n} aria-label={`${n} من 5`} className={n <= q ? 'star on' : 'star'} onClick={() => setQ(q === n ? 0 : n)}>★</button>)}
      </div>
      <div className="row-gap">
        <button type="button" className="btn btn-primary btn-sm" disabled={busy} onClick={() => onSubmit(q ? String(q) : null)}>اعتمد</button>
        <button type="button" className="btn btn-sm btn-ghost" onClick={onCancel}>إلغاء</button>
      </div>
    </div>
  )
}

function ReturnForm({ ctx, item, reasons, busy, onCancel, onSubmit }) {
  const [text, setText] = useState(reasons[0] || '')
  const [extra, setExtra] = useState('')
  const [to, setTo] = useState('')
  const other = !reasons.includes(text)
  const full = [text.trim(), extra.trim()].filter(Boolean).join(' — ')
  return (
    <div className="task-form">
      <label className="field">سبب الرجوع
        <select value={other ? 'other' : text} onChange={(e) => setText(e.target.value === 'other' ? '' : e.target.value)}>
          {reasons.map((r) => <option key={r} value={r}>{r}</option>)}
          <option value="other">سبب تاني…</option>
        </select>
      </label>
      {other ? <input placeholder="اكتب السبب" value={text} onChange={(e) => setText(e.target.value)} maxLength={300} />
        : <input placeholder="تفاصيل (اختياري)" value={extra} onChange={(e) => setExtra(e.target.value)} maxLength={300} />}
      <label className="field">يرجع لمين
        <select value={to} onChange={(e) => setTo(e.target.value)}>
          <option value="">{item.assignee ? `نفس الشخص (${ctx.name(item.assignee)})` : 'الطابور'}</option>
          {ctx.workers(item.section_id).filter((p) => p.id !== item.assignee).map((p) => <option key={p.id} value={p.id}>{p.name}</option>)}
        </select>
      </label>
      <div className="row-gap">
        <button type="button" className="btn btn-primary btn-sm" disabled={busy || !full} onClick={() => onSubmit(full, to || null)}>رجّعه</button>
        <button type="button" className="btn btn-sm btn-ghost" onClick={onCancel}>إلغاء</button>
      </div>
    </div>
  )
}

function AssignForm({ ctx, sectionId, busy, onCancel, onSubmit }) {
  const people = ctx.workers(sectionId)
  const [u, setU] = useState('')
  return (
    <div className="task-form">
      <label className="field">لمين
        <select value={u} onChange={(e) => setU(e.target.value)}>
          <option value="">اختار…</option>
          {people.map((p) => <option key={p.id} value={p.id} disabled={p.away}>{p.name} — عنده {openCount(ctx.items, p.id)}{p.away ? ' (في إجازة)' : ''}</option>)}
        </select>
      </label>
      <div className="row-gap">
        <button type="button" className="btn btn-primary btn-sm" disabled={busy || !u} onClick={() => onSubmit(u)}>وزّع</button>
        <button type="button" className="btn btn-sm btn-ghost" onClick={onCancel}>إلغاء</button>
      </div>
    </div>
  )
}

function EvenForm({ ctx, chosen, busy, onCancel, onDone, onError }) {
  const sid = chosen[0]?.section_id
  const same = chosen.every((i) => i.section_id === sid)
  const people = ctx.workers(sid).filter((p) => !p.away)
  const [picked, setPicked] = useState(new Set(people.map((p) => p.id)))
  const [running, setRunning] = useState(false)
  const plan = spreadEvenly(chosen.map((i) => i.id), [...picked], (u) => openCount(ctx.items, u))
  const go = async () => {
    setRunning(true)
    try {
      let n = 0
      for (const [u, ids] of Object.entries(plan)) n += await teamItemAction(ids, 'assign', null, u)
      onDone(n)
    } catch (e) { onError(e) } finally { setRunning(false) }
  }
  if (!same) return <div className="task-form"><p>اختار بنود من قسم واحد عشان تتوزّع بالتساوي.</p><button type="button" className="btn btn-sm" onClick={onCancel}>تمام</button></div>
  return (
    <div className="task-form">
      <span>هيتوزّعوا على اللي عنده أقل بنود مفتوحة الأول:</span>
      {people.map((p) => (
        <label key={p.id} className="check-inline">
          <input type="checkbox" checked={picked.has(p.id)} onChange={() => { const x = new Set(picked); if (x.has(p.id)) x.delete(p.id); else x.add(p.id); setPicked(x) }} />
          {p.name} <span className="muted small">عنده {openCount(ctx.items, p.id)} ← هياخد {plan[p.id]?.length || 0}</span>
        </label>
      ))}
      <div className="row-gap">
        <button type="button" className="btn btn-primary btn-sm" disabled={busy || running || !picked.size} onClick={go}>وزّع {chosen.length} بند</button>
        <button type="button" className="btn btn-sm btn-ghost" onClick={onCancel}>إلغاء</button>
      </div>
    </div>
  )
}

// ================================================================ التوزيع والمراجعة (supervisors / managers)
export function Distribute({ ctx }) {
  const mySecs = (ctx.info.sections || []).filter((s) => ctx.sup(s.id))
  const [sid, setSid] = useState('all')
  const inScope = (i) => ctx.sup(i.section_id) && (sid === 'all' || i.section_id === Number(sid))
  const queue = ctx.items.filter((i) => i.status === 'queue' && inScope(i))
  const review = ctx.items.filter((i) => i.status === 'review' && inScope(i))
  const checking = ctx.items.filter((i) => ['checking', 'waiting'].includes(i.status) && inScope(i))
  const active = ctx.items.filter((i) => isMineActive(i) && inScope(i))
  if (!mySecs.length) return <Empty>مش مشرف على أي قسم. المدير بيحدد المشرفين من الإعدادات ← أقسام الفريق.</Empty>
  const loadSecs = sid === 'all' ? mySecs : mySecs.filter((s) => s.id === Number(sid))
  const people = [...new Map(loadSecs.flatMap((s) => ctx.workers(s.id)).map((p) => [p.id, p])).values()]
  return (
    <>
      <div className="chips">
        <button type="button" className={sid === 'all' ? 'chip active' : 'chip'} onClick={() => setSid('all')}>كل أقسامي</button>
        {mySecs.map((s) => {
          const n = ctx.items.filter((i) => i.section_id === s.id && ['queue', 'review'].includes(i.status)).length
          return <button key={s.id} type="button" className={sid === String(s.id) ? 'chip active' : 'chip'} onClick={() => setSid(String(s.id))}>{s.name}{n > 0 && <span className="chip-n">{n}</span>}</button>
        })}
      </div>
      <div className="load-row">
        {people.map((p) => {
          const n = active.filter((i) => i.assignee === p.id).length
          return <span key={p.id} className={`load-pill ${p.away ? 'away' : ''}`}>{p.name} <b>{n}</b>{p.away ? ' · إجازة' : ''}</span>
        })}
      </div>
      <section className="task-section">
        <div className="section-head"><h2>مستنية مراجعتك ({review.length})</h2><span className="muted small">إعلانات، مراجعة تحويل، اللي الموقع مقدرش يتأكد منه، واللي رجع للمرة التالتة</span></div>
        <ItemList items={review.sort((a, b) => b.escalated - a.escalated)} ctx={ctx} showSection bulk={['approve']} empty="مفيش حاجة مستنية مراجعة." />
      </section>
      <section className="task-section">
        <div className="section-head"><h2>الطابور ({queue.length})</h2><span className="muted small">علّم على بنود ووزّعها، أو سيبها والفريق ياخد منها</span></div>
        <ItemList items={queue} ctx={ctx} showSection bulk={['assign', 'even']} empty="الطابور فاضي." />
      </section>
      <section className="task-section">
        <h2>قيد التحقق وفترة الانتظار ({checking.length})</h2>
        <ItemList items={checking} ctx={ctx} showSection empty="مفيش بنود مستنية فحص الليل." />
      </section>
    </>
  )
}

// ================================================================ المتابعة: every section at a glance
export function SectionBoard({ ctx }) {
  const today = new Date(); today.setHours(0, 0, 0, 0)
  const rows = (ctx.info.sections || []).filter((s) => s.active || s.open).map((s) => {
    const list = ctx.items.filter((i) => i.section_id === s.id)
    return {
      s, queue: list.filter((i) => i.status === 'queue').length, work: list.filter((i) => ['todo', 'doing'].includes(i.status)).length,
      hold: list.filter((i) => i.status === 'hold').length, checking: list.filter((i) => i.status === 'checking').length,
      waiting: list.filter((i) => i.status === 'waiting').length,
      review: list.filter((i) => i.status === 'review').length, late: list.filter((i) => itemLate(i, s)).length,
      confirmed: list.filter((i) => i.confirmed_at && Date.parse(i.confirmed_at) >= today).length,
    }
  })
  const flagged = ctx.items.filter((i) => (i.returns >= 2 || i.escalated) && !['confirmed', 'closed'].includes(i.status))
  return (
    <>
      <div className="table-wrap">
        <table className="table board-table">
          <thead><tr><th>القسم</th><th>طابور</th><th>شغال</th><th>انتظار</th><th>قيد التحقق</th><th>فترة انتظار</th><th>للمراجعة</th><th>متأخر</th><th>اتأكد النهارده</th></tr></thead>
          <tbody>
            {rows.map((r) => (
              <tr key={r.s.id}>
                <th scope="row">{r.s.name}{!r.s.active && <span className="muted small"> (مقفول)</span>}</th>
                <td className="num">{r.queue || '—'}</td><td className="num">{r.work || '—'}</td><td className="num">{r.hold || '—'}</td>
                <td className="num">{r.checking || '—'}</td><td className="num">{r.waiting || '—'}</td><td className={`num ${r.review ? 'warn-text' : ''}`}>{r.review || '—'}</td>
                <td className={`num ${r.late ? 'bad-text strong' : ''}`}>{r.late || '—'}</td><td className="num ok-text">{r.confirmed || '—'}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      {flagged.length > 0 && (
        <section className="task-section">
          <h2>رجعت أكتر من مرة ({flagged.length})</h2>
          <ItemList items={flagged} ctx={ctx} showSection />
        </section>
      )}
    </>
  )
}

// ================================================================ التوزيع الآلي
const MODES = [['single', 'كله لشخص واحد'], ['even', 'بالتساوي على كذا شخص'], ['ratio', 'بنسب'], ['capacity', 'حسب الطاقة الفاضية'], ['threshold', 'حسب العدد']]
const EMPTY_RULE = { name: '', section_id: '', trigger: 'instant', mode: 'single', targets: [{ user: '', share: 1 }], threshold: 100, over_targets: [{ user: '', share: 1 }, { user: '', share: 1 }], daily_cap: '', open_cap: '', filters: {}, active: true }

export function Rules({ ctx }) {
  const rules = useLoad(() => teamRules(), [])
  const [edit, setEdit] = useState(null)
  const [dry, setDry] = useState(null)
  const [msg, setMsg] = useState(null)
  const [busy, setBusy] = useState(false)
  const m = ctx.manager && ctx.writer
  const run = async (fn, okText) => {
    setBusy(true); setMsg(null)
    try { const r = await fn(); setMsg({ ok: true, text: typeof okText === 'function' ? okText(r) : okText }); rules.reload(); ctx.reload(); return true } catch (e) { setMsg({ ok: false, text: errorText(e) }); return false } finally { setBusy(false) }
  }
  const tryRule = async (id) => { setBusy(true); try { setDry({ id, rows: await teamRulesDryRun(id) }) } catch (e) { setMsg({ ok: false, text: errorText(e) }) } finally { setBusy(false) } }
  return (
    <>
      <div className="section-head">
        <div>
          <h2>قواعد التوزيع الآلي</h2>
          <p className="muted small">القواعد بتتراجع من فوق لتحت، وأول قاعدة تنطبق على البند هي اللي بتوزّعه. البند اللي مفيش قاعدة تنطبق عليه بيفضل في الطابور.</p>
        </div>
        <div className="row-gap">
          <button type="button" className="btn btn-sm" disabled={busy} onClick={() => tryRule(null)}>جرّب كل القواعد</button>
          {m && <button type="button" className="btn btn-sm" disabled={busy} onClick={() => run(() => teamRulesRun(), (n) => `اتوزّع ${n} بند من الطابور`)}>شغّلها على الطابور دلوقتي</button>}
          {m && <button type="button" className="btn btn-primary btn-sm" onClick={() => setEdit(structuredClone(EMPTY_RULE))}>+ قاعدة جديدة</button>}
        </div>
      </div>
      {msg && <p className={msg.ok ? 'ok-text small' : 'bad-text small'} role="status">{msg.text}</p>}
      {edit && <RuleForm rule={edit} ctx={ctx} onCancel={() => setEdit(null)} onSave={(r) => run(() => teamRuleSave(r), 'القاعدة اتحفظت').then((ok) => ok && setEdit(null))} busy={busy} />}
      {dry && (
        <div className="task-form dry-run">
          <div className="section-head"><b>{dry.rows.length ? `لو اشتغلت دلوقتي هتوزّع ${dry.rows.length} بند:` : 'مفيش بنود في الطابور تنطبق عليها.'}</b><button type="button" className="btn btn-ghost btn-sm" onClick={() => setDry(null)}>✕</button></div>
          {Object.entries(groupBy(dry.rows, (r) => r.user)).map(([u, list]) => (
            <div key={u} className="small"><b>{ctx.name(u)}</b>: {list.length} بند — {list.slice(0, 6).map((r) => r.sku).join('، ')}{list.length > 6 ? '…' : ''}</div>
          ))}
          <p className="muted small">ده تجربة بس، محدش اتوزّعله حاجة.</p>
        </div>
      )}
      {rules.error && <ErrorBox error={rules.error} onRetry={rules.reload} />}
      {rules.loading && !rules.data ? <Loading /> : rules.data && (rules.data.length === 0 ? <Empty>مفيش قواعد لسه. اعمل أول قاعدة، مثلًا «الرواكد لأحمد».</Empty> : (
        <div className="rule-list">
          {rules.data.map((r, k) => (
            <article key={r.id} className={`card rule-card ${r.active ? '' : 'off'}`}>
              <div className="rule-head">
                <span className="rule-no">{k + 1}</span>
                <strong>{r.name}</strong>
                <span className={`badge ${r.active ? 'badge-ok' : ''}`}>{r.active ? 'شغالة' : 'مقفولة'}</span>
                <span className="muted small">{r.trigger === 'daily' ? 'مرة كل يوم بعد مزامنة نون' : 'أول ما البند يدخل الطابور'}</span>
              </div>
              <p className="rule-text">{ruleText(r, ctx)}</p>
              <div className="task-meta"><span>وزّعت {r.assigned}</span><span>اتأكد {r.confirmed}</span><span>رجع {r.returned}</span></div>
              <div className="task-actions">
                <button type="button" className="btn btn-sm" disabled={busy} onClick={() => tryRule(r.id)}>جرّب القاعدة</button>
                {m && <>
                  <button type="button" className="btn btn-sm" disabled={busy} onClick={() => setEdit({ ...structuredClone(EMPTY_RULE), ...structuredClone(r), section_id: r.section_id || '', daily_cap: r.daily_cap || '', open_cap: r.open_cap || '', threshold: r.threshold || 100, over_targets: r.over_targets?.length ? r.over_targets : EMPTY_RULE.over_targets })}>عدّل</button>
                  <button type="button" className="btn btn-sm" disabled={busy} onClick={() => run(() => teamRuleAction(r.id, r.active ? 'off' : 'on'), r.active ? 'القاعدة اتقفلت' : 'القاعدة اشتغلت')}>{r.active ? 'اقفلها' : 'شغّلها'}</button>
                  <button type="button" className="btn btn-sm" disabled={busy || k === 0} onClick={() => run(() => teamRuleAction(r.id, 'up'), 'اتحركت لفوق')} aria-label="لفوق">▲</button>
                  <button type="button" className="btn btn-sm" disabled={busy || k === rules.data.length - 1} onClick={() => run(() => teamRuleAction(r.id, 'down'), 'اتحركت لتحت')} aria-label="لتحت">▼</button>
                  <button type="button" className="btn btn-sm btn-danger" disabled={busy} onClick={() => window.confirm(`تمسح «${r.name}»؟`) && run(() => teamRuleAction(r.id, 'delete'), 'القاعدة اتمسحت')}>امسح</button>
                </>}
              </div>
            </article>
          ))}
        </div>
      ))}
      {m && <TeamOptions ctx={ctx} />}
    </>
  )
}

function ruleText(r, ctx) {
  const sec = r.section_id ? `بنود «${ctx.sec(r.section_id)?.name}»` : 'بنود أي قسم'
  const f = r.filters || {}
  const cond = [f.stag?.length && f.stag.map((x) => STAG_LABEL[x]).join(' أو '), f.text && `السبب فيه «${f.text}»`, f.brand && `الماركة «${f.brand}»`, f.min_value && `قيمتها ${f.min_value} ريال أو أكتر`].filter(Boolean)
  const who = (list) => list.map((t) => `${ctx.name(t.user)}${['ratio', 'threshold'].includes(r.mode) && list.length > 1 ? ` (${t.share})` : ''}`).join(' و')
  let to
  if (r.mode === 'single') to = `تروح لـ ${ctx.name(r.targets[0]?.user)}`
  else if (r.mode === 'even') to = `تتقسم بالتساوي على ${who(r.targets)}`
  else if (r.mode === 'ratio') to = `تتقسم بنسب على ${who(r.targets)}`
  else if (r.mode === 'capacity') to = `تروح للأفضى من ${who(r.targets)}`
  else to = `لو أقل من ${r.threshold}: ${who(r.targets)}، ولو ${r.threshold} أو أكتر: ${who(r.over_targets)}`
  const caps = [r.daily_cap && `أقصى ${r.daily_cap} في اليوم للشخص`, r.open_cap && `أقصى ${r.open_cap} مفتوحين عنده`].filter(Boolean)
  return `${sec}${cond.length ? ` (${cond.join('، ')})` : ''} ${to}.${caps.length ? ` ${caps.join('، ')}.` : ''}`
}

function RuleForm({ rule, ctx, onCancel, onSave, busy }) {
  const [r, setR] = useState(rule)
  const set = (k, v) => setR({ ...r, [k]: v })
  const setF = (k, v) => setR({ ...r, filters: { ...r.filters, [k]: v } })
  const people = (ctx.info.team || []).filter((p) => p.can_work)
  const targets = (field, shares) => (
    <div className="targets">
      {r[field].map((t, k) => (
        <div key={k} className="row-gap">
          <select value={t.user} onChange={(e) => { const x = [...r[field]]; x[k] = { ...t, user: e.target.value }; set(field, x) }} aria-label="الشخص">
            <option value="">اختار…</option>
            {people.map((p) => <option key={p.id} value={p.id}>{p.name}</option>)}
          </select>
          {shares && <input type="number" min="1" className="share" value={t.share} onChange={(e) => { const x = [...r[field]]; x[k] = { ...t, share: e.target.value }; set(field, x) }} aria-label="النسبة" />}
          {r[field].length > 1 && <button type="button" className="btn btn-ghost btn-sm" onClick={() => set(field, r[field].filter((_, j) => j !== k))} aria-label="شيل">✕</button>}
        </div>
      ))}
      {r.mode !== 'single' && <button type="button" className="btn btn-ghost btn-sm" onClick={() => set(field, [...r[field], { user: '', share: 1 }])}>+ شخص</button>}
    </div>
  )
  const save = () => onSave({
    ...r, section_id: r.section_id || null, daily_cap: r.daily_cap || null, open_cap: r.open_cap || null,
    threshold: r.mode === 'threshold' ? Number(r.threshold) : null, over_targets: r.mode === 'threshold' ? r.over_targets : [],
    targets: r.mode === 'single' ? r.targets.slice(0, 1) : r.targets,
  })
  return (
    <div className="card rule-form">
      <label className="field">اسم القاعدة<input value={r.name} onChange={(e) => set('name', e.target.value)} maxLength={80} placeholder="الرواكد لأحمد" /></label>
      <div className="field-row">
        <label className="field">القسم
          <select value={r.section_id} onChange={(e) => set('section_id', e.target.value)}>
            <option value="">أي قسم</option>
            {(ctx.info.sections || []).map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}
          </select>
        </label>
        <label className="field">إمتى تشتغل
          <select value={r.trigger} onChange={(e) => set('trigger', e.target.value)}>
            <option value="instant">أول ما البند يدخل الطابور</option>
            <option value="daily">مرة كل يوم بعد مزامنة نون</option>
          </select>
        </label>
      </div>
      <fieldset className="steps">
        <legend>على أنهي بنود (اختياري)</legend>
        <div className="row-gap">
          {['high', 'medium', 'low'].map((x) => (
            <label key={x} className="check-inline"><input type="checkbox" checked={(r.filters.stag || []).includes(x)}
              onChange={(e) => setF('stag', e.target.checked ? [...(r.filters.stag || []), x] : (r.filters.stag || []).filter((y) => y !== x))} /> {STAG_LABEL[x]}</label>
          ))}
        </div>
        <div className="field-row">
          <label className="field">السبب فيه كلمة<input value={r.filters.text || ''} onChange={(e) => setF('text', e.target.value)} placeholder="INVALID_BRAND" /></label>
          <label className="field">الماركة<input value={r.filters.brand || ''} onChange={(e) => setF('brand', e.target.value)} /></label>
          <label className="field">قيمة المخزون من (ريال)<input type="number" min="0" value={r.filters.min_value || ''} onChange={(e) => setF('min_value', e.target.value)} /></label>
        </div>
      </fieldset>
      <label className="field">تروح لمين
        <select value={r.mode} onChange={(e) => set('mode', e.target.value)}>
          {MODES.map(([k, l]) => <option key={k} value={k}>{l}</option>)}
        </select>
      </label>
      {r.mode === 'threshold' ? (
        <>
          <label className="field">العدد<input type="number" min="1" value={r.threshold} onChange={(e) => set('threshold', e.target.value)} /></label>
          <span className="small">لو البنود أقل من {r.threshold || 'العدد'}:</span>
          {targets('targets', true)}
          <span className="small">لو {r.threshold || 'العدد'} أو أكتر، تتقسم بالنسب دي:</span>
          {targets('over_targets', true)}
        </>
      ) : targets('targets', r.mode === 'ratio')}
      <div className="field-row">
        <label className="field">أقصى عدد للشخص في اليوم<input type="number" min="1" value={r.daily_cap} onChange={(e) => set('daily_cap', e.target.value)} placeholder="من غير حد" /></label>
        <label className="field">أقصى عدد مفتوح عنده<input type="number" min="1" value={r.open_cap} onChange={(e) => set('open_cap', e.target.value)} placeholder="من غير حد" /></label>
      </div>
      <p className="muted small">اللي في إجازة بيتخطّى، واللي يزيد عن الحدود يفضل في الطابور لبكره.</p>
      <div className="row-gap">
        <button type="button" className="btn btn-primary" disabled={busy} onClick={save}>احفظ القاعدة</button>
        <button type="button" className="btn btn-ghost" onClick={onCancel}>إلغاء</button>
      </div>
    </div>
  )
}

function TeamOptions({ ctx }) {
  const o = ctx.info.opts || {}
  const [grace, setGrace] = useState(o.grace_days ?? 2)
  const [bb, setBb] = useState(o.buybox_days ?? 3)
  const [take, setTake] = useState(o.self_take ?? true)
  const [msg, setMsg] = useState(null)
  const save = async () => {
    try { await teamSettingsSave({ grace_days: Number(grace), buybox_days: Number(bb), self_take: take }); setMsg({ ok: true, text: 'اتحفظ' }); ctx.reload() } catch (e) { setMsg({ ok: false, text: errorText(e) }) }
  }
  return (
    <section className="card team-opts">
      <h3>المراجعة الأوتوماتيك</h3>
      <div className="field-row">
        <label className="field">مهلة نون قبل ما البند يرجع (أيام)<input type="number" min="1" max="14" value={grace} onChange={(e) => setGrace(e.target.value)} /></label>
        <label className="field">مهلة الـ Buy Box قبل المراجعة البشرية (أيام)<input type="number" min="1" max="14" value={bb} onChange={(e) => setBb(e.target.value)} /></label>
      </div>
      <label className="check-inline"><input type="checkbox" checked={take} onChange={(e) => setTake(e.target.checked)} /> الموظف ياخد بنود من طابور قسمه بنفسه</label>
      <div className="row-gap"><button type="button" className="btn btn-sm btn-primary" onClick={save}>احفظ</button>{msg && <span className={msg.ok ? 'ok-text small' : 'bad-text small'}>{msg.text}</span>}</div>
    </section>
  )
}

// ================================================================ reports by section and person
export function WorkReports({ ctx, from, to }) {
  const r = useLoad(() => teamItemsReport(from, to), [from, to])
  if (r.error) return <ErrorBox error={r.error} onRetry={r.reload} />
  if (r.loading && !r.data) return <Loading />
  const d = r.data
  const alerts = d.people.filter((p) => p.submitted >= 5 && p.returned / p.submitted >= 0.5)
  const maxW = Math.max(1, ...d.weekly.flatMap((w) => [w.created, w.confirmed]))
  return (
    <div className="work-reports">
      {alerts.length > 0 && (
        <div className="alert alert-warn" role="alert">
          {alerts.map((p) => <div key={p.u}><b>{p.name}</b>: سلّم {p.submitted} ورجعله {p.returned} ({pct(p.returned, p.submitted)}). محتاج متابعة.</div>)}
        </div>
      )}
      <section className="task-section">
        <h2>كل موظف</h2>
        <div className="table-wrap">
          <table className="table">
            <thead><tr><th>الموظف</th><th>سلّم</th><th>اتأكد</th><th>صح من أول مرة</th><th>نسبة الرجوع</th><th>متوسط الوقت</th><th>في اليوم</th><th>المشكلة رجعت</th><th>الجودة</th><th>مفتوح دلوقتي</th><th>متأخر</th></tr></thead>
            <tbody>
              {d.people.map((p) => (
                <tr key={p.u}>
                  <th scope="row">{p.name}</th><td className="num">{p.submitted}</td><td className="num">{p.confirmed}</td>
                  <td className="num">{pct(p.first_ok, p.confirmed)}</td>
                  <td className={`num ${p.submitted >= 5 && p.returned / p.submitted >= 0.5 ? 'bad-text strong' : ''}`}>{pct(p.returned, p.submitted)}</td>
                  <td className="num">{msText(p.avg_ms)}</td><td className="num">{(p.submitted / d.work_days).toFixed(1)}</td>
                  <td className="num">{p.recurred || '—'}</td><td className="num">{p.quality ? Number(p.quality).toFixed(1) : '—'}</td>
                  <td className="num">{p.open_now}</td><td className={`num ${p.late ? 'bad-text' : ''}`}>{p.late || '—'}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </section>
      {d.sections.length > 0 && (
        <section className="task-section">
          <h2>كل قسم</h2>
          <div className="table-wrap">
            <table className="table">
              <thead><tr><th>القسم</th><th>اتكشف</th><th>سلّم</th><th>اتأكد</th><th>صح من أول مرة</th><th>الرجوع</th><th>متوسط الوقت</th><th>المشكلة رجعت</th><th>في الطابور</th><th>أقدم بند مفتوح</th><th>الأثر</th></tr></thead>
              <tbody>
                {d.sections.filter((s) => s.created || s.submitted || s.open_now || s.confirmed).map((s) => (
                  <tr key={s.id}>
                    <th scope="row">{s.name}</th><td className="num">{s.created}</td><td className="num">{s.submitted}</td><td className="num">{s.confirmed}</td>
                    <td className="num">{pct(s.first_ok, s.confirmed)}</td><td className="num">{pct(s.returned, s.submitted)}</td><td className="num">{msText(s.avg_ms)}</td>
                    <td className="num">{s.recurred || '—'}</td><td className="num">{s.queue_now || '—'}</td>
                    <td className="small">{s.oldest_open ? ago(s.oldest_open) : '—'}</td>
                    <td className="small">{impactText(s)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          <p className="muted small">«الأثر»: في الإعلانات ومراجعة التحويل، نسبة المنتجات اللي باعت في الـ 14 يوم بعد الاعتماد. وفي السعر والمحتوى والصور والـ Buy Box: القطع المبيوعة 14 يوم قبل الإرسال قصاد 14 يوم بعد التأكيد.</p>
        </section>
      )}
      {d.weekly.length > 0 && (
        <section className="task-section">
          <h2>صحة المنظومة: اللي اتكشف قصاد اللي اتحل كل أسبوع</h2>
          <div className="week-bars" role="img" aria-label="البنود الجديدة والمتأكدة كل أسبوع">
            {d.weekly.map((w) => (
              <div key={w.week} className="week-col" title={`أسبوع ${w.week}: اتكشف ${w.created}، اتحل ${w.confirmed}`}>
                <div className="week-pair">
                  <span className="bar bar-new" style={{ height: `${(w.created / maxW) * 100}%` }} />
                  <span className="bar bar-done" style={{ height: `${(w.confirmed / maxW) * 100}%` }} />
                </div>
                <span className="muted small">{w.week.slice(5)}</span>
              </div>
            ))}
          </div>
          <div className="legend small"><span><i className="sw sw-new" /> اتكشف</span><span><i className="sw sw-done" /> اتحل</span></div>
        </section>
      )}
      <div className="report-pair">
        {d.reasons.length > 0 && (
          <section className="task-section">
            <h2>أكتر أسباب رجوع</h2>
            <ol className="reason-list">{d.reasons.map((x) => <li key={x.reason}><span>{x.reason}</span><b>{x.n}</b></li>)}</ol>
          </section>
        )}
        {d.rules.length > 0 && (
          <section className="task-section">
            <h2>القواعد</h2>
            <ol className="reason-list">{d.rules.map((x) => <li key={x.id}><span>{x.name}</span><span className="muted small">وزّعت {x.assigned} · اتأكد {x.confirmed} · رجع {x.returned}</span></li>)}</ol>
          </section>
        )}
      </div>
    </div>
  )
}
function impactText(s) {
  if (s.impact_n) return `باع ${pct(s.impact_sold, s.impact_n)} من ${s.impact_n}`
  if (s.lift_n) return `${s.units_before ?? 0} ← ${s.units_after ?? 0} قطعة (${s.lift_n} منتج)`
  return '—'
}

function groupBy(list, f) {
  const o = {}
  for (const x of list) (o[f(x)] = o[f(x)] || []).push(x)
  return o
}
