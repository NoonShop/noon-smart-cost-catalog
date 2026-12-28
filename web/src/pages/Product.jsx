import { useEffect, useState } from 'react'
import {
  getProduct, costHistory, lastRunResults, productSummary, productNoonPrices, productNoonProblems,
  setQuantity, setDiscount, setNoonPrice, updateProductDetails, setManualCost, unlockManualCost, unpinQuantity, productBarcodeSiblings,
} from '@api'
import { money, plain, dateTime, discountText, CHANGE_TYPE, PRICE_SOURCE, DISCOUNT_TYPE } from '../lib/format.js'
import { useLoad, Loading, ErrorBox, Notice, Empty, can } from '../ui.jsx'
import Candidates from './Candidates.jsx'
import ProductTop from './ProductTop.jsx'
import ProductTasks from './ProductTasks.jsx'
import NoonPanel, { NoonHistoryTab } from './NoonPanel.jsx'
import { ProblemList } from './NoonProblems.jsx'
import ProductTabs from './ProductTabs.jsx'
import PricingPanel from './PricingPanel.jsx'
import MovementPanel from './MovementPanel.jsx'
import ProductJump from './ProductJump.jsx'
import './Product.css'
import { useKept } from '../lib/kept.js'

export default function Product({ sku, profile }) {
  const { data, error, loading, reload } = useLoad(async () => {
    const p = await getProduct(sku)
    if (!p) return { p: null }
    const [history, runs] = await Promise.all([costHistory(p.id), lastRunResults([p.id])])
    return { p, history, lastRun: runs[0] || null }
  }, [sku])
  // one field is edited at a time; the pencil opens it, save/cancel closes it
  const [editing, setEditing] = useState(null)
  const [flash, setFlash] = useState('')
  const [tab, setTab] = useKept('Product.tab', 'overview')
  const [logView, setLogView] = useKept('Product.logView', 'cost')
  useEffect(() => {   // other parts of the page open a tab: the header's «ابعت لمهمة», the decision bar's «جرّب»
    const on = (e) => setTab(e.detail)
    window.addEventListener('product-tab', on)
    return () => window.removeEventListener('product-tab', on)
  }, [])
  const [noonV, setNoonV] = useState(0)
  const summary = useLoad(() => (data?.p
    ? Promise.all([productSummary(data.p.sku), productNoonPrices(data.p.sku).catch(() => null), productNoonProblems(data.p.sku).catch(() => null)])
      .then(([sm, np, pr]) => (sm ? { ...sm, base_price: np?.base ?? null, promo: !!np?.promo, promo_kind: np?.kind ?? null, noon_problems: pr?.problems || [], saleable: pr?.saleable ?? null } : sm))
    : Promise.resolve(null)), [data?.p?.sku, data?.p?.final_cost, data?.p?.noon_price, data?.p?.quantity, noonV])   // bumped after "update from Noon" → Noon / movement / price panels reload
  useEffect(() => { setEditing(null); setFlash(''); setTab('overview'); setLogView('cost') }, [sku])   // another product opens on its overview

  const jump = <ProductJump current={sku} />
  if (loading && !data) return <>{jump}<Loading /></>
  if (error) return <>{jump}<ErrorBox error={error} onRetry={reload} /></>
  if (!data.p) return <>{jump}<Empty>المنتج <b dir="ltr">{sku}</b> غير موجود.</Empty></>
  const { p, history, lastRun } = data
  const manualNote = p.cost_locked ? history.find((h) => h.change_type === 'manual_cost')?.note : null

  // props shared by every editable row; the pencil shows only with the matching permission
  const PERM = {
    product_name: 'edit_details', partner_sku: 'edit_details', barcode: 'edit_details', category: 'edit_details',
    noon_url: 'edit_details', noon_price: 'noon_price', manual_cost: 'manual_cost',
    quantity: 'edit_quantity_discount', discount: 'edit_quantity_discount',
  }
  const ed = (key) => ({
    editable: can(profile, PERM[key]), editing: editing === key,
    onEdit: () => { setEditing(key); setFlash('') },
    onCancel: () => setEditing(null),
    onDone: (msg) => { setEditing(null); setFlash(msg); reload() },
  })
  const details = (field) => (value) => updateProductDetails(p.sku, { ...detailsOf(p), [field]: value })

  return (
    <>
      {jump}
      <ProductTop p={p} profile={profile} summary={summary} onSynced={reload} onNoonSynced={() => { setNoonV((v) => v + 1); reload() }} />

      {p.cost_locked && <PinNotice p={p} lastRun={lastRun} />}
      {p.review_reason && p.match_status !== 'matched_outside_team' && <Notice tone="warn">{p.review_reason}</Notice>}
      {flash && <Notice>{flash}</Notice>}

      <ProductTabs tab={tab} setTab={setTab} p={p} summary={summary.data} historyCount={history.length} />

      {tab === 'overview' && (
        <div className="tab-pane">
          <div className="overview-top">
          <section className="card details-card">
              <h2>بيانات المنتج</h2>
              <dl className="kv">
                <dt>SKU</dt><dd className="mono" dir="ltr">{p.sku}</dd>
                <TextRow label="اسم المنتج" value={p.product_name} save={details('product_name')} msg="تم حفظ اسم المنتج" {...ed('product_name')} />
                <TextRow label="Partner SKU" value={p.partner_sku} save={details('partner_sku')} ltr msg="تم حفظ الـ Partner SKU" {...ed('partner_sku')} />
                <TextRow label="الباركود" value={p.barcode} save={details('barcode')} ltr inputMode="numeric" msg="تم حفظ الباركود"
                  hint={!p.cost_locked ? 'تغيير الباركود: التكلفة الحالية هتفضل، والمنتج هيتعلّم للمراجعة لحد المزامنة الجاية.' : null} {...ed('barcode')} />
                <TextRow label="التصنيف" value={p.category} save={details('category')} msg="تم حفظ التصنيف" {...ed('category')} />
                <TextRow label="رابط Noon" value={p.noon_url} save={details('noon_url')} ltr type="url" placeholder="https://" msg="تم حفظ رابط Noon"
                  display={p.noon_url ? <a href={p.noon_url} target="_blank" rel="noreferrer">فتح الصفحة ↗</a> : '—'} {...ed('noon_url')} />
                <EditRow label="سعر Noon الحالي" {...ed('noon_price')}
                  display={<>{money(p.noon_price)} <small className="muted">{p.noon_price_source ? `(${PRICE_SOURCE[p.noon_price_source]})` : ''}</small>
                    {p.noon_price_checked_at && p.noon_price_basis === 'live' && (
                      <div className="muted small">السعر النهائي من نون — اتقرا {dateTime(p.noon_price_checked_at)}</div>)}</>}>
                  <InlineForm submit={(v) => setNoonPrice(p.sku, Number(v.price))} msg="تم تحديث سعر Noon" initial={{ price: p.noon_price ?? '' }} {...ed('noon_price')}
                    note="تعديل سعر Noon لا يغيّر التكلفة ولا سجلها.">
                    {(v, set) => <NumberField label="سعر البيع على Noon (ر.س)" value={v.price} onChange={(x) => set({ price: x })} step="0.01" required />}
                  </InlineForm>
                </EditRow>
              </dl>
            </section>
          <section className="card cost-card">
            <div className="card-head">
              <h2>التكلفة <small className="muted">{p.cost_locked ? 'يدوية مثبتة' : 'من آخر طلب شراء لفريق نون في Odoo'}</small></h2>
              <div className="cost-total"><span className="cost-final">{money(p.final_cost)}</span></div>
            </div>
            <div className="cost-cols">
              <div>
                <h3 className="pp-sub">تعديل التكلفة</h3>
          <dl className="kv">
                <EditRow label={p.cost_locked ? 'سعر الوحدة (يدوي — مثبت)' : 'سعر الوحدة من Odoo'} {...ed('manual_cost')} pen="تكلفة يدوية"
                  display={<>{money(p.unit_price)}{p.uom_name ? <small className="muted"> / {p.uom_name}</small> : null}</>}>
                  <ManualCostForm p={p} {...ed('manual_cost')} />
                </EditRow>
                <EditRow label="عدد القطع" display={<QtyDisplay p={p} canEdit={can(profile, PERM.quantity)} onDone={ed('quantity').onDone} />} {...ed('quantity')}>
                  <InlineForm submit={(v) => setQuantity(p.sku, parseInt(v.qty, 10))} msg="تم حفظ عدد القطع وتثبيته — مش هيتغير لوحده"
                    initial={{ qty: String(p.quantity) }} {...ed('quantity')}>
                    {(v, set) => (
                      <>
                        <NumberField label="عدد القطع داخل الـ SKU" value={v.qty} onChange={(x) => set({ qty: x })} step="1" min="1" required />
                        <CostPreview unit={p.unit_price} qty={v.qty} dValue={p.discount_value} dType={p.discount_type} />
                      </>
                    )}
                  </InlineForm>
                </EditRow>
                <dt>إجمالي قبل الخصم</dt><dd>{money(p.gross_cost)}</dd>
                <EditRow label="الخصم" {...ed('discount')}
                  display={<>{discountText(p)} {p.discount_type ? <small className="muted">({DISCOUNT_TYPE[p.discount_type]})</small> : null}</>}>
                  <DiscountForm p={p} {...ed('discount')} />
                </EditRow>
              </dl>
              </div>
              <div className="cost-src" id="cost-source">
                <h3 className="pp-sub">مصدر التكلفة</h3>
          {p.cost_locked ? (
                <dl className="kv">
                  <dt>المصدر</dt><dd><b>تكلفة يدوية مثبتة</b></dd>
                  {manualNote && <><dt>ملاحظة</dt><dd>{manualNote}</dd></>}
                  <dt>آخر تحديث</dt><dd>{dateTime(p.cost_updated_at)}</dd>
                  <dt>منتج Odoo</dt><dd>{p.odoo_product_ref || '—'}</dd>
                </dl>
              ) : p.cost_source_po ? (
                <>
                {p.match_status === 'matched_outside_team' && (
                  <div className="outside-note">
                    <Notice tone="info"><b>ملحوظة:</b> {p.review_reason || 'مفيش طلب شراء من فريق Noon — التكلفة من آخر طلب شراء من خارج الفريق بكمية كبيرة.'}</Notice>
                  </div>
                )}
                <dl className="kv">
                  {p.match_status === 'matched' && p.review_reason && <><dt>طريقة الحساب</dt><dd>{p.review_reason}</dd></>}
                  <dt>آخر طلب شراء</dt><dd className="mono" dir="ltr">{p.cost_source_po}</dd>
                  <dt>المورد</dt><dd className="vendor-name">{p.cost_vendor_name || '—'}</dd>
                  <dt>المشترين</dt><dd>{p.cost_buyer_name || '—'}{p.match_status === 'matched_outside_team' ? <small className="muted"> (من خارج الفريق)</small> : null}</dd>
                  {p.cost_po_qty != null && <><dt>الكمية في الحساب</dt><dd>{plain(p.cost_po_qty)}{p.uom_name ? <small className="muted"> {p.uom_name}</small> : null}</dd></>}
                  <dt>تاريخ التأكيد</dt><dd>{dateTime(p.cost_order_date)}</dd>
                  <dt>منتج Odoo</dt><dd>{p.odoo_product_ref || '—'} {p.odoo_product_id ? <small className="muted">#{p.odoo_product_id}</small> : null}</dd>
                  <dt>آخر تحديث</dt><dd>{dateTime(p.cost_updated_at)}</dd>
                </dl>
                </>
              ) : <Empty>لم يتم العثور على تكلفة لهذا المنتج بعد.</Empty>}
              <div className="muted small">آخر فحص: {dateTime(p.last_checked_at)}</div>
              </div>
            </div>
            {lastRun?.details?.candidates && (
              <details className="breakdown-wrap"><summary><span className="bd-arrow" aria-hidden="true">◂</span><span className="bd-title">تفاصيل آخر فحص في Odoo</span></summary><Candidates details={lastRun.details} /></details>
            )}

          </section>

          </div>

          <PricingPanel key={`price-${p.sku}-${p.final_cost}-${p.quantity}-${p.noon_price}-${noonV}`} sku={p.sku} profile={profile} quantity={p.quantity} />
        </div>
      )}

      {tab === 'noon' && (
        <div className="tab-pane">
          <section className="card np-card" id="noon-problems">
            <h2>مشاكل نون على المنتج {summary.data?.noon_problems?.length ? <span className="muted small">({summary.data.noon_problems.length}) — اضغط على أي مشكلة تشوف سببها والمقترح</span> : null}</h2>
            {summary.data ? <ProblemList problems={summary.data.noon_problems} /> : <span className="muted small">…</span>}
            {summary.data?.saleable !== null && summary.data?.saleable !== undefined && <p className="muted small">القابل للبيع في مستودعات نون: <b>{summary.data.saleable}</b> قطعة</p>}
          </section>
          <NoonPanel key={`noon-${p.sku}-${noonV}`} sku={p.sku} productName={p.product_name} withHistory={false}
            finalPrice={p.noon_price_basis === 'live' || p.noon_price_basis === 'final' ? p.noon_price : null} basePrice={summary.data?.base_price ?? null} />
        </div>
      )}

      {tab === 'movement' && (
        <div className="tab-pane"><MovementPanel key={`move-${p.sku}-${noonV}`} sku={p.sku} /></div>
      )}

      {tab === 'tasks' && (
        <div className="tab-pane" id="product-tasks"><ProductTasks key={`tasks-${p.sku}`} sku={p.sku} product={p} profile={profile} /></div>
      )}

      {tab === 'log' && (
        <div className="tab-pane">
          <div className="seg-switch" role="tablist" aria-label="السجل">
            <button type="button" role="tab" aria-selected={logView === 'cost'} className={logView === 'cost' ? 'on' : ''} onClick={() => setLogView('cost')}>تغييرات التكلفة <span>{history.length}</span></button>
            <button type="button" role="tab" aria-selected={logView === 'noon'} className={logView === 'noon' ? 'on' : ''} onClick={() => setLogView('noon')}>تغييرات نون</button>
          </div>
          {logView === 'noon' ? <NoonHistoryTab key={`nh-${p.sku}-${noonV}`} sku={p.sku} productName={p.product_name} /> : (
      <section className="card">
            <h2>سجل تغييرات التكلفة</h2>
            {history.length === 0 ? <Empty>لا توجد تغييرات مسجلة بعد.</Empty> : (
              <div className="table-wrap">
                <table className="table table-compact">
                  <thead>
                    <tr>
                      <th>التاريخ</th><th>نوع التغيير</th><th>سعر الوحدة (قبل ← بعد)</th><th>عدد القطع</th><th>الخصم</th>
                      <th>التكلفة النهائية (قبل ← بعد)</th><th>طلب الشراء</th><th>المورد</th><th>المشتري</th><th>تاريخ الطلب</th><th>الوحدة</th><th>ملاحظة</th>
                    </tr>
                  </thead>
                  <tbody>
                    {history.map((h) => (
                      <tr key={h.id}>
                        <td>{dateTime(h.created_at)}</td>
                        <td>{CHANGE_TYPE[h.change_type]}</td>
                        <td>{plain(h.previous_unit_price)} ← <b>{plain(h.new_unit_price)}</b></td>
                        <td>{h.previous_quantity !== h.quantity && h.previous_quantity ? `${h.previous_quantity} ← ` : ''}<b>{h.quantity}</b></td>
                        <td>{discountText(h)}</td>
                        <td>{plain(h.previous_final_cost)} ← <b>{plain(h.new_final_cost)}</b></td>
                        <td className="mono" dir="ltr">{h.source_po || '—'}</td>
                        <td>{h.vendor_name || '—'}</td>
                        <td>{h.buyer_name || '—'}</td>
                        <td>{dateTime(h.order_date)}</td>
                        <td>{h.uom_name || '—'}</td>
                        <td className="reason">{h.note || ''}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </section>
          )}
        </div>
      )}

    </>
  )
}

const detailsOf = (p) => ({
  product_name: p.product_name || '', partner_sku: p.partner_sku || '', barcode: p.barcode || '',
  category: p.category || '', noon_url: p.noon_url || '',
})

function finalCost(unit, qty, dValue, dType) {
  if (unit === null || unit === undefined || unit === '' || qty === '' || qty === null) return null
  const gross = Number(unit) * Number(qty)
  if (!dType || dValue === '' || dValue === null || dValue === undefined) return gross
  return dType === 'percent' ? gross * (1 - Number(dValue) / 100) : gross - Number(dValue)
}

function CostPreview({ unit, qty, dValue, dType, tooBig = 'الخصم أكبر من إجمالي التكلفة — مش هيتحفظ' }) {
  const v = finalCost(unit, qty, dValue, dType)
  if (v === null || Number.isNaN(v)) return null
  return v < 0
    ? <div className="small warn-text">{tooBig}</div>
    : <div className="muted small">التكلفة النهائية المتوقعة: <b>{money(v)}</b></div>
}

/** Pencil button shown next to a value (editors and admins only). */
function Pencil({ label, onClick }) {
  return (
    <button type="button" className="edit-pen" onClick={onClick} aria-label={`تعديل ${label}`} title={`تعديل ${label}`}>
      <svg viewBox="0 0 24 24" width="15" height="15" aria-hidden="true">
        <path fill="currentColor" d="M3 17.25V21h3.75L17.81 9.94l-3.75-3.75L3 17.25zm17.71-10.21a1 1 0 0 0 0-1.41l-2.34-2.34a1 1 0 0 0-1.41 0l-1.83 1.83 3.75 3.75 1.830-1.83z" />
      </svg>
    </button>
  )
}

/** One label/value row of a card. Shows the value with a pencil; while editing, shows the form instead. */
function EditRow({ label, display, editable, editing, onEdit, pen, children }) {
  return (
    <>
      <dt>{label}</dt>
      <dd className={editing ? 'kv-editing' : 'kv-value'}>
        {editing ? children : (
          <span className="kv-line">
            <span className="kv-text">{display}</span>
            {editable && <Pencil label={pen || label} onClick={onEdit} />}
          </span>
        )}
      </dd>
    </>
  )
}

/** Small form with Save / Cancel; keeps its own error. `children(values, set)` renders the fields. */
function InlineForm({ initial, submit, msg, onDone, onCancel, note, extra, children }) {
  const [v, setV] = useState(initial)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState(null)
  const set = (patch) => setV((old) => ({ ...old, ...patch }))
  return (
    <form className="inline-edit" onSubmit={async (e) => {
      e.preventDefault(); setBusy(true); setError(null)
      try { await submit(v); onDone(typeof msg === 'function' ? msg(v) : msg) } catch (err) { setError(err); setBusy(false) }
    }} onKeyDown={(e) => { if (e.key === 'Escape') onCancel() }}>
      {children(v, set)}
      {note && <div className="muted small">{note}</div>}
      <ErrorBox error={error} />
      <div className="row-gap">
        <button className="btn btn-primary btn-sm" disabled={busy}>{busy ? 'جاري الحفظ…' : 'حفظ'}</button>
        <button type="button" className="btn btn-sm" onClick={onCancel} disabled={busy}>إلغاء</button>
        {extra}
      </div>
    </form>
  )
}

function NumberField({ label, value, onChange, ...props }) {
  return (
    <label className="field">{label}
      <input type="number" min="0" value={value} onChange={(e) => onChange(e.target.value)} autoFocus {...props} />
    </label>
  )
}

function TextRow({ label, value, save, msg, ltr, hint, display, type = 'text', inputMode, placeholder, ...row }) {
  return (
    <EditRow label={label} display={display ?? (value ? <span dir={ltr ? 'ltr' : undefined} className={ltr ? 'mono' : undefined}>{value}</span> : '—')} {...row}>
      <InlineForm initial={{ x: value || '' }} submit={(v) => save(v.x.trim())} msg={msg} {...row}>
        {(v, set) => (
          <>
            <label className="field">{label}
              <input value={v.x} onChange={(e) => set({ x: e.target.value })} type={type} inputMode={inputMode}
                placeholder={placeholder} dir={ltr ? 'ltr' : undefined} autoFocus />
            </label>
            {hint && v.x.trim() !== (value || '') && <div className="small warn-text">{hint}</div>}
            {!v.x.trim() && value && <div className="muted small">الخانة فاضية = هتتمسح القيمة.</div>}
          </>
        )}
      </InlineForm>
    </EditRow>
  )
}

function DiscountForm({ p, ...row }) {
  const sib = useLoad(() => productBarcodeSiblings(p.sku), [p.sku])
  const others = sib.data || []
  const per = (v) => (v.type === 'fixed' && v.value !== '' ? Number(v.value) / Math.max(1, p.quantity) : null)
  return (
    <InlineForm initial={{ value: p.discount_value ?? '', type: p.discount_type || '' }} {...row}
      submit={(v) => {
        const none = !v.type || v.value === ''
        return setDiscount(p.sku, none ? null : Number(v.value), none ? null : v.type)
      }}
      msg={(v) => (!v.type || v.value === '' ? 'تم إلغاء الخصم' : 'تم حفظ الخصم وتسجيله في السجل')
        + (others.length ? ` — واتطبق على ${others.length} منتج تاني بنفس الباركود` : '')}>
      {(v, set) => (
        <>
          <div className="field-row">
            <NumberField label="قيمة الخصم" value={v.value} onChange={(x) => set({ value: x })} step="0.01" />
            <label className="field">النوع
              <select value={v.type} onChange={(e) => set({ type: e.target.value })}>
                <option value="">بدون خصم</option>
                <option value="percent">نسبة %</option>
                <option value="fixed">مبلغ ثابت (ر.س)</option>
              </select>
            </label>
          </div>
          <CostPreview unit={p.unit_price} qty={p.quantity} dValue={v.value} dType={v.type} />
          {others.length > 0 && (
            <div className="sib-note">
              الخصم ده هيتطبق كمان على المنتجات اللي ليها نفس الباركود{v.type === 'fixed' ? ' (المبلغ بيتحسب على عدد قطع كل واحد)' : ''}:
              <ul>{others.map((x) => (
                <li key={x.sku}><span dir="ltr">{x.sku}</span> · {x.quantity} قطعة
                  {v.type === 'fixed' && per(v) !== null && <> ← خصم {plain(per(v) * x.quantity)} ر.س</>}
                  {(!v.type || v.value === '') && x.discount_type && <> ← هيتشال خصمه</>}</li>
              ))}</ul>
            </div>
          )}
        </>
      )}
    </InlineForm>
  )
}

function ManualCostForm({ p, ...row }) {
  const sib = useLoad(() => productBarcodeSiblings(p.sku), [p.sku])
  const others = sib.data || []
  const [unlocking, setUnlocking] = useState(false)
  const [error, setError] = useState(null)
  const unlock = async () => {
    setUnlocking(true); setError(null)
    try { await unlockManualCost(p.sku); row.onDone('تم إلغاء التثبيت — التكلفة هتتحدث من Odoo في المزامنة الجاية'
      + (others.some((x) => x.cost_locked) ? ' (واتلغى كمان على اللي ليهم نفس الباركود)' : '')) } catch (e) { setError(e); setUnlocking(false) }
  }
  return (
    <InlineForm initial={{ cost: p.cost_locked && p.unit_price !== null ? String(Number(p.unit_price)) : '', note: '' }} {...row}
      submit={(v) => setManualCost(p.sku, Number(v.cost), v.note.trim())} msg={'تم حفظ التكلفة اليدوية وتثبيتها' + (others.length ? ` — واتثبتت على ${others.length} منتج تاني بنفس الباركود` : '')}
      note={p.cost_locked ? 'التكلفة دي يدوية ومثبتة — المزامنة مع Odoo مش هتغيرها لحد ما تلغي التثبيت.'
        : 'التكلفة اليدوية بتتثبت ومش هتتغير مع أي مزامنة من Odoo لحد ما تلغي التثبيت.'}
      extra={p.cost_locked && (
        <button type="button" className="btn btn-sm" disabled={unlocking} onClick={unlock}>إلغاء التثبيت والرجوع لـ Odoo</button>
      )}>
      {(v, set) => (
        <>
          <div className="field-row">
            <NumberField label="تكلفة الوحدة (ر.س)" value={v.cost} onChange={(x) => set({ cost: x })} step="0.0001" required />
            <label className="field">ملاحظة (اختياري)
              <input value={v.note} onChange={(e) => set({ note: e.target.value })} placeholder="مثلًا: سعر المورد الجديد" />
            </label>
          </div>
          <CostPreview unit={v.cost} qty={p.quantity} dValue={p.discount_value} dType={p.discount_type}
            tooBig="الخصم الثابت أكبر من التكلفة — عدّل الخصم الأول" />
          {others.length > 0 && (
            <div className="sib-note">
              تكلفة الوحدة دي هتتثبت كمان على المنتجات اللي ليها نفس الباركود (كل واحد بعدد قطعه وخصمه):
              <ul>{others.map((x) => (
                <li key={x.sku}><span dir="ltr">{x.sku}</span> · {x.quantity} قطعة
                  {v.cost !== '' && <> ← {plain(Number(v.cost) * x.quantity)} ر.س قبل الخصم</>}</li>
              ))}</ul>
            </div>
          )}
          <ErrorBox error={error} />
        </>
      )}
    </InlineForm>
  )
}

// a pinned cost is easy to forget: say since when, and what Odoo's latest purchase order says now
// pieces: where the number came from; a pinned one can be handed back to the name
function QtyDisplay({ p, canEdit, onDone }) {
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState(null)
  async function unpin() {
    setBusy(true); setError(null)
    try { const r = await unpinQuantity(p.sku); onDone(`اتلغى التثبيت — عدد القطع دلوقتي ${r.quantity} حسب اسم المنتج`) } catch (e) { setError(e); setBusy(false) }
  }
  return (
    <>
      {p.quantity}
      {p.quantity_source === 'manual' && <span className="tag tag-pin qty-tag" title="اتكتب يدوي، ومش بيتغير لوحده">📌 مثبت</span>}
      {p.quantity_source === 'name' && <span className="tag tag-qty qty-tag" title={p.quantity_note || ''}>من الاسم</span>}
      {p.quantity_source === 'name' && p.quantity_note && <small className="muted qty-note"> {p.quantity_note.replace('من اسم نون: ', '')}</small>}
      {p.quantity_source === 'manual' && canEdit && (
        <button type="button" className="btn-link small" disabled={busy} onClick={unpin}>{busy ? '…' : 'ألغِ التثبيت'}</button>
      )}
      {error && <ErrorBox error={error} />}
    </>
  )
}

function PinNotice({ p, lastRun }) {
  const odoo = lastRun?.result === 'skipped_locked' ? Number(lastRun.details?.odoo_unit_price) : null
  const mine = Number(p.unit_price)
  const diff = odoo && mine ? Math.round(((odoo - mine) / mine) * 1000) / 10 : null
  const days = p.cost_updated_at ? Math.floor((Date.now() - Date.parse(p.cost_updated_at)) / 864e5) : null
  return (
    <div className={`alert ${diff !== null && Math.abs(diff) >= 5 ? 'alert-warn' : 'alert-muted'} pin-notice`} role="status">
      <b>📌 التكلفة دي مثبتة يدوي</b>
      {days !== null && <span>من {days === 0 ? 'النهارده' : `${days} يوم`}</span>}
      <span>— المزامنة مع Odoo مش بتغيّرها.</span>
      {odoo ? (
        <span>آخر طلب شراء في Odoo{lastRun.details?.odoo_po ? ` (${lastRun.details.odoo_po})` : ''}: <b>{odoo}</b>
          {diff !== null && diff !== 0 && <> — {diff > 0 ? 'أغلى' : 'أرخص'} من المثبتة بـ {Math.abs(diff)}%</>}{diff === 0 && ' — نفس المثبتة'}</span>
      ) : null}
      <a href="#cost-source" className="btn-link small">ألغِ التثبيت من «مصدر التكلفة»</a>
    </div>
  )
}


