import { useState } from 'react'
import { reviewProducts, lastRunResults, pinnedCosts, unlockManualCost, setManualCost } from '@api'
import { STATUS, REVIEW_STATUSES, money, plain, dateTime, errorText } from '../lib/format.js'
import { useLoad, Loading, ErrorBox, StatusBadge, Empty, Notice, go, can } from '../ui.jsx'
import Candidates from './Candidates.jsx'
import PackQty from './PackQty.jsx'
import './Review.css'
import { useKept } from '../lib/kept.js'

const HELP = {
  no_barcode: 'أضف الباركود في ملف Noon وأعد الاستيراد.',
  barcode_not_in_odoo: 'تأكد من الباركود على Noon أو في Odoo.',
  multiple_odoo_products: 'نفس الباركود على أكثر من منتج في Odoo — يحتاج تصحيح في Odoo.',
  no_team_po: 'مفيش أي طلب شراء مؤكد للمنتج ده في Odoo. لو فيه تكلفة قديمة فهي محفوظة.',
  ambiguous_po_lines: 'طلبات الشراء محتاجة مراجعة (مثلاً بعملة غير الريال) — راجعها في Odoo.',
  discount_exceeds_cost: 'السعر الجديد أقل من الخصم الثابت — عدّل الخصم من صفحة المنتج.',
  barcode_changed: 'التكلفة القديمة محفوظة لحد التحديث الجاي بالباركود الجديد.',
  odoo_error: 'حصل خطأ أثناء القراءة من Odoo — هيتعاد في التحديث الجاي.',
}

const TONE = { warn: 'rv-warn', bad: 'rv-bad', info: 'rv-info', muted: 'rv-mute', ok: 'rv-ok' }
const VIEWS = [['', 'محتاج مراجعة'], ['pinned', 'مثبتة'], ['qty', 'عدد القطع']]

export default function Review({ profile }) {
  const [view, setView] = useState(() => (window.location.hash.includes('pinned') ? 'pinned' : window.location.hash.includes('qty') ? 'qty' : ''))
  const [status, setStatus] = useKept('Review.status', '')
  const [open, setOpen] = useState(null)
  const [msg, setMsg] = useState(null)
  const [busy, setBusy] = useState('')
  const pinned = useLoad(() => pinnedCosts().catch(() => null), [])
  const { data, error, loading, reload } = useLoad(async () => {
    if (view) return null
    const rows = await reviewProducts(status || null)
    const runs = await lastRunResults(rows.slice(0, 300).map((r) => r.id))
    const latest = {}
    for (const r of runs) if (!latest[r.product_id]) latest[r.product_id] = r
    return { rows, latest }
  }, [status, view])
  const canPin = can(profile, 'manual_cost')

  async function approve(r, c) {
    if (!window.confirm(`تعتمد ${plain(c.price)} كسعر وحدة لـ ${r.sku}؟ التكلفة هتتثبت لحد ما تلغي التثبيت.`)) return
    setBusy(`${r.id}:${c.line_id}`); setMsg(null)
    try {
      await setManualCost(r.sku, Number(c.price), `اعتماد من مراجعة التكلفة — ${c.po || ''}${c.line_id ? ` سطر #${c.line_id}` : ''}`.trim())
      setMsg({ ok: true, text: `اتعتمدت تكلفة ${r.sku}: ${plain(c.price)}` }); setOpen(null); reload(); pinned.reload()
    } catch (e) { setMsg({ ok: false, text: errorText(e) }) } finally { setBusy('') }
  }

  return (
    <div className="rv">
      <header className="page-head">
        <div>
          <h1>مراجعة التكلفة</h1>
          {!view && data && <span className="muted">{data.rows.length} منتج محتاجين قرار</span>}
          {view === 'pinned' && <span className="muted">تكاليف مكتوبة يدوي ومثبتة</span>}
          {view === 'qty' && <span className="muted">عدد القطع من اسم المنتج</span>}
        </div>
        <div className="rv-seg" role="tablist">
          {VIEWS.map(([k, l]) => (
            <button key={k} role="tab" aria-selected={view === k} className={view === k ? 'on' : ''}
              onClick={() => { setView(k); setOpen(null); setMsg(null) }}>
              {l}
              {k === '' && data && !status && <b>{data.rows.length}</b>}
              {k === 'pinned' && pinned.data && <b>{pinned.data.length}</b>}
            </button>
          ))}
        </div>
      </header>

      {view === 'pinned' && <Pinned profile={profile} />}
      {view === 'qty' && <PackQty profile={profile} />}
      {!view && (
        <>
          <label className="rv-reasons">السبب
            <select value={status} onChange={(e) => setStatus(e.target.value)}>
              <option value="">كل الأسباب</option>
              {REVIEW_STATUSES.map((s) => <option key={s} value={s}>{STATUS[s].label}</option>)}
            </select>
          </label>
          {status && HELP[status] && <p className="muted">{HELP[status]}</p>}
          {msg && <Notice tone={msg.ok ? 'ok' : 'bad'}>{msg.text}</Notice>}
          {loading && <Loading />}
          {error && <ErrorBox error={error} onRetry={reload} />}
          {data && data.rows.length === 0 && <Empty>لا توجد منتجات تحتاج مراجعة 🎉</Empty>}
          {data && data.rows.length > 0 && (
            <div className="rv-card">
              <table className="table rv-table no-sort">
                <thead>
                  <tr><th aria-label="تفاصيل" /><th>المنتج</th><th>الباركود</th><th>السبب</th><th>طلب الشراء</th><th>التكلفة المحفوظة</th><th /></tr>
                </thead>
                <tbody>
                  {data.rows.map((r) => {
                    const run = data.latest[r.id]
                    const cands = Array.isArray(run?.details?.candidates) ? run.details.candidates : null
                    const prices = cands && cands[0] && 'price' in cands[0]
                    const isOpen = open === r.id
                    const st = STATUS[r.match_status] || { label: r.match_status, tone: 'muted' }
                    const toggle = () => cands && setOpen(isOpen ? null : r.id)
                    return [
                      <tr key={r.id} data-sku={r.sku} className={`${cands ? 'rv-row' : ''} ${isOpen ? 'open' : ''}`} onClick={toggle}>
                        <td className="rv-arrow">{cands ? (isOpen ? '▾' : '▸') : ''}</td>
                        <td className="rv-name">
                          <b>{r.product_name || '—'}</b>
                          <a className="mono" dir="ltr" href={`#/product/${encodeURIComponent(r.sku)}`} onClick={(e) => e.stopPropagation()}>{r.sku}</a>
                        </td>
                        <td className="mono" dir="ltr">{r.barcode || '—'}</td>
                        <td><span className={`rv-pill ${TONE[st.tone] || 'rv-mute'}`} title={r.review_reason || HELP[r.match_status] || ''}>{st.label}</span></td>
                        <td className="mono" dir="ltr">{r.cost_source_po || '—'}</td>
                        <td className="num">{money(r.final_cost)}</td>
                        <td className="rv-act" onClick={(e) => e.stopPropagation()}>
                          {prices && canPin
                            ? <button className="btn btn-sm rv-approve" onClick={toggle}>{isOpen ? 'إخفاء' : 'اعتمد'}</button>
                            : cands
                              ? <button className="btn btn-sm" onClick={toggle}>{isOpen ? 'إخفاء' : 'التفاصيل'}</button>
                              : <button className="btn btn-sm btn-ghost" onClick={() => go(`product/${encodeURIComponent(r.sku)}`)}>فتح</button>}
                        </td>
                      </tr>,
                      isOpen && (
                        <tr key={`${r.id}-d`} className="details-row rv-details">
                          <td />
                          <td colSpan={6}>
                            <p className="muted small rv-why">{r.review_reason || HELP[r.match_status] || ''} · آخر فحص {dateTime(r.last_checked_at)}</p>
                            {prices && canPin ? (
                              <div className="rv-cands">
                                {cands.map((c, i) => (
                                  <div key={i} className="rv-cand">
                                    <small className="muted"><span dir="ltr">{c.po}</span> · السطر #{c.line_id}</small>
                                    <b>{plain(c.price)} <small>{c.currency || 'ر.س'}</small></b>
                                    <span className="muted small">{c.uom || '—'}</span>
                                    <button className="btn btn-sm rv-approve" disabled={!!busy} onClick={() => approve(r, c)}>
                                      {busy === `${r.id}:${c.line_id}` ? '…' : 'اعتمد السعر ده'}
                                    </button>
                                  </div>
                                ))}
                              </div>
                            ) : <Candidates details={run.details} />}
                            <button className="btn btn-sm btn-ghost rv-open" onClick={() => go(`product/${encodeURIComponent(r.sku)}`)}>افتح المنتج</button>
                          </td>
                        </tr>
                      ),
                    ]
                  })}
                </tbody>
              </table>
            </div>
          )}
        </>
      )}
    </div>
  )
}

// every product whose cost is typed in by hand and pinned: since when, and how far Odoo's latest purchase order is from it
function Pinned({ profile }) {
  const d = useLoad(() => pinnedCosts(), [])
  const [msg, setMsg] = useState(null)
  const [busy, setBusy] = useState('')
  const old = (x) => x.pinned_at && Date.now() - Date.parse(x.pinned_at) > 60 * 864e5
  const far = (x) => x.diff_pct !== null && x.diff_pct !== undefined && Math.abs(Number(x.diff_pct)) >= 5
  async function unpin(x) {
    if (!window.confirm(`تلغي تثبيت تكلفة ${x.sku}؟ التكلفة هتتحدث من Odoo في المزامنة الجاية.`)) return
    setBusy(x.sku); setMsg(null)
    try { await unlockManualCost(x.sku); setMsg({ ok: true, text: `اتلغى تثبيت ${x.sku}` }); d.reload() } catch (e) { setMsg({ ok: false, text: errorText(e) }) } finally { setBusy('') }
  }
  if (d.error) return <ErrorBox error={d.error} onRetry={d.reload} />
  if (d.loading && !d.data) return <Loading />
  const rows = d.data
  return (
    <>
      <p className="muted">
        المنتجات دي تكلفتها مكتوبة يدوي ومثبتة، فالمزامنة مع Odoo مش بتغيّرها. «Odoo دلوقتي» هو سعر آخر طلب شراء في Odoo، بيتسجل كل ليلة من غير ما يغيّر حاجة.
        المعلّم بالأصفر: مثبت من أكتر من 60 يوم، أو Odoo مختلف عنه بـ 5% أو أكتر.
      </p>
      {msg && <Notice tone={msg.ok ? 'ok' : 'bad'}>{msg.text}</Notice>}
      {rows.length === 0 ? <Empty>مفيش منتجات تكلفتها مثبتة.</Empty> : (
        <div className="table-wrap">
          <table className="table pinned-table">
            <thead><tr><th>SKU</th><th>اسم المنتج</th><th>التكلفة المثبتة</th><th>مثبتة من</th><th>مين</th><th>ملاحظة</th><th>Odoo دلوقتي</th><th>الفرق</th><th></th></tr></thead>
            <tbody>
              {rows.map((x) => (
                <tr key={x.id} className={old(x) || far(x) ? 'row-warn' : ''}>
                  <td className="mono" dir="ltr"><a href={`#/product/${encodeURIComponent(x.sku)}`}>{x.sku}</a></td>
                  <td className="name-cell">{x.product_name || '—'}</td>
                  <td className="num strong">{money(x.unit_price)}</td>
                  <td className={old(x) ? 'warn-text' : ''}>{dateTime(x.pinned_at)}</td>
                  <td>{x.pinned_by || '—'}</td>
                  <td className="small">{x.note || '—'}</td>
                  <td className="num">{x.odoo_price ? money(x.odoo_price) : '—'}{x.odoo_po && <div className="muted small" dir="ltr">{x.odoo_po}</div>}</td>
                  <td className={`num ${far(x) ? 'warn-text strong' : ''}`}>{x.diff_pct === null || x.diff_pct === undefined ? '—' : `${Number(x.diff_pct) > 0 ? '+' : ''}${Number(x.diff_pct)}%`}</td>
                  <td className="row-gap">
                    <button className="btn btn-sm btn-ghost" onClick={() => go(`product/${encodeURIComponent(x.sku)}`)}>فتح</button>
                    {can(profile, 'manual_cost') && <button className="btn btn-sm" disabled={busy === x.sku} onClick={() => unpin(x)}>ألغِ التثبيت</button>}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </>
  )
}

