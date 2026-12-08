import { useMemo, useState } from 'react'
import { teamMembers, teamTasks, teamActivity, createTeamTask, teamTaskAction, teamTaskItemDone } from '@api'
import { useLoad, Loading, ErrorBox, Empty, Stat, go, canEdit, can } from '../ui.jsx'
import { dateTime, day, errorText } from '../lib/format.js'
import {
  TASK_TYPES, TASK_STATUS, HOLD_REASONS, deadlineOf, isLate, isOpen, isScheduled, heldMs, ago, duration, parseItems, eventText,
  nextWorkMorning, when,
} from '../lib/team.js'
import './TeamTasks.css'

const ALL_TABS = [['today', 'شغلي النهارده'], ['all', 'كل المهام'], ['sent', 'اللي بعتّه'], ['manage', 'المتابعة', true], ['log', 'السجل', true]]

export default function TeamTasks({ tab, query, profile }) {
  const manage = can(profile, 'team_manage')
  const follows = manage || profile.role === 'viewer'   // the manager view and the log: admins, team managers, followers
  const TABS = ALL_TABS.filter(([, , m]) => !m || follows)
  const active = TABS.some(([k]) => k === tab) ? tab : 'today'
  const params = new URLSearchParams(query || '')
  const members = useLoad(() => teamMembers(), [])
  const tasks = useLoad(() => teamTasks(30), [])
  const canSend = can(profile, 'team_send')
  const [composer, setComposer] = useState(canSend && params.get('new') !== null ? { sku: params.get('new') } : null)
  const [flash, setFlash] = useState(null)
  const writer = canEdit(profile)
  const me = profile.id

  const ctx = useMemo(() => {
    const list = members.data || []
    const name = (id) => list.find((m) => m.id === id)?.name || 'عضو'
    return { me, manage, writer, name, members: list, reload: tasks.reload, flash }
  }, [members.data, me, manage, writer, tasks.reload, flash])

  const all = tasks.data || []
  const mineOpen = all.filter((t) => t.to_user === me && t.status !== 'done' && t.status !== 'review').length
  const toReview = all.filter((t) => t.from_user === me && t.status === 'review').length

  return (
    <>
      <header className="page-head">
        <div>
          <h1>مهام الفريق</h1>
          <span className="muted">مهام بالـ SKU بين أعضاء الفريق، ومتابعة المتأخر والانتظار</span>
        </div>
        {canSend && <button type="button" className="btn btn-primary" onClick={() => setComposer({})}>+ مهمة جديدة</button>}
      </header>
      <div className="chips page-tabs" role="tablist">
        {TABS.map(([k, label]) => (
          <button key={k} role="tab" aria-selected={active === k} className={active === k ? 'chip active' : 'chip'} onClick={() => go(`team/${k}`)}>
            {label}
            {k === 'today' && mineOpen + toReview > 0 && <span className="tab-count">{mineOpen + toReview}</span>}
          </button>
        ))}
      </div>
      {(members.error || tasks.error) && <ErrorBox error={members.error || tasks.error} onRetry={() => { members.reload(); tasks.reload() }} />}
      {(tasks.loading && !tasks.data) || (members.loading && !members.data) ? <Loading /> : tasks.data && members.data && (
        <>
          {active === 'today' && <Today tasks={all} ctx={ctx} />}
          {active === 'all' && <AllTasks tasks={all} ctx={ctx} />}
          {active === 'sent' && <TaskList tasks={all.filter((t) => t.from_user === me)} ctx={ctx} empty="لسه مابعتّش مهام في آخر 30 يوم." />}
          {active === 'manage' && <Manage tasks={all} ctx={ctx} />}
          {active === 'log' && <Log ctx={ctx} />}
        </>
      )}
      {composer && (
        <Composer initial={composer} ctx={ctx} onClose={() => setComposer(null)}
          onSent={(id) => { setComposer(null); setFlash(id); tasks.reload(); if (active !== 'sent' && active !== 'all') go('team/sent') }} />
      )}
    </>
  )
}

// ---------------------------------------------------------------- my day
function Today({ tasks, ctx }) {
  const review = tasks.filter((t) => t.from_user === ctx.me && t.status === 'review')
  const mine = tasks.filter((t) => t.to_user === ctx.me && isOpen(t))
    .sort((a, b) => (isLate(b) - isLate(a)) || (b.urgent - a.urgent) || (!!a.hold_at - !!b.hold_at) || (deadlineOf(a) - deadlineOf(b)))
  const late = mine.filter(isLate).length
  return (
    <>
      <div className="stats stats-small">
        <Stat label="عندك مفتوحة" value={mine.length} />
        <Stat label="متأخرة" value={late} tone={late ? 'bad' : undefined} />
        <Stat label="في الانتظار" value={mine.filter((t) => t.hold_at).length} />
        <Stat label="مستنية مراجعتك" value={review.length} tone={review.length ? 'warn' : undefined} />
      </div>
      {review.length > 0 && (
        <section className="task-section">
          <h2>مستنية مراجعتك</h2>
          <TaskList tasks={review} ctx={ctx} open />
        </section>
      )}
      <section className="task-section">
        <h2>المهام اللي عندك</h2>
        <TaskList tasks={mine} ctx={ctx} open empty="مفيش مهام مفتوحة عندك. أي مهمة تتبعتلك هتظهر هنا." />
      </section>
    </>
  )
}

// ---------------------------------------------------------------- all tasks with filters
const FILTERS = [['open', 'مفتوحة'], ['late', 'متأخرة'], ['hold', 'في الانتظار'], ['review', 'للمراجعة'], ['scheduled', 'مجدولة'], ['done', 'خلصت'], ['all', 'الكل']]
const filterOf = {
  open: (t) => isOpen(t), late: isLate, scheduled: isScheduled, hold: (t) => !!t.hold_at, review: (t) => t.status === 'review', done: (t) => t.status === 'done', all: () => true,
}
function AllTasks({ tasks, ctx }) {
  const [f, setF] = useState('open')
  const [who, setWho] = useState('')
  const [q, setQ] = useState('')
  const rows = useMemo(() => {
    const s = q.trim().toLowerCase()
    return tasks.filter(filterOf[f]).filter((t) => !who || t.to_user === who || t.from_user === who).filter((t) => !s
      || t.type.toLowerCase().includes(s) || (t.note || '').toLowerCase().includes(s)
      || t.items.some((i) => i.sku.toLowerCase().includes(s) || (i.product_name || '').toLowerCase().includes(s)))
  }, [tasks, f, who, q])
  return (
    <>
      <div className="toolbar">
        <input className="search" type="search" placeholder="دوّر بالـ SKU أو اسم المنتج أو المطلوب…" value={q} onChange={(e) => setQ(e.target.value)} />
        <select value={who} onChange={(e) => setWho(e.target.value)} aria-label="العضو">
          <option value="">كل الأعضاء</option>
          {ctx.members.map((m) => <option key={m.id} value={m.id}>{m.name}</option>)}
        </select>
      </div>
      <div className="chips">
        {FILTERS.map(([k, l]) => (
          <button key={k} type="button" className={f === k ? 'chip active' : 'chip'} onClick={() => setF(k)}>
            {l} <span className="chip-n">{tasks.filter(filterOf[k]).length}</span>
          </button>
        ))}
      </div>
      <TaskList tasks={rows} ctx={ctx} empty="مفيش مهام بالفلتر ده." />
    </>
  )
}

function TaskList({ tasks, ctx, open = false, empty = 'مفيش مهام.' }) {
  if (!tasks.length) return <Empty>{empty}</Empty>
  return <div className="task-list">{tasks.map((t) => <TaskCard key={t.id} t={t} ctx={ctx} startOpen={open || ctx.flash === t.id} />)}</div>
}

// ---------------------------------------------------------------- one task
function TaskCard({ t, ctx, startOpen }) {
  const [open, setOpen] = useState(startOpen)
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState(null)
  const [form, setForm] = useState(null)   // 'hold' | 'return' | 'reassign' | 'delete'
  const [text, setText] = useState('')
  const [comment, setComment] = useState('')
  const late = isLate(t)
  const sched = isScheduled(t)
  const isTo = t.to_user === ctx.me; const isFrom = t.from_user === ctx.me
  const worker = ctx.writer && (isTo || ctx.manage)
  const reviewer = ctx.writer && (isFrom || ctx.manage)
  const doneItems = t.items.filter((i) => i.done).length
  const tone = sched ? 'scheduled' : t.status === 'done' ? 'done' : late ? 'late' : t.hold_at ? 'hold' : t.status === 'review' ? 'review' : t.urgent ? 'urgent' : t.status

  async function act(action, body = null, to = null) {
    setBusy(true); setErr(null)
    try { await teamTaskAction(t.id, action, body, to); setForm(null); setText(''); ctx.reload() } catch (e) { setErr(e) } finally { setBusy(false) }
  }
  async function tick(item) {
    setErr(null)
    try { await teamTaskItemDone(item.id, !item.done); ctx.reload() } catch (e) { setErr(e) }
  }
  async function send(e) {
    e.preventDefault()
    if (!comment.trim()) return
    await act('comment', comment.trim()); setComment('')
  }

  return (
    <article className={`task-card tone-${tone}`} id={`task-${t.id}`}>
      <button type="button" className="task-head" onClick={() => setOpen((o) => !o)} aria-expanded={open}>
        <div className="task-title">
          <strong>{t.type}</strong>
          {sched ? <span className="badge task-st st-scheduled">مجدولة</span> : <span className={`badge task-st st-${t.status}`}>{TASK_STATUS[t.status]}</span>}
          {t.urgent && t.status !== 'done' && <span className="badge badge-urgent">عاجل</span>}
          {late && <span className="badge badge-bad">متأخرة</span>}
          {t.hold_at && <span className="badge badge-hold">انتظار: {t.hold_reason}</span>}
          {t.returned_count > 0 && <span className="badge badge-muted">رجعت للتعديل ({t.returned_count})</span>}
        </div>
        <div className="task-meta">
          <span>{ctx.name(t.from_user)} ← <b>{ctx.name(t.to_user)}</b></span>
          <span>{ago(t.created_at)}</span>
          {t.items.length > 0 && <span>{t.items.length} منتج{doneItems ? ` (${doneItems} خلص)` : ''}</span>}
          {isOpen(t) && <span className={late ? 'bad-text' : ''}>{t.due_at ? 'مطلوبة قبل' : 'المهلة'} {dateTime(deadlineOf(t))}</span>}
          {t.status === 'done' && <span>خلصت {ago(t.done_at)}</span>}
          {sched && <span className="strong">هتتبعت {when(t.send_at)}</span>}
        </div>
      </button>

      {open && (
        <div className="task-body">
          {t.note && <p className="task-note">{t.note}</p>}
          {t.items.length > 0 && (
            <div className="table-wrap">
              <table className="table table-compact">
                <thead><tr>{worker && t.status !== 'done' && <th aria-label="خلص" />}<th>SKU</th><th>المنتج</th><th>الكمية</th><th>السعر</th><th>السبب</th></tr></thead>
                <tbody>
                  {t.items.map((i) => (
                    <tr key={i.id} className={i.done ? 'item-done' : ''}>
                      {worker && t.status !== 'done' && (
                        <td><input type="checkbox" checked={i.done} onChange={() => tick(i)} aria-label={`${i.sku} خلص`} /></td>
                      )}
                      <td className="mono" dir="ltr">{i.product_sku ? <a href={`#/product/${encodeURIComponent(i.product_sku)}`}>{i.sku}</a> : i.sku}</td>
                      <td className="name-cell">{i.product_name || <span className="muted small">مش في الكتالوج</span>}</td>
                      <td className="num">{i.qty || '—'}</td>
                      <td className="num">{i.price || '—'}</td>
                      <td className="small">{i.reason || '—'}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}

          {ctx.writer && sched && (
            <div className="task-actions">
              {(isFrom || ctx.manage) && <button type="button" className="btn btn-primary btn-sm" disabled={busy} onClick={() => act('send_now')}>ابعتها دلوقتي</button>}
              {(isFrom || ctx.manage) && <button type="button" className="btn btn-sm btn-danger" disabled={busy} onClick={() => setForm('delete')}>امسح</button>}
            </div>
          )}
          {ctx.writer && !sched && (
            <div className="task-actions">
              {worker && t.status === 'new' && !t.hold_at && <button type="button" className="btn btn-primary btn-sm" disabled={busy} onClick={() => act('start')}>ابدأ</button>}
              {worker && isOpen(t) && <button type="button" className={`btn btn-sm ${t.status === 'doing' ? 'btn-primary' : ''}`} disabled={busy} onClick={() => act('done')}>خلصت</button>}
              {worker && isOpen(t) && <button type="button" className="btn btn-sm" disabled={busy} onClick={() => act('submit')}>سلّم للمراجعة</button>}
              {worker && isOpen(t) && !t.hold_at && <button type="button" className="btn btn-sm" disabled={busy} onClick={() => { setForm('hold'); setText(HOLD_REASONS[0]) }}>انتظار</button>}
              {worker && t.hold_at && <button type="button" className="btn btn-primary btn-sm" disabled={busy} onClick={() => act('resume')}>كمّل الشغل</button>}
              {reviewer && t.status === 'review' && <button type="button" className="btn btn-primary btn-sm" disabled={busy} onClick={() => act('approve')}>اعتمد</button>}
              {reviewer && t.status === 'review' && <button type="button" className="btn btn-sm" disabled={busy} onClick={() => { setForm('return'); setText('') }}>رجّعها للتعديل</button>}
              {reviewer && t.status === 'done' && <button type="button" className="btn btn-sm" disabled={busy} onClick={() => act('reopen')}>افتحها تاني</button>}
              {(isTo || isFrom || ctx.manage) && t.status !== 'done' && <button type="button" className="btn btn-sm" disabled={busy} onClick={() => { setForm('reassign'); setText('') }}>حوّل لحد تاني</button>}
              {(ctx.manage || (isFrom && t.status === 'new')) && <button type="button" className="btn btn-sm btn-danger" disabled={busy} onClick={() => setForm('delete')}>امسح</button>}
            </div>
          )}

          {form === 'hold' && (
            <div className="task-form">
              <label className="field">سبب الانتظار (العداد هيقف لحد ما ترجع للشغل)
                <select value={HOLD_REASONS.includes(text) ? text : 'other'} onChange={(e) => setText(e.target.value === 'other' ? '' : e.target.value)}>
                  {HOLD_REASONS.map((r) => <option key={r} value={r}>{r}</option>)}
                  <option value="other">سبب تاني…</option>
                </select>
              </label>
              {!HOLD_REASONS.includes(text) && <input placeholder="اكتب السبب" value={text} onChange={(e) => setText(e.target.value)} maxLength={200} />}
              <div className="row-gap"><button type="button" className="btn btn-primary btn-sm" disabled={busy || !text.trim()} onClick={() => act('hold', text.trim())}>حطها في الانتظار</button>
                <button type="button" className="btn btn-sm btn-ghost" onClick={() => setForm(null)}>إلغاء</button></div>
            </div>
          )}
          {form === 'return' && (
            <div className="task-form">
              <label className="field">إيه اللي محتاج يتعدل؟
                <textarea rows={2} value={text} onChange={(e) => setText(e.target.value)} maxLength={2000} />
              </label>
              <div className="row-gap"><button type="button" className="btn btn-primary btn-sm" disabled={busy || !text.trim()} onClick={() => act('return', text.trim())}>رجّعها للتعديل</button>
                <button type="button" className="btn btn-sm btn-ghost" onClick={() => setForm(null)}>إلغاء</button></div>
            </div>
          )}
          {form === 'reassign' && (
            <div className="task-form">
              <label className="field">حوّلها لمين؟
                <select value={text} onChange={(e) => setText(e.target.value)}>
                  <option value="">اختار</option>
                  {ctx.members.filter((m) => m.can_work && m.id !== t.to_user).map((m) => <option key={m.id} value={m.id}>{m.name}</option>)}
                </select>
              </label>
              <div className="row-gap"><button type="button" className="btn btn-primary btn-sm" disabled={busy || !text} onClick={() => act('reassign', null, text)}>حوّلها</button>
                <button type="button" className="btn btn-sm btn-ghost" onClick={() => setForm(null)}>إلغاء</button></div>
            </div>
          )}
          {form === 'delete' && (
            <div className="task-form">
              <p className="small">هتتمسح المهمة دي ومنتجاتها. المسح بيتسجل في السجل.</p>
              <div className="row-gap"><button type="button" className="btn btn-danger btn-sm" disabled={busy} onClick={() => act('delete')}>امسح المهمة</button>
                <button type="button" className="btn btn-sm btn-ghost" onClick={() => setForm(null)}>إلغاء</button></div>
            </div>
          )}
          {err && <div className="alert alert-bad">{errorText(err)}</div>}

          <ol className="timeline">
            {t.events.map((e) => (
              <li key={e.id} className={e.kind === 'comment' ? 'ev-comment' : ''}>
                <b>{ctx.name(e.actor)}</b> <span className="ev-text">{eventText(e, ctx.name)}</span>
                <span className="muted small" title={dateTime(e.created_at)}>{ago(e.created_at)}</span>
              </li>
            ))}
            {t.hold_at && <li className="muted small">في الانتظار بقالها {duration(Date.now() - Date.parse(t.hold_at))}</li>}
            {!t.hold_at && heldMs(t) > 0 && <li className="muted small">اتوقفت إجمالي {duration(heldMs(t))}، واتضافت للمهلة</li>}
          </ol>
          {ctx.writer && (
            <form className="comment-form" onSubmit={send}>
              <input placeholder="اكتب تعليق…" value={comment} onChange={(e) => setComment(e.target.value)} maxLength={2000} aria-label="تعليق" />
              <button type="submit" className="btn btn-sm" disabled={busy || !comment.trim()}>علّق</button>
            </form>
          )}
        </div>
      )}
    </article>
  )
}

// ---------------------------------------------------------------- new task
const pad = (n) => String(n).padStart(2, '0')
const localInput = (ms) => { const d = new Date(ms); return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}` }
const WHEN = [['now', 'دلوقتي'], ['tomorrow', 'أول يوم شغل الصبح'], ['after', 'اليوم اللي بعده'], ['pick', 'ميعاد تختاره']]

function Composer({ initial, ctx, onClose, onSent }) {
  const workers = ctx.members.filter((m) => m.can_work)
  const [to, setTo] = useState('')
  const [type, setType] = useState('')
  const [otherType, setOtherType] = useState(false)
  const [itemsText, setItemsText] = useState(initial.sku ? `${initial.sku} | ` : '')
  const [urgent, setUrgent] = useState(false)
  const [due, setDue] = useState('')
  const [note, setNote] = useState('')
  const [whenKey, setWhenKey] = useState('now')
  const [pickAt, setPickAt] = useState(() => localInput(nextWorkMorning()))
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState(null)
  const items = parseItems(itemsText)
  const sendAt = whenKey === 'tomorrow' ? nextWorkMorning(Date.now(), 1) : whenKey === 'after' ? nextWorkMorning(Date.now(), 2)
    : whenKey === 'pick' && pickAt ? new Date(pickAt).getTime() : null
  const pickTooSoon = whenKey === 'pick' && (!sendAt || sendAt <= Date.now())

  async function submit(e) {
    e.preventDefault(); setBusy(true); setErr(null)
    try {
      const id = await createTeamTask({ to, type: type.trim(), items, note: note.trim() || null, urgent,
        due: due ? new Date(`${due}T17:00:00`).toISOString() : null, sendAt: sendAt ? new Date(sendAt).toISOString() : null })
      onSent(id)
    } catch (e2) { setErr(e2) } finally { setBusy(false) }
  }
  return (
    <div className="modal-back" role="presentation" onClick={(e) => e.target === e.currentTarget && onClose()}>
      <form className="composer card" role="dialog" aria-modal="true" aria-labelledby="composer-title" onSubmit={submit}
        onKeyDown={(e) => e.key === 'Escape' && onClose()}>
        <div className="composer-head">
          <h2 id="composer-title">مهمة جديدة</h2>
          <button type="button" className="btn btn-sm btn-ghost" onClick={onClose} aria-label="اقفل">✕</button>
        </div>
        <label className="field">لمين؟
          <select value={to} onChange={(e) => setTo(e.target.value)} required autoFocus>
            <option value="">اختار عضو</option>
            {workers.map((m) => <option key={m.id} value={m.id}>{m.name}{m.is_me ? ' (أنا)' : ''}</option>)}
          </select>
        </label>
        <fieldset className="field pick-field">
          <legend>المطلوب</legend>
          <div className="pick-grid" role="radiogroup" aria-label="المطلوب">
            {TASK_TYPES.filter((x) => x !== 'أخرى').map((x) => (
              <button key={x} type="button" role="radio" aria-checked={!otherType && type === x}
                className={!otherType && type === x ? 'pick on' : 'pick'} onClick={() => { setOtherType(false); setType(x) }}>{x}</button>
            ))}
            <button type="button" role="radio" aria-checked={otherType} className={otherType ? 'pick on' : 'pick'}
              onClick={() => { setOtherType(true); setType('') }}>حاجة تانية…</button>
          </div>
          {otherType && <input value={type} onChange={(e) => setType(e.target.value)} placeholder="اكتب المطلوب" maxLength={80} autoFocus aria-label="المطلوب" />}
        </fieldset>
        <label className="field">المنتجات
          <textarea rows={5} dir="auto" value={itemsText} onChange={(e) => setItemsText(e.target.value)}
            placeholder={'كل منتج في سطر:\nSKU | الكمية | السعر | السبب\nأو الزق من إكسل على طول'} />
          <span className="muted small">{items.length} منتج. الكمية والسعر والسبب اختياري، والـ SKU بيتعرف من الكتالوج.</span>
        </label>
        <fieldset className="field pick-field">
          <legend>إمتى تتبعت؟</legend>
          <div className="pick-row" role="radiogroup" aria-label="إمتى تتبعت؟">
            {WHEN.map(([k, l]) => (
              <button key={k} type="button" role="radio" aria-checked={whenKey === k} className={whenKey === k ? 'pick on' : 'pick'}
                onClick={() => setWhenKey(k)}>{l}</button>
            ))}
          </div>
          {whenKey === 'pick' && <input type="datetime-local" value={pickAt} min={localInput(Date.now())} onChange={(e) => setPickAt(e.target.value)} aria-label="يوم ووقت الإرسال" />}
          <span className={`small ${pickTooSoon ? 'bad-text' : 'muted'}`}>
            {pickTooSoon ? 'اختار ميعاد جاي' : sendAt ? `هتوصل لـ ${to ? ctx.name(to) : 'العضو'} ${when(sendAt)}، ولحد ساعتها مش هتظهر عنده.` : 'هتوصل على طول.'}
          </span>
        </fieldset>
        <div className="field-row">
          <label className="field">مطلوبة قبل (اختياري)
            <input type="date" value={due} onChange={(e) => setDue(e.target.value)} />
          </label>
          <label className="inline-check composer-urgent"><input type="checkbox" checked={urgent} onChange={(e) => setUrgent(e.target.checked)} /> عاجل</label>
        </div>
        <label className="field">ملاحظة (اختياري)
          <textarea rows={2} value={note} onChange={(e) => setNote(e.target.value)} maxLength={2000} placeholder="مثلاً: الصور اتغيرت، أو السعر الجديد" />
        </label>
        {err && <div className="alert alert-bad">{errorText(err)}</div>}
        <button type="submit" className="btn btn-primary btn-block" disabled={busy || !to || !type.trim() || pickTooSoon || (!items.length && !note.trim())}>
          {busy ? 'جاري الإرسال…' : sendAt ? 'جدول المهمة' : 'ابعت المهمة'}
        </button>
      </form>
    </div>
  )
}

// ---------------------------------------------------------------- manager view
function Manage({ tasks, ctx }) {
  const open = tasks.filter(isOpen)
  const late = open.filter(isLate)
  const held = open.filter((t) => t.hold_at).sort((a, b) => a.hold_at.localeCompare(b.hold_at))
  const review = tasks.filter((t) => t.status === 'review')
  const today0 = new Date(); today0.setHours(0, 0, 0, 0)
  const doneToday = tasks.filter((t) => t.status === 'done' && Date.parse(t.done_at) >= today0.getTime()).length
  const week = Date.now() - 7 * 864e5
  const people = ctx.members.filter((m) => m.can_work).map((m) => {
    const mine = tasks.filter((t) => t.to_user === m.id)
    return { m, open: mine.filter(isOpen).length, late: mine.filter(isLate).length, held: mine.filter((t) => isOpen(t) && t.hold_at).length,
      review: mine.filter((t) => t.status === 'review').length, done7: mine.filter((t) => t.status === 'done' && Date.parse(t.done_at) >= week).length,
      oldest: mine.filter(isOpen).reduce((o, t) => Math.min(o, Date.parse(t.created_at)), Infinity) }
  })
  return (
    <>
      <div className="stats">
        <Stat label="مفتوحة" value={open.length} />
        <Stat label="متأخرة" value={late.length} tone={late.length ? 'bad' : undefined} />
        <Stat label="في الانتظار" value={held.length} tone={held.length ? 'warn' : undefined} />
        <Stat label="مستنية مراجعة" value={review.length} />
        <Stat label="مجدولة" value={tasks.filter(isScheduled).length} />
        <Stat label="خلصت النهارده" value={doneToday} tone={doneToday ? 'ok' : undefined} />
      </div>
      <section className="card">
        <h2>حِمل كل واحد</h2>
        <div className="table-wrap">
          <table className="table">
            <thead><tr><th>العضو</th><th>مفتوحة</th><th>متأخرة</th><th>انتظار</th><th>للمراجعة</th><th>خلص في 7 أيام</th><th>أقدم مهمة مفتوحة</th></tr></thead>
            <tbody>
              {people.map((p) => (
                <tr key={p.m.id}>
                  <td>{p.m.name}</td>
                  <td className="num strong">{p.open}</td>
                  <td className={`num ${p.late ? 'bad-text strong' : ''}`}>{p.late}</td>
                  <td className="num">{p.held}</td>
                  <td className="num">{p.review}</td>
                  <td className="num">{p.done7}</td>
                  <td className="small">{Number.isFinite(p.oldest) ? ago(new Date(p.oldest).toISOString()) : '—'}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </section>
      <section className="task-section"><h2>المتأخرة</h2><TaskList tasks={late} ctx={ctx} empty="مفيش مهام متأخرة." /></section>
      <section className="task-section"><h2>في الانتظار (الأقدم الأول)</h2><TaskList tasks={held} ctx={ctx} empty="مفيش مهام في الانتظار." /></section>
      <section className="task-section"><h2>مستنية مراجعة</h2><TaskList tasks={review} ctx={ctx} empty="مفيش مهام مستنية مراجعة." /></section>
    </>
  )
}

// ---------------------------------------------------------------- activity log
function Log({ ctx }) {
  const log = useLoad(() => teamActivity(14), [])
  const [who, setWho] = useState('')
  const rows = (log.data || []).filter((e) => !who || e.actor === who)
  return (
    <section className="card">
      <div className="section-head">
        <h2>سجل النشاط (آخر 14 يوم)</h2>
        <select value={who} onChange={(e) => setWho(e.target.value)} aria-label="العضو">
          <option value="">كل الأعضاء</option>
          {ctx.members.map((m) => <option key={m.id} value={m.id}>{m.name}</option>)}
        </select>
      </div>
      {log.error && <ErrorBox error={log.error} onRetry={log.reload} />}
      {log.loading && !log.data && <Loading />}
      {log.data && (rows.length === 0 ? <Empty>مفيش نشاط في الفترة دي.</Empty> : (
        <ol className="timeline log">
          {rows.map((e) => (
            <li key={e.id}>
              <span className="muted small log-at">{day(e.created_at)} {new Date(e.created_at).toLocaleTimeString('ar-EG-u-nu-latn', { hour: 'numeric', minute: '2-digit' })}</span>
              <b>{ctx.name(e.actor)}</b> <span className="ev-text">{eventText(e, ctx.name)}</span>
              {e.type && e.kind !== 'deleted' && <span className="muted small"> — {e.type}</span>}
            </li>
          ))}
        </ol>
      ))}
    </section>
  )
}
