// لوحتي (every employee) and لوحة المدير (managers) — 0097.
// The KPI measures work to see where help is needed; it is not tied to pay or deductions.
// Attendance numbers are read from HR (شؤون الموظفين), never kept twice.
import { Fragment, useState } from 'react'
import { teamKpiMe, teamKpiTeam, teamManagerBoard, teamAuditList, teamAuditDecide, teamKpiSettingsSave, teamOwnerSet } from '@api'
import { useLoad, Loading, ErrorBox, Empty, Stat, go } from '../ui.jsx'
import { dateTime, errorText } from '../lib/format.js'
import { ITEM_STATUS, OUTCOME } from '../lib/work.js'
import { useKept } from '../lib/kept.js'

export const PARTS = [
  ['achievement', 'الإنجاز', 'اللي اتقفل بنجاح ÷ سعتك اليومية × أيام الشغل'],
  ['quality', 'الجودة', 'اللي اتقفل من أول مرة: من غير ما يرجع ولا نون يرفضه ولا العينة تطلع مش سليمة'],
  ['on_time', 'الالتزام بالمهلة', 'اللي اتسلّم قبل المهلة من كل اللي اتسلّم'],
  ['impact', 'الأثر', 'المنتجات اللي اتحسّنت بعد فترة الانتظار (المهام الطويلة)'],
  ['attendance', 'الحضور', 'من شؤون الموظفين: الغياب والتأخير'],
]
const fmt = (v) => (v == null ? '—' : `${Math.round(Number(v))}`)
const tone = (v) => (v == null ? undefined : v >= 80 ? 'ok' : v >= 60 ? 'warn' : 'bad')
const monthName = (m) => new Date(m).toLocaleDateString('ar-EG', { month: 'long', year: 'numeric' })

function Parts({ k, weights }) {
  return (
    <div className="kpi-parts">
      {PARTS.map(([key, label, hint]) => (
        <div key={key} className="kpi-part" title={hint}>
          <div className="kpi-part-head"><span>{label}</span><span className="muted small">وزن {weights?.[key] ?? '—'}%</span></div>
          <div className="kpi-bar" aria-hidden="true"><span className={`kpi-fill kpi-${tone(k[key]) || 'none'}`} style={{ width: `${Math.max(0, Math.min(100, Number(k[key] || 0)))}%` }} /></div>
          <b className="num">{k[key] == null ? 'مش محسوب' : `${fmt(k[key])}%`}</b>
        </div>
      ))}
    </div>
  )
}

// ================================================================ لوحتي
export function MyBoard() {
  const d = useLoad(() => teamKpiMe(), [])
  if (d.loading && !d.data) return <Loading />
  if (d.error) return <ErrorBox error={d.error} onRetry={d.reload} />
  const { today: t, month: m, months = [], weights, rank } = d.data
  const c = m.counts || {}
  return (
    <>
      <h2 className="sub-h">النهارده</h2>
      <div className="stats stats-small">
        <Stat label="اتقفل بنجاح" value={`${t.closed} من ${t.capacity}`} tone={t.closed >= t.capacity ? 'ok' : undefined} />
        <Stat label="اتسلّم" value={t.submitted} />
        <Stat label="مفتوح عندك" value={t.open} onClick={() => go('team/mine')} />
        <Stat label="مستني تحقق أو انتظار" value={t.waiting} />
        <Stat label="رجعلك" value={t.returned} tone={t.returned ? 'warn' : undefined} />
        <Stat label="متأخر" value={t.late} tone={t.late ? 'bad' : undefined} />
      </div>

      <section className="card">
        <div className="section-head">
          <h2>الشهر ده</h2>
          <span className="kpi-score">{fmt(m.score)}<small>/100</small></span>
          {rank && <span className="muted">ترتيبك: {rank}</span>}
        </div>
        <Parts k={m} weights={weights} />
        <p className="muted small">
          اتقفل بنجاح {c.success ?? 0} (منهم {c.unreviewed ?? 0} بدون مراجعة من نون) · من أول مرة {c.first_ok ?? 0} من {c.judged ?? 0} ·
          في المهلة {c.on_time ?? 0} من {c.submitted ?? 0} · اتحسّن {c.improved ?? 0} وما اتحسّنش {c.not_improved ?? 0} ·
          رجع {c.returned ?? 0} · نون ما اتغيّرش {c.bounced ?? 0}
        </p>
        <p className="muted small">المؤشر ده لمتابعة الشغل ومعرفة فين محتاج مساعدة — مش مربوط بالمرتب ولا بالخصومات.</p>
      </section>

      <section className="card">
        <div className="section-head"><h2>الحضور الشهر ده</h2><button type="button" className="btn btn-sm" onClick={() => go('hr/my-attendance')}>حضوري بالتفصيل</button></div>
        {m.hr ? (
          <div className="stats stats-small">
            <Stat label="أيام الشغل" value={m.hr.work_days} />
            <Stat label="غياب" value={m.hr.absent} tone={m.hr.absent ? 'bad' : undefined} />
            <Stat label="تأخير" value={m.hr.late} tone={m.hr.late ? 'warn' : undefined} />
          </div>
        ) : <p className="muted">مفيش بصمة مسجّلة ليك في شؤون الموظفين — الحضور مش داخل في المؤشر لحد أول بصمة.</p>}
        <button type="button" className="btn btn-sm" onClick={() => go('hr/request')}>اطلب إجازة أو إذن</button>
      </section>

      {months.length > 0 && (
        <section className="task-section">
          <h2>الشهور اللي فاتت</h2>
          <div className="table-wrap">
            <table className="table table-compact">
              <thead><tr><th>الشهر</th><th>المؤشر</th>{PARTS.map(([k, l]) => <th key={k}>{l}</th>)}</tr></thead>
              <tbody>
                {months.map((x) => (
                  <tr key={x.month}><th scope="row">{monthName(x.month)}</th><td className="num strong">{fmt(x.score)}</td>
                    {PARTS.map(([k]) => <td key={k} className="num">{fmt(x.data?.[k])}</td>)}</tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>
      )}
    </>
  )
}

// ================================================================ لوحة المدير
export function ManagerBoard({ ctx }) {
  const [view, setView] = useKept('ManagerBoard.view', 'team')
  const board = useLoad(() => teamManagerBoard(), [])
  const views = [['team', 'الفريق والمؤشر'], ['sections', 'الأقسام'], ['sample', `العينة الأسبوعية${board.data?.audit_pending ? ` (${board.data.audit_pending})` : ''}`],
    ['owners', 'أصحاب المنتجات'], ['settings', 'إعدادات المؤشر']]
  return (
    <>
      <div className="chips">
        {views.map(([k, l]) => <button key={k} type="button" className={view === k ? 'chip active' : 'chip'} onClick={() => setView(k)}>{l}</button>)}
      </div>
      {board.error && <ErrorBox error={board.error} onRetry={board.reload} />}
      {view === 'team' && <TeamKpi board={board.data} />}
      {view === 'sections' && (board.data ? <SectionsTable board={board.data} /> : <Loading />)}
      {view === 'sample' && <Sample onDone={board.reload} ctx={ctx} />}
      {view === 'owners' && <Owners ctx={ctx} count={board.data?.owners} onDone={board.reload} />}
      {view === 'settings' && <KpiSettings ctx={ctx} />}
    </>
  )
}

function TeamKpi({ board }) {
  const [month, setMonth] = useState(null)
  const d = useLoad(() => teamKpiTeam(month), [month])
  const [open, setOpen] = useState(null)
  const months = [0, 1, 2, 3, 4, 5].map((k) => { const x = new Date(); x.setDate(1); x.setMonth(x.getMonth() - k); return k === 0 ? null : x.toISOString().slice(0, 7) + '-01' })
  const alerts = (board?.attendance || []).filter((a) => a.alert)
  return (
    <>
      {board && (
        <div className="stats stats-small">
          <Stat label="عينة مستنية مراجعتك" value={board.audit_pending} tone={board.audit_pending ? 'warn' : undefined} />
          {board.hr_pending != null && <Stat label="طلبات شؤون الموظفين" value={board.hr_pending} tone={board.hr_pending ? 'warn' : undefined} onClick={() => go('hr/requests')} />}
          <Stat label="تنبيهات حضور" value={alerts.length} tone={alerts.length ? 'bad' : undefined} onClick={() => go('hr/attendance')} />
          <Stat label="متأخر في الأقسام" value={(board.sections || []).reduce((a, s) => a + Number(s.late || 0), 0)} onClick={() => go('team/monitor')} />
        </div>
      )}
      {alerts.length > 0 && (
        <div className="alert alert-warn">
          {alerts.map((a) => <div key={a.user}>{a.name}: غياب {a.absent} · تأخير {a.late} الشهر ده</div>)}
        </div>
      )}
      <div className="chips">
        {months.map((m) => <button key={m || 'now'} type="button" className={month === m ? 'chip active' : 'chip'} onClick={() => setMonth(m)}>{m ? monthName(m) : 'الشهر ده (لحظي)'}</button>)}
      </div>
      {d.loading && !d.data ? <Loading /> : d.error ? <ErrorBox error={d.error} onRetry={d.reload} /> : (
        d.data.people.length === 0 ? <Empty>مفيش موظفين في الأقسام.</Empty> : (
          <div className="table-wrap">
            <table className="table board-table kpi-table">
              <thead><tr><th>#</th><th>الموظف</th><th>المؤشر</th>{PARTS.map(([k, l]) => <th key={k} title={PARTS.find((p) => p[0] === k)[2]}>{l}</th>)}<th>النهارده</th><th>آخر شهور</th></tr></thead>
              <tbody>
                {d.data.people.map((p, n) => (
                  <Fragment key={p.user}>
                    <tr className="clickable" onClick={() => setOpen(open === p.user ? null : p.user)}>
                      <td className="num">{n + 1}</td>
                      <th scope="row">{p.name}</th>
                      <td className={`num strong ${tone(p.score) ? `${tone(p.score)}-text` : ''}`}>{fmt(p.score)}</td>
                      {PARTS.map(([k]) => <td key={k} className="num">{fmt(p[k])}</td>)}
                      <td className="num">{p.today ? `${p.today.closed}/${p.today.capacity}` : '—'}</td>
                      <td><Trend points={p.trend || []} /></td>
                    </tr>
                    {open === p.user && (
                      <tr><td colSpan={10} className="small muted">
                        اتقفل بنجاح {p.counts?.success} (بدون مراجعة {p.counts?.unreviewed}) · من أول مرة {p.counts?.first_ok}/{p.counts?.judged} ·
                        في المهلة {p.counts?.on_time}/{p.counts?.submitted} · اتحسّن {p.counts?.improved} / ما اتحسّنش {p.counts?.not_improved} ·
                        رجع {p.counts?.returned} · نون ما اتغيّرش {p.counts?.bounced} · العينة مش سليمة {p.counts?.audit_bad}
                        {p.hr && ` · غياب ${p.hr.absent} وتأخير ${p.hr.late} من ${p.hr.work_days} يوم`} · السعة {p.capacity}/يوم
                      </td></tr>
                    )}
                  </Fragment>
                ))}
              </tbody>
            </table>
          </div>
        )
      )}
      <p className="muted small">الترتيب ظاهر ليك بس. المؤشر لمتابعة الشغل ومعرفة مين محتاج مساعدة — مش مربوط بالمرتب ولا بالخصومات.</p>
    </>
  )
}

// a tiny line of the last months' scores
function Trend({ points }) {
  const v = points.map((p) => Number(p.score)).filter((x) => !Number.isNaN(x))
  if (v.length < 2) return <span className="muted small">—</span>
  const w = 70; const h = 20
  const xy = v.map((y, i) => `${(i * w) / (v.length - 1)},${h - (Math.max(0, Math.min(100, y)) / 100) * h}`).join(' ')
  return (
    <svg width={w} height={h} viewBox={`0 0 ${w} ${h}`} role="img" aria-label={`آخر ${v.length} شهور: ${v.map((x) => Math.round(x)).join('، ')}`} className="kpi-trend">
      <polyline points={xy} fill="none" stroke="currentColor" strokeWidth="1.5" />
    </svg>
  )
}

function SectionsTable({ board }) {
  return (
    <div className="table-wrap">
      <table className="table board-table">
        <thead><tr><th>القسم</th><th>النوع</th><th>طابور</th><th>مفتوح</th><th>قيد التحقق</th><th>فترة انتظار</th><th>للمراجعة</th><th>للمشرف</th><th>متأخر</th><th>اتقفل في 30 يوم</th></tr></thead>
        <tbody>
          {board.sections.map((s) => (
            <tr key={s.id}>
              <th scope="row">{s.name}</th>
              <td className="small">{s.term === 'long' ? 'طويلة' : 'قصيرة'}{s.distribute ? ' · توزيع آلي' : ''}</td>
              <td className={`num ${s.queue ? 'warn-text' : ''}`}>{s.queue || '—'}</td><td className="num">{s.open || '—'}</td>
              <td className="num">{s.checking || '—'}</td><td className="num">{s.waiting || '—'}</td>
              <td className={`num ${s.review ? 'warn-text' : ''}`}>{s.review || '—'}</td><td className={`num ${s.escalated ? 'bad-text' : ''}`}>{s.escalated || '—'}</td>
              <td className={`num ${s.late ? 'bad-text strong' : ''}`}>{s.late || '—'}</td><td className="num ok-text">{s.closed_30 || '—'}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  )
}

// ================================================================ the weekly sample (10% of what closed)
function Sample({ ctx, onDone }) {
  const d = useLoad(() => teamAuditList(4), [])
  const [bad, setBad] = useState(null)
  const [note, setNote] = useState('')
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState(null)
  if (d.loading && !d.data) return <Loading />
  if (d.error) return <ErrorBox error={d.error} onRetry={d.reload} />
  const decide = async (id, ok) => {
    setBusy(true); setErr(null)
    try { await teamAuditDecide(id, ok, ok ? null : note); setBad(null); setNote(''); d.reload(); onDone?.(); ctx.reload() } catch (e) { setErr(e) } finally { setBusy(false) }
  }
  const pending = d.data.filter((x) => !x.verdict)
  const done = d.data.filter((x) => x.verdict)
  return (
    <>
      <p className="muted small">كل أسبوع الموقع بيختار عينة من البنود اللي اتقفلت (أكتر من اللي اتقفل بدون مراجعة من نون). افتح المنتج على نون واتأكد إن الشغل اتعمل صح. «مش سليم» يرجّع البند للموظف ويتحسب عليه في الجودة.</p>
      {err && <ErrorBox error={err} />}
      {pending.length === 0 ? <Empty>مفيش عينة مستنية مراجعة.</Empty> : (
        <div className="audit-list">
          {pending.map((x) => (
            <article key={x.sample_id} className="task-card item-card">
              <div className="task-title">
                <bdi dir="ltr" className="mono strong">{x.sku}</bdi>
                <span className="item-name">{x.product_name}</span>
                {x.outcome && OUTCOME[x.outcome] && <span className={`badge outcome-${OUTCOME[x.outcome][1] || 'n'}`}>{OUTCOME[x.outcome][0]}</span>}
              </div>
              <div className="task-meta">
                <span><b>{ctx.sec(x.section_id)?.name}</b></span><span>{ctx.name(x.assignee)}</span>
                {x.reason && <span>{x.reason}</span>}<span>اتقفل {dateTime(x.confirmed_at)}</span>
                {x.result && <span className="muted">{x.result}</span>}
              </div>
              {bad === x.sample_id ? (
                <div className="task-form">
                  <label className="field">إيه اللي مش مظبوط؟ (هيوصل للموظف)
                    <input value={note} onChange={(e) => setNote(e.target.value)} maxLength={500} autoFocus />
                  </label>
                  <div className="row-gap">
                    <button type="button" className="btn btn-danger btn-sm" disabled={busy || !note.trim()} onClick={() => decide(x.sample_id, false)}>رجّعه للموظف</button>
                    <button type="button" className="btn btn-sm btn-ghost" onClick={() => setBad(null)}>إلغاء</button>
                  </div>
                </div>
              ) : (
                <div className="task-actions">
                  <button type="button" className="btn btn-primary btn-sm" disabled={busy} onClick={() => decide(x.sample_id, true)}>سليم</button>
                  <button type="button" className="btn btn-sm" disabled={busy} onClick={() => { setBad(x.sample_id); setNote('') }}>مش سليم</button>
                </div>
              )}
            </article>
          ))}
        </div>
      )}
      {done.length > 0 && (
        <section className="task-section">
          <h2>اتراجع ({done.length})</h2>
          <div className="table-wrap">
            <table className="table table-compact">
              <thead><tr><th>المنتج</th><th>القسم</th><th>الموظف</th><th>النتيجة</th><th>الحالة دلوقتي</th></tr></thead>
              <tbody>
                {done.map((x) => (
                  <tr key={x.sample_id}>
                    <td><bdi dir="ltr" className="mono">{x.sku}</bdi></td><td>{ctx.sec(x.section_id)?.name}</td><td>{ctx.name(x.assignee)}</td>
                    <td className={x.verdict === 'ok' ? 'ok-text' : 'bad-text'}>{x.verdict === 'ok' ? 'سليم' : `مش سليم: ${x.sample_note}`}</td>
                    <td>{ITEM_STATUS[x.status]}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </section>
      )}
    </>
  )
}

// ================================================================ product owners: set by hand (the rest is automatic)
function Owners({ ctx, count, onDone }) {
  const [skus, setSkus] = useState('')
  const [user, setUser] = useState('')
  const [busy, setBusy] = useState(false)
  const [msg, setMsg] = useState(null)
  const people = (ctx.info.team || []).filter((p) => p.can_work)
  const save = async (clear) => {
    const list = skus.split(/[\s,،]+/).map((x) => x.trim()).filter(Boolean)
    if (!list.length) return
    setBusy(true); setMsg(null)
    try { const n = await teamOwnerSet(list, clear ? null : user); setMsg({ ok: true, text: `اتحدّث ${n} منتج` }); setSkus(''); onDone?.(); ctx.reload() }
    catch (e) { setMsg({ ok: false, text: errorText(e) }) } finally { setBusy(false) }
  }
  return (
    <section className="card">
      <p className="muted small">
        كل منتج ليه صاحب واحد في كل الأقسام: أول ما حد يتوزّع عليه منتج من غير صاحب، يبقى هو صاحبه. أي مشكلة جديدة في المنتج تروحله هو — حتى لو سعته مليانة تروحله «عاجل»،
        ولو هو في إجازة تروح لزميله في القسم مؤقتًا. {count != null && `عندك دلوقتي ${count} منتج ليهم صاحب.`}
      </p>
      <label className="field">الـ SKUs (كل واحد في سطر أو بينهم مسافة)
        <textarea rows={4} value={skus} onChange={(e) => setSkus(e.target.value)} dir="ltr" />
      </label>
      <label className="field">صاحبهم
        <select value={user} onChange={(e) => setUser(e.target.value)}>
          <option value="">اختار</option>
          {people.map((p) => <option key={p.id} value={p.id}>{p.name}{p.owns ? ` (${p.owns})` : ''}</option>)}
        </select>
      </label>
      {msg && <p className={msg.ok ? 'ok-text' : 'bad-text'}>{msg.text}</p>}
      <div className="row-gap">
        <button type="button" className="btn btn-primary btn-sm" disabled={busy || !user || !skus.trim()} onClick={() => save(false)}>خليه صاحبهم</button>
        <button type="button" className="btn btn-sm" disabled={busy || !skus.trim()} onClick={() => save(true)}>شيل الصاحب</button>
      </div>
    </section>
  )
}

// ================================================================ the KPI settings
function KpiSettings({ ctx }) {
  const o = ctx.info.kpi || {}
  const [w, setW] = useState({ ...(o.weights || {}) })
  const [v, setV] = useState({ absence_penalty: o.absence_penalty, late_penalty: o.late_penalty, sample_pct: o.sample_pct, absence_alert: o.absence_alert, late_alert: o.late_alert })
  const [rank, setRank] = useState(!!o.rank_for_all)
  const [busy, setBusy] = useState(false)
  const [msg, setMsg] = useState(null)
  const sum = PARTS.reduce((a, [k]) => a + Number(w[k] || 0), 0)
  const save = async () => {
    setBusy(true); setMsg(null)
    try { await teamKpiSettingsSave({ weights: w, ...v, rank_for_all: rank }); setMsg({ ok: true, text: 'اتحفظ' }); ctx.reload() }
    catch (e) { setMsg({ ok: false, text: errorText(e) }) } finally { setBusy(false) }
  }
  const num = (val, set) => <input type="number" min="0" max="100" value={val ?? ''} onChange={(e) => set(e.target.value)} />
  return (
    <section className="card">
      <h2>أوزان المؤشر</h2>
      <div className="form-grid">
        {PARTS.map(([k, l, hint]) => <label key={k} className="field" title={hint}>{l} %{num(w[k], (x) => setW({ ...w, [k]: x }))}</label>)}
      </div>
      <p className={sum === 100 ? 'muted small' : 'bad-text small'}>المجموع {sum} — لازم يكون 100. الجزء اللي مالوش بيانات (زي الأثر لقسم قصير) بيتشال والباقي يتوزّع.</p>
      <h2>الحضور والعينة</h2>
      <div className="form-grid">
        <label className="field">خصم كل يوم غياب من الحضور{num(v.absence_penalty, (x) => setV({ ...v, absence_penalty: x }))}</label>
        <label className="field">خصم كل تأخير{num(v.late_penalty, (x) => setV({ ...v, late_penalty: x }))}</label>
        <label className="field">نبّهني عند غياب (أيام في الشهر){num(v.absence_alert, (x) => setV({ ...v, absence_alert: x }))}</label>
        <label className="field">نبّهني عند تأخير (مرات في الشهر){num(v.late_alert, (x) => setV({ ...v, late_alert: x }))}</label>
        <label className="field">نسبة العينة الأسبوعية %{num(v.sample_pct, (x) => setV({ ...v, sample_pct: x }))}</label>
      </div>
      <label className="check-inline"><input type="checkbox" checked={rank} onChange={(e) => setRank(e.target.checked)} /> كل موظف يشوف ترتيبه</label>
      {msg && <p className={msg.ok ? 'ok-text' : 'bad-text'}>{msg.text}</p>}
      <div className="row-gap"><button type="button" className="btn btn-primary btn-sm" disabled={busy || sum !== 100} onClick={save}>احفظ</button></div>
    </section>
  )
}
