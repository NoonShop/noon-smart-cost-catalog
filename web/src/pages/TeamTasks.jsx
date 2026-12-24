import { useEffect, useMemo, useRef, useState } from 'react'
import { teamMembers, teamTasks, teamTasksBetween, createTeamTask, teamTaskAction, teamTaskItemDone, teamSectionsInfo, teamItems } from '@api'
import { useLoad, Loading, ErrorBox, Empty, Stat, go, canEdit, can } from '../ui.jsx'
import { dateTime, errorText } from '../lib/format.js'
import { download, t as txt, n as num, d as dt } from '../lib/exporter.js'
import {
  TASK_TYPES, TASK_STATUS, HOLD_REASONS, deadlineOf, isLate, isOpen, isScheduled, heldMs, ago, duration, parseItems, eventText,
  nextWorkMorning, when, takeTeamDraft,
} from '../lib/team.js'
import { TeamReports, TeamLog } from './TeamReports.jsx'
import NoonStockImport from './NoonStockImport.jsx'
import { workCtx, Mine, Distribute, SectionBoard, Rules, WorkReports } from './TeamWork.jsx'
import { MyBoard, ManagerBoard } from './TeamDash.jsx'
import './TeamTasks.css'
import { useKept } from '../lib/kept.js'
import { useBarcodeSkus, matches } from '../lib/codeSearch.js'

// [key, label, who sees it]
const ALL_TABS = [['mine', 'شغلي'], ['me', 'لوحتي', 'worker'], ['tasks', 'مهام عامة'], ['boss', 'لوحة المدير', 'boss'], ['distribute', 'التوزيع والمراجعة', 'sup'], ['monitor', 'المتابعة', 'follow'],
  ['rules', 'التوزيع الآلي', 'follow'], ['reports', 'التقارير', 'follow'], ['log', 'سجل النشاط', 'follow']]
const OLD_TABS = { all: 'tasks', sent: 'tasks', work: 'tasks', today: 'mine', manage: 'monitor' }   // links from before the sections
const REPORT_DAYS = [['7', '7 أيام'], ['30', '30 يوم'], ['90', '90 يوم']]

export default function TeamTasks({ tab, query, profile }) {
  const manage = can(profile, 'team_manage')
  const members = useLoad(() => teamMembers(), [])
  const tasks = useLoad(() => teamTasks(30), [])
  const info = useLoad(() => teamSectionsInfo(), [])
  const items = useLoad(() => teamItems(14), [])
  const supervisor = (info.data?.me?.supervises || []).length > 0
  const follows = manage || profile.role === 'viewer' || supervisor   // the board, rules, reports and the log
  const worker = !!(info.data?.me?.works_in || []).length || (info.data?.team || []).some((p) => p.id === profile.id && p.can_work)
  const boss = !!info.data?.me?.manager
  const TABS = ALL_TABS.filter(([, , m]) => !m || (m === 'sup' ? supervisor : m === 'worker' ? worker : m === 'boss' ? boss : follows))
  const wanted = OLD_TABS[tab] || tab
  const active = TABS.some(([k]) => k === wanted) ? wanted : 'mine'
  const params = new URLSearchParams(query || '')
  const [reportDays, setReportDays] = useState('30')
  const reportRange = useMemo(() => [new Date(Date.now() - Number(reportDays) * 864e5).toISOString(), new Date(Date.now() + 60e3).toISOString()], [reportDays])
  const canSend = can(profile, 'team_send')
  const [composer, setComposer] = useState(() => {
    if (!canSend) return null
    if (params.get('draft')) return takeTeamDraft()
    return params.get('new') !== null ? { sku: params.get('new') } : null
  })
  const [flash, setFlash] = useState(Number(params.get('open')) || null)   // a task just sent opens by itself
  const writer = canEdit(profile)
  const me = profile.id

  const ctx = useMemo(() => {
    const list = members.data || []
    const name = (id) => (id ? list.find((m) => m.id === id)?.name || 'عضو' : 'النظام')
    return { me, manage, writer, canSend, name, members: list, reload: () => { tasks.reload(); members.reload() }, flash }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [members.data, me, manage, writer, canSend, flash])

  const wctx = useMemo(() => workCtx({ me, info: info.data, items: items.data, writer, reload: () => { items.reload(); info.reload() } }),
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [info.data, items.data, me, writer])
  const all = tasks.data || []
  const mineOpen = all.filter((t) => t.to_user === me && isOpen(t)).length
  const toReview = all.filter((t) => t.from_user === me && t.status === 'review').length
  const workList = items.data || []
  const myItems = workList.filter((i) => i.assignee === me && ['todo', 'doing', 'hold'].includes(i.status)).length
  const reviewItems = workList.filter((i) => ['queue', 'review'].includes(i.status) && wctx.sup(i.section_id)).length
  const counts = { mine: myItems, tasks: mineOpen + toReview, distribute: reviewItems }

  return (
    <>
      <header className="page-head">
        <div>
          <h1>مهام الفريق</h1>
          <span className="muted">كل منتج في قسم بند لوحده: يتوزّع، يتسلّم، والموقع يتأكد إن المشكلة اتحلت</span>
        </div>
        {canSend && <button type="button" className="btn btn-primary" onClick={() => setComposer({})}>+ مهمة عامة</button>}
      </header>
      <div className="chips page-tabs" role="tablist">
        {TABS.map(([k, label]) => (
          <button key={k} role="tab" aria-selected={active === k} className={active === k ? 'chip active' : 'chip'} onClick={() => go(`team/${k}`)}>
            {label}
            {counts[k] > 0 && <span className="tab-count">{counts[k]}</span>}
          </button>
        ))}
      </div>
      {(members.error || tasks.error || info.error || items.error) && (
        <ErrorBox error={members.error || tasks.error || info.error || items.error} onRetry={() => { members.reload(); tasks.reload(); info.reload(); items.reload() }} />
      )}
      {(tasks.loading && !tasks.data) || (members.loading && !members.data) || (info.loading && !info.data) || (items.loading && !items.data) ? <Loading /> : tasks.data && members.data && info.data && items.data && (
        <>
          {active === 'mine' && (
            <>
              {mineOpen + toReview > 0 && (
                <div className="alert alert-muted row-gap">
                  <span>عندك {mineOpen} مهمة عامة مفتوحة{toReview ? ` و${toReview} مستنية مراجعتك` : ''}.</span>
                  <button type="button" className="btn btn-sm" onClick={() => go('team/tasks?view=inbox')}>افتحها</button>
                </div>
              )}
              <Mine ctx={wctx} />
            </>
          )}
          {active === 'tasks' && (
            <>
              <p className="muted small">مهام مش على منتج بعينه (زي «رتّب المخزن»)، والمهام القديمة قبل الأقسام.</p>
              <Work tasks={all} ctx={ctx} initialView={tab === 'sent' ? 'sent' : params.get('view')} initialSt={params.get('st')} onCompose={setComposer} />
            </>
          )}
          {active === 'distribute' && <Distribute ctx={wctx} />}
          {active === 'me' && <MyBoard />}
          {active === 'boss' && <ManagerBoard ctx={wctx} />}
          {active === 'monitor' && (
            <>
              <SectionBoard ctx={wctx} />
              <h2 className="sub-h">المهام العامة</h2>
              <Manage tasks={all} ctx={ctx} />
            </>
          )}
          {active === 'rules' && <Rules ctx={wctx} />}
          {active === 'reports' && (
            <>
              <div className="chips">
                {REPORT_DAYS.map(([k, l]) => <button key={k} type="button" className={reportDays === k ? 'chip active' : 'chip'} onClick={() => setReportDays(k)}>{l}</button>)}
              </div>
              <WorkReports ctx={wctx} from={reportRange[0]} to={reportRange[1]} />
              <h2 className="sub-h">المهام العامة</h2>
              <TeamReports openTasks={all} ctx={ctx} />
            </>
          )}
          {active === 'log' && <TeamLog ctx={ctx} />}
        </>
      )}
      {composer && (
        <Composer initial={composer} ctx={ctx} onClose={() => setComposer(null)}
          onSent={(id, later) => { setComposer(null); setFlash(id); tasks.reload(); go(`team/tasks?view=sent&open=${id}${later ? '&st=scheduled' : ''}`) }} />
      )}
    </>
  )
}

// ---------------------------------------------------------------- the tasks page: views, status, list / board, filters
const VIEWS = [['inbox', 'الوارد ليّا'], ['sent', 'اللي بعته'], ['all', 'الكل'], ['archive', 'الأرشيف']]
const STATUS_CHIPS = [['open', 'مفتوح'], ['late', 'متأخر'], ['hold', 'انتظار'], ['scheduled', 'مجدولة'], ['review', 'للمراجعة'], ['done', 'خلص']]
const filterOf = {
  open: (t) => isOpen(t), late: isLate, scheduled: isScheduled, hold: (t) => !!t.hold_at && t.status !== 'done', review: (t) => t.status === 'review', done: (t) => t.status === 'done',
}
const BOARD = [['new', 'جديد', (t) => t.status === 'new' && !isScheduled(t)], ['doing', 'شغال عليه', (t) => t.status === 'doing'],
  ['review', 'للمراجعة', (t) => t.status === 'review'], ['done', 'خلص', (t) => t.status === 'done']]
const EMPTY_F = { text: '', type: '', who: '', from: '', to: '' }
const lsGet = (k) => { try { return window.localStorage.getItem(k) } catch { return null } }
const lsSet = (k, v) => { try { window.localStorage.setItem(k, v) } catch { /* private mode */ } }

function Work({ tasks, ctx, initialView, initialSt, onCompose }) {
  const [view, setView] = useState(VIEWS.some(([k]) => k === initialView) ? initialView : 'inbox')
  const [st, setSt] = useState(STATUS_CHIPS.some(([k]) => k === initialSt) ? initialSt : 'open')
  const [layout, setLayoutState] = useState(() => (lsGet('teamTasks.layout') === 'board' ? 'board' : 'list'))
  const [pop, setPop] = useState(null)   // 'search' | 'filters' | 'csv'
  const [q, setQ] = useKept('Work.q', '')
  const [f, setF] = useState(EMPTY_F)
  const [ex, setEx] = useState({ busy: '', error: null })
  const archive = useLoad(() => (view === 'archive'
    ? teamTasksBetween(new Date(Date.now() - 365 * 864e5).toISOString(), new Date(Date.now() - 30 * 864e5).toISOString())
    : Promise.resolve(null)), [view])
  const setLayout = (v) => { setLayoutState(v); lsSet('teamTasks.layout', v) }

  const base = useMemo(() => {
    if (view === 'archive') return (archive.data || []).filter((t) => t.status === 'done' && Date.parse(t.done_at) < Date.now() - 30 * 864e5)
    if (view === 'inbox') return tasks.filter((t) => t.to_user === ctx.me && !isScheduled(t))
    if (view === 'sent') return tasks.filter((t) => t.from_user === ctx.me)
    return tasks
  }, [view, tasks, archive.data, ctx.me])
  const codes = useBarcodeSkus(q || f.text)
  const filtered = useMemo(() => {
    const s = (q || f.text).trim().toLowerCase(); const fType = f.type.trim()
    const from = f.from ? Date.parse(`${f.from}T00:00:00`) : null; const to = f.to ? Date.parse(`${f.to}T23:59:59`) : null
    return base.filter((t) => (!fType || t.type === fType) && (!f.who || t.to_user === f.who || t.from_user === f.who)
      && (!from || Date.parse(t.created_at) >= from) && (!to || Date.parse(t.created_at) <= to)
      && (!s || t.type.toLowerCase().includes(s) || (t.note || '').toLowerCase().includes(s)
        || t.items.some((i) => matches(s, codes, i.sku, i.product_name, i.reason))))
  }, [base, q, f, codes])
  const rows = view === 'archive' || layout === 'board' ? filtered : filtered.filter(filterOf[st])
  const nFilters = Object.values(f).filter(Boolean).length
  const types = [...new Set([...TASK_TYPES, ...tasks.map((t) => t.type)])]

  async function exportXlsx() {
    setEx({ busy: 'xlsx', error: null })
    try {
      await download('xlsx', {
        fileName: 'team-tasks', title: 'مهام الفريق', rows: rows.flatMap((t) => (t.items.length ? t.items : [{}]).map((i) => ({ t, i }))),
        filters: [['العرض', VIEWS.find(([k]) => k === view)[1]], ['الحالة', view === 'archive' || layout === 'board' ? 'الكل' : STATUS_CHIPS.find(([k]) => k === st)[1]],
          ['بحث', q || f.text || '—'], ['النوع', f.type || '—'], ['العضو', f.who ? ctx.name(f.who) : '—'], ['من', f.from || '—'], ['لحد', f.to || '—']],
        columns: [['رقم المهمة', (r) => num(r.t.id)], ['المطلوب', (r) => txt(r.t.type)], ['من', (r) => txt(ctx.name(r.t.from_user))], ['لـ', (r) => txt(ctx.name(r.t.to_user))],
          ['الحالة', (r) => txt(isScheduled(r.t) ? 'مجدولة' : TASK_STATUS[r.t.status])], ['متأخرة', (r) => txt(isLate(r.t) ? 'أيوه' : '')], ['عاجل', (r) => txt(r.t.urgent ? 'أيوه' : '')],
          ['اتبعتت', (r) => dt(r.t.send_at || r.t.created_at)], ['المهلة', (r) => dt(deadlineOf(r.t))], ['خلصت', (r) => dt(r.t.done_at)],
          ['SKU', (r) => txt(r.i.sku)], ['المنتج', (r) => txt(r.i.product_name)], ['الكمية', (r) => txt(r.i.qty)], ['السعر', (r) => txt(r.i.price)],
          ['السبب', (r) => txt(r.i.reason)], ['المنتج خلص', (r) => txt(r.i.done ? 'أيوه' : '')], ['ملاحظة', (r) => txt(r.t.note)]],
      })
      setEx({ busy: '', error: null })
    } catch (e) { setEx({ busy: '', error: e }) }
  }

  return (
    <>
      <div className="work-bar">
        <div className="seg" role="tablist" aria-label="المهام">
          {VIEWS.map(([k, l]) => (
            <button key={k} type="button" role="tab" aria-selected={view === k} className={view === k ? 'on' : ''} onClick={() => setView(k)}>
              {l}{k === 'inbox' && <span className="seg-n">{tasks.filter((t) => t.to_user === ctx.me && isOpen(t)).length}</span>}
            </button>
          ))}
        </div>
        <div className="tools">
          <span className="lay" role="group" aria-label="شكل العرض">
            <button type="button" className="ibtn" aria-pressed={layout === 'list'} onClick={() => setLayout('list')} title="قائمة" aria-label="عرض قائمة"><IconList /></button>
            <button type="button" className="ibtn" aria-pressed={layout === 'board'} onClick={() => setLayout('board')} title="أعمدة" aria-label="عرض أعمدة"><IconBoard /></button>
          </span>
          <button type="button" className="ibtn" aria-expanded={pop === 'search'} onClick={() => setPop(pop === 'search' ? null : 'search')} title="بحث بالـ SKU" aria-label="بحث بالـ SKU"><IconSearch /></button>
          <button type="button" className="ibtn" aria-expanded={pop === 'filters'} onClick={() => setPop(pop === 'filters' ? null : 'filters')} title="الفلاتر" aria-label="الفلاتر">
            <IconFilter />{nFilters > 0 && <span className="ibadge">{nFilters}</span>}
          </button>
          {ctx.canSend && <button type="button" className="ibtn" aria-expanded={pop === 'csv'} onClick={() => setPop(pop === 'csv' ? null : 'csv')} title="رفع تقرير المخزون من نون" aria-label="رفع تقرير المخزون من نون"><IconUp /></button>}
          <button type="button" className="ibtn" disabled={!!ex.busy || !rows.length} onClick={exportXlsx} title="تصدير لإكسل" aria-label="تصدير لإكسل"><IconDown /></button>
        </div>
      </div>
      {view !== 'archive' && layout === 'list' && (
        <div className="dots" role="group" aria-label="الحالة">
          {STATUS_CHIPS.map(([k, l]) => (
            <button key={k} type="button" className={`dot-chip s-${k}`} aria-pressed={st === k} onClick={() => setSt(k)}>
              <i aria-hidden="true" />{l} <span className="chip-n">{filtered.filter(filterOf[k]).length}</span>
            </button>
          ))}
        </div>
      )}
      {pop === 'search' && (
        <div className="pop-panel">
          <input type="search" autoFocus value={q} onChange={(e) => setQ(e.target.value)} placeholder="اكتب الـ SKU أو الباركود: المنتج ده فين دلوقتي؟" aria-label="بحث بالـ SKU أو الباركود" />
          {q.trim() && <SkuWhere q={q.trim()} tasks={view === 'archive' ? base : tasks} ctx={ctx} />}
        </div>
      )}
      {pop === 'filters' && (
        <div className="pop-panel filters-grid">
          <input type="search" value={f.text} onChange={(e) => setF({ ...f, text: e.target.value })} placeholder="دوّر في المنتجات والملاحظات" aria-label="بحث في المهام" />
          <select value={f.type} onChange={(e) => setF({ ...f, type: e.target.value })} aria-label="فلتر بالنوع">
            <option value="">كل الأنواع</option>{types.map((x) => <option key={x} value={x}>{x}</option>)}
          </select>
          <select value={f.who} onChange={(e) => setF({ ...f, who: e.target.value })} aria-label="فلتر بالعضو">
            <option value="">كل الأعضاء</option>{ctx.members.map((m) => <option key={m.id} value={m.id}>{m.name}</option>)}
          </select>
          <label className="dt">من <input type="date" value={f.from} onChange={(e) => setF({ ...f, from: e.target.value })} /></label>
          <label className="dt">لحد <input type="date" value={f.to} onChange={(e) => setF({ ...f, to: e.target.value })} /></label>
          {nFilters > 0 && <button type="button" className="btn btn-sm btn-ghost" onClick={() => setF(EMPTY_F)}>امسح الفلاتر</button>}
        </div>
      )}
      {pop === 'csv' && <NoonStockImport onClose={() => setPop(null)} onUse={(items) => { setPop(null); onCompose({ items, type: 'سحب وإعادة إضافة' }) }} />}
      <ErrorBox error={ex.error} />
      {view === 'archive' && archive.loading && <Loading />}
      {view === 'archive' && archive.error && <ErrorBox error={archive.error} onRetry={archive.reload} />}
      {view === 'archive' && <p className="muted small">المهام اللي خلصت من أكتر من 30 يوم (لحد سنة).</p>}
      {layout === 'board' && view !== 'archive' ? <Board tasks={rows} ctx={ctx} /> : (
        <TaskList tasks={rows} ctx={ctx} empty={view === 'inbox' && st === 'open' ? 'مفيش مهام مفتوحة عندك.' : 'مفيش مهام هنا.'} />
      )}
    </>
  )
}

// «المنتج ده فين دلوقتي؟»: the latest task on each matching SKU
function SkuWhere({ q, tasks, ctx }) {
  const s = q.toLowerCase()
  const codes = useBarcodeSkus(q)
  const hits = []
  for (const t of tasks) for (const i of t.items) if (matches(s, codes, i.sku, i.product_name)) hits.push({ t, i })
  hits.sort((a, b) => b.t.created_at.localeCompare(a.t.created_at))
  const seen = new Set(); const latest = hits.filter(({ i }) => !seen.has(i.sku.toUpperCase()) && seen.add(i.sku.toUpperCase())).slice(0, 12)
  if (!latest.length) return <p className="muted small">مفيش مهام على الـ SKU ده.</p>
  return (
    <ul className="where">
      {latest.map(({ t, i }) => (
        <li key={`${t.id}-${i.id}`}>
          <span className="mono" dir="ltr">{i.sku}</span>
          <span className="small">{i.product_name || ''}</span>
          <span>عند <b>{ctx.name(t.to_user)}</b> — {t.type}</span>
          <span className={`badge task-st st-${isScheduled(t) ? 'scheduled' : t.status}`}>{isScheduled(t) ? 'مجدولة' : TASK_STATUS[t.status]}</span>
          <a href={`#task-${t.id}`} className="small" onClick={(e) => { e.preventDefault(); document.getElementById(`task-${t.id}`)?.scrollIntoView({ behavior: 'smooth', block: 'center' }) }}>شوف المهمة</a>
        </li>
      ))}
    </ul>
  )
}

function Board({ tasks, ctx }) {
  return (
    <div className="board">
      {BOARD.map(([k, l, test]) => {
        const col = tasks.filter(test)
        return (
          <section key={k} className={`board-col s-${k}`} aria-label={l}>
            <h3><i aria-hidden="true" />{l} <span className="chip-n">{col.length}</span></h3>
            {col.length ? col.map((t) => <TaskCard key={t.id} t={t} ctx={ctx} startOpen={false} compact />) : <p className="muted small">مفيش</p>}
          </section>
        )
      })}
    </div>
  )
}

const svg = (d, extra) => (
  <svg width="18" height="18" viewBox="0 0 24 24" aria-hidden="true" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round">{d}{extra}</svg>
)
const IconList = () => svg(<path d="M8 6h13M8 12h13M8 18h13M3.5 6h.01M3.5 12h.01M3.5 18h.01" />)
const IconBoard = () => svg(<><rect x="3" y="4" width="5" height="16" rx="1.5" /><rect x="10" y="4" width="5" height="11" rx="1.5" /><rect x="17" y="4" width="4" height="7" rx="1.5" /></>)
const IconSearch = () => svg(<><circle cx="11" cy="11" r="7" /><path d="M20 20l-4-4" /></>)
const IconFilter = () => svg(<path d="M3 5h18l-7 8v6l-4 2v-8z" />)
const IconUp = () => svg(<path d="M12 16V4M7 9l5-5 5 5M5 20h14" />)
const IconDown = () => svg(<path d="M12 4v12M7 11l5 5 5-5M5 20h14" />)

function TaskList({ tasks, ctx, open = false, empty = 'مفيش مهام.' }) {
  if (!tasks.length) return <Empty>{empty}</Empty>
  return <div className="task-list">{tasks.map((t) => <TaskCard key={t.id} t={t} ctx={ctx} startOpen={open || ctx.flash === t.id} />)}</div>
}

// ---------------------------------------------------------------- one task
function TaskCard({ t, ctx, startOpen, compact = false }) {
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
    <article className={`task-card tone-${tone}${compact ? ' compact' : ''}`} id={`task-${t.id}`}>
      <button type="button" className="task-head" onClick={() => setOpen((o) => !o)} aria-expanded={open}>
        <div className="task-title">
          <strong>{t.type}</strong>
          {sched ? <span className="badge task-st st-scheduled">مجدولة</span> : <span className={`badge task-st st-${t.status}`}>{TASK_STATUS[t.status]}</span>}
          {t.urgent && t.status !== 'done' && <span className="badge badge-urgent">عاجل</span>}
          {late && <span className="badge badge-bad">متأخرة</span>}
          {t.hold_at && <span className="badge badge-hold">انتظار: {t.hold_reason}</span>}
          {t.returned_count > 0 && <span className="badge badge-muted">رجعت للتعديل ({t.returned_count})</span>}
          {t.quality && <span className="badge badge-muted" title="تقييم الجودة">{'★'.repeat(t.quality)}<span className="stars-off">{'★'.repeat(5 - t.quality)}</span></span>}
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
              {reviewer && t.status === 'review' && <button type="button" className="btn btn-primary btn-sm" disabled={busy} onClick={() => { setForm('approve'); setText('') }}>اعتمد</button>}
              {reviewer && t.status === 'done' && <button type="button" className="btn btn-sm" disabled={busy} onClick={() => { setForm('rate'); setText(t.quality ? String(t.quality) : '') }}>{t.quality ? 'غيّر التقييم' : 'قيّم'}</button>}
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
          {(form === 'approve' || form === 'rate') && (
            <div className="task-form">
              <span className="field">{form === 'approve' ? 'قيّم جودة الشغل (اختياري)' : 'قيّم جودة الشغل'}</span>
              <Stars value={Number(text) || 0} onChange={(v) => setText(String(v))} />
              <div className="row-gap">
                <button type="button" className="btn btn-primary btn-sm" disabled={busy || (form === 'rate' && !text)} onClick={() => act(form, text || null)}>
                  {form === 'approve' ? 'اعتمد المهمة' : 'احفظ التقييم'}</button>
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
  const [type, setType] = useState(initial.type || '')
  const [itemsText, setItemsText] = useState(initial.items
    ? initial.items.map((x) => [x.sku, x.qty || '', x.price || '', x.reason || ''].join(' | ').replace(/( \| )+$/, '')).join('\n')
    : initial.sku ? `${initial.sku} | ` : '')
  const [urgent, setUrgent] = useState(false)
  const [due, setDue] = useState('')
  const [note, setNote] = useState(initial.note || '')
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
      onSent(id, !!sendAt)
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
        <div className="field">
          <span id="type-label">المطلوب</span>
          <Combobox value={type} onChange={setType} options={TASK_TYPES} labelledBy="type-label" placeholder="اختار من القايمة أو اكتب" />
        </div>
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

// 1–5 stars, keyboard friendly (radio group)
function Stars({ value, onChange }) {
  const labels = ['ضعيف', 'محتاج تحسين', 'كويس', 'كويس جدًا', 'ممتاز']
  return (
    <div className="stars" role="radiogroup" aria-label="التقييم">
      {[1, 2, 3, 4, 5].map((v) => (
        <button key={v} type="button" role="radio" aria-checked={value === v} aria-label={`${v} — ${labels[v - 1]}`} title={labels[v - 1]}
          className={v <= value ? 'on' : ''} onClick={() => onChange(v)}>★</button>
      ))}
      {value > 0 && <span className="muted small">{labels[value - 1]}</span>}
    </div>
  )
}

// A dropdown you can also type in: the list filters as you type, arrows + Enter pick, Esc closes.
function Combobox({ value, onChange, options, labelledBy, placeholder }) {
  const [open, setOpen] = useState(false)
  const [hi, setHi] = useState(-1)
  const box = useRef(null)
  const typed = value.trim()
  const list = options.filter((o) => !typed || options.includes(typed) || o.includes(typed))
  useEffect(() => {
    if (!open) return undefined
    const close = (e) => { if (box.current && !box.current.contains(e.target)) setOpen(false) }
    document.addEventListener('mousedown', close)
    return () => document.removeEventListener('mousedown', close)
  }, [open])
  function pick(o) { onChange(o); setOpen(false); setHi(-1) }
  function key(e) {
    if (e.key === 'ArrowDown') { e.preventDefault(); setOpen(true); setHi((h) => Math.min(list.length - 1, h + 1)) }
    else if (e.key === 'ArrowUp') { e.preventDefault(); setHi((h) => Math.max(0, h - 1)) }
    else if (e.key === 'Enter' && open && hi >= 0 && list[hi]) { e.preventDefault(); pick(list[hi]) }
    else if (e.key === 'Escape' && open) { e.stopPropagation(); setOpen(false) }
  }
  return (
    <div className={`combo${open ? ' open' : ''}`} ref={box}>
      <input role="combobox" aria-expanded={open} aria-controls="combo-list" aria-labelledby={labelledBy} aria-autocomplete="list"
        value={value} placeholder={placeholder} maxLength={80} required
        onChange={(e) => { onChange(e.target.value); setOpen(true); setHi(-1) }} onFocus={() => setOpen(true)} onClick={() => setOpen(true)} onKeyDown={key} />
      <button type="button" className="combo-btn" tabIndex={-1} aria-label="افتح القايمة" onClick={() => setOpen((o) => !o)}>
        <svg width="14" height="14" viewBox="0 0 24 24" aria-hidden="true" fill="none" stroke="currentColor" strokeWidth="2.4" strokeLinecap="round" strokeLinejoin="round"><path d="M6 9l6 6 6-6" /></svg>
      </button>
      {open && list.length > 0 && (
        <ul className="combo-list" id="combo-list" role="listbox">
          {list.map((o, i) => (
            <li key={o} role="option" aria-selected={o === value} className={`${i === hi ? 'hi' : ''}${o === value ? ' on' : ''}`}
              onMouseDown={(e) => { e.preventDefault(); pick(o) }} onMouseEnter={() => setHi(i)}>
              {o}{o === value && <span aria-hidden="true">✓</span>}
            </li>
          ))}
        </ul>
      )}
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
