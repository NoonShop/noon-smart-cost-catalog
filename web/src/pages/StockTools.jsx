import { useMemo, useState } from 'react'
import { isLosing } from '../lib/pricing.js'
import { liquidationList, newProductsFollowup, expiryList, addProductExpiry, deleteProductExpiry } from '@api'
import { useLoad, Loading, ErrorBox, Empty, Stat, can, canEdit } from '../ui.jsx'
import { plain, count, money, day, errorText } from '../lib/format.js'
import { n, t, d } from '../lib/exporter.js'
import { readTable } from '../lib/importer.js'
import { ExportButtons, useExport, rowLink, ltr, sum, usePicker, PickCell, PickAll } from './toolkit.jsx'
import { useSendToTeam } from './SendToTeam.jsx'
import { useKept } from '../lib/kept.js'
import { useBarcodeSkus, matches } from '../lib/codeSearch.js'

const pctTxt = (v) => (v === null || v === undefined ? '—' : ltr(`${Number(v).toFixed(1)}%`))

// ================================================================ قايمة التصفية
const LIQ_FILTERS = [['all', 'الكل'], ['discount', 'خصم'], ['pull', 'بيخسر'], ['ads', 'إعلان'], ['fix', 'مش Live'], ['cost', 'من غير تكلفة']]
export function Liquidation({ profile }) {
  const list = useLoad(() => liquidationList(), [])
  const [f, setF] = useState('all')
  const [q, setQ] = useKept('Liquidation.q', '')
  const ex = useExport()
  const picker = usePicker()
  const canSend = can(profile, 'team_send')
  const codes = useBarcodeSkus(q)
  const rows = useMemo(() => {
    const s = q.trim().toLowerCase()
    return (list.data || []).filter((x) => (f === 'all' || x.action_code === f) && matches(s, codes, x.sku, x.product_name))
  }, [list.data, f, q, codes])
  const all = list.data || []
  const team = useSendToTeam()
  function send() {
    const chosen = all.filter((x) => picker.picked.has(x.product_id))
    team.open(chosen.map((x) => ({
      product_id: x.product_id, sku: x.sku,
      reason: `${x.action} — مخزون محبوس ${money(Math.round(x.locked_value || 0))}`,
      target: x.action_code === 'discount' ? { price: String(x.clearance_price) } : x.action_code === 'pull' ? { qty: String(x.stock) } : {},
      section: { fix: 'rejection', cost: 'cost', ads: 'ads' }[x.action_code] || 'liquidation',
    })), 'liquidation')
  }
  function exportAs(format) {
    ex.run(format, {
      fileName: 'noon-liquidation', title: 'قايمة التصفية', rows,
      filters: [['الفلتر', LIQ_FILTERS.find(([k]) => k === f)[1]], ['بحث', q || '—'], ['عدد المنتجات', rows.length]],
      columns: [['SKU', (x) => t(x.sku)], ['المنتج', (x) => t(x.product_name)], ['الركود', (x) => t(x.stag_label)], ['Live', (x) => t(x.live === false ? 'لأ' : 'أيوه')],
        ['مخزون نون', (x) => n(x.stock)], ['التكلفة', (x) => n(x.final_cost)], ['المخزون المحبوس', (x) => n(x.locked_value)], ['مبيعات 30 يوم', (x) => n(x.units_30)],
        ['آخر بيع من (يوم)', (x) => n(x.days_no_sale)], ['السعر الحالي', (x) => n(x.current_price)], ['الربح % دلوقتي', (x) => n(x.margin_now)],
        ['سعر التعادل', (x) => n(x.breakeven)], ['سعر التصفية (5%)', (x) => n(x.clearance_price)], ['الإجراء', (x) => t(x.action)]],
    })
  }
  if (list.error) return <ErrorBox error={list.error} onRetry={list.reload} />
  if (list.loading && !list.data) return <Loading />
  return (
    <>
      {team.element}
      <p className="muted small">المنتجات اللي عندها ركود عالي أو متوسط وعليها مخزون في نون، مترتبة بقيمة المخزون المحبوس فيها (بالتكلفة).
        «سعر التعادل» = أقل سعر مابيخسرش بعد كل رسوم نون، و«سعر التصفية» = أقل سعر بمكسب 5%، الاتنين بنفس حاسبة التسعير.</p>
      <div className="stats">
        <Stat label="منتج للتصفية" value={count(all.length)} tone="warn" onClick={() => setF('all')} />
        <Stat label="مخزون محبوس (بالتكلفة)" value={money(Math.round(sum(all, (x) => x.locked_value)))} />
        <Stat label="محتاج خصم" value={count(all.filter((x) => x.action_code === 'discount').length)} onClick={() => setF('discount')} />
        <Stat label="بيخسر بالسعر الحالي" value={count(all.filter((x) => x.action_code === 'pull').length)} tone="bad" onClick={() => setF('pull')} />
        <Stat label="مش Live" value={count(all.filter((x) => x.action_code === 'fix').length)} onClick={() => setF('fix')} />
      </div>
      <div className="toolbar">
        <input className="search" type="search" placeholder="ابحث بالـ SKU أو الباركود أو الاسم…" value={q} onChange={(e) => setQ(e.target.value)} aria-label="بحث" />
        <ExportButtons onExport={exportAs} busy={ex.busy} disabled={!rows.length} />
        {canSend && <button type="button" className="btn btn-primary" disabled={!picker.picked.size} onClick={send}>ابعت لمهام الفريق{picker.picked.size ? ` (${picker.picked.size})` : ''}</button>}
      </div>
      <div className="chips">{LIQ_FILTERS.map(([k, l]) => <button key={k} type="button" className={f === k ? 'chip active' : 'chip'} onClick={() => setF(k)}>{l}</button>)}</div>
      <ErrorBox error={ex.error} />
      {rows.length === 0 ? <Empty>مفيش منتجات هنا.</Empty> : (
        <div className="table-wrap">
          <table className="table table-click">
            <thead><tr>
              {canSend && <PickAll ids={rows.map((x) => x.product_id)} picker={picker} />}
              <th>SKU</th><th>المنتج</th><th>مخزون نون</th><th>المحبوس</th><th>آخر بيع</th><th>السعر دلوقتي</th><th>الربح دلوقتي</th>
              <th>سعر التعادل</th><th>سعر التصفية</th><th>الإجراء المقترح</th>
            </tr></thead>
            <tbody>
              {rows.map((x) => (
                <tr key={x.product_id} {...rowLink(x.sku)} className={picker.picked.has(x.product_id) ? 'row-picked' : ''}>
                  {canSend && <PickCell id={x.product_id} picker={picker} label={`علّم ${x.sku}`} />}
                  <td className="mono" dir="ltr">{x.sku}</td>
                  <td className="name-cell">{x.product_name || '—'}<div><span className={`badge ${x.stag_status === 'high' ? 'badge-bad' : 'badge-warn'}`}>{x.stag_label}</span>
                    {x.live === false && <span className="badge badge-bad">مش Live</span>}</div></td>
                  <td className="num">{count(x.stock)}</td>
                  <td className="num strong">{x.locked_value === null ? <span className="muted small">بدون تكلفة</span> : plain(x.locked_value)}</td>
                  <td className="num">{x.days_no_sale === null ? '—' : `${x.days_no_sale} يوم`}</td>
                  <td className="num">{plain(x.current_price)}</td>
                  <td className={`num ${isLosing(x.margin_now) ? 'bad-text' : ''}`}>{pctTxt(x.margin_now)}</td>
                  <td className="num">{plain(x.breakeven)}</td>
                  <td className="num ok-text">{plain(x.clearance_price)}</td>
                  <td className={`small action-${x.action_code}`}>{x.action}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </>
  )
}

// ================================================================ المنتجات الجديدة اللي ماباعتش
const REASONS = [['all', 'الكل'], ['not_live', 'مش Live'], ['buy_box', 'الـ Buy Box'], ['price', 'السعر عالي'], ['no_visits', 'مفيش زيارات'], ['no_conversion', 'زيارات من غير بيع']]
export function NewProducts({ profile }) {
  const [days, setDays] = useKept('NewProducts.days', 14)
  const list = useLoad(() => newProductsFollowup(days), [days])
  const [f, setF] = useState('all')
  const ex = useExport()
  const picker = usePicker()
  const canSend = can(profile, 'team_send')
  const all = list.data || []
  const rows = all.filter((x) => f === 'all' || x.reason_code === f)
  const team = useSendToTeam()
  function send() {
    const chosen = all.filter((x) => picker.picked.has(x.product_id))
    team.open(chosen.map((x) => ({
      product_id: x.product_id, sku: x.sku, reason: x.reason,
      target: x.reason_code === 'price' && x.display_price ? { price: String(x.display_price) } : {},
      section: { not_live: 'rejection', buy_box: 'buybox', price: 'price', no_visits: 'ads', no_conversion: 'conversion' }[x.reason_code],
    })), `new_${chosen[0]?.reason_code || 'not_live'}`)
  }
  function exportAs(format) {
    ex.run(format, { fileName: 'noon-new-not-selling', title: 'منتجات جديدة ماباعتش', rows, filters: [['من غير بيع من', `${days} يوم`], ['السبب', REASONS.find(([k]) => k === f)[1]]],
      columns: [['SKU', (x) => t(x.sku)], ['المنتج', (x) => t(x.product_name)], ['أول تحويل لنون', (x) => d(x.first_in_day)], ['من (يوم)', (x) => n(x.days_since_in)],
        ['مخزون نون', (x) => n(x.stock)], ['Live', (x) => t(x.live === false ? 'لأ' : 'أيوه')], ['Buy Box %', (x) => n(x.buy_box_pct)], ['زيارات 30 يوم', (x) => n(x.visitors_30)],
        ['السعر', (x) => n(x.current_price)], ['السعر المقترح', (x) => n(x.display_price)], ['السبب المحتمل', (x) => t(x.reason)]] })
  }
  return (
    <>
      {team.element}
      <p className="muted small">منتجات اتحوّلت لمستودع نون وعليها مخزون، وعمرها ما باعت، وعدّى على أول تحويل ليها {days} يوم أو أكتر. السبب المحتمل بالترتيب:
        مش Live، ثم الـ Buy Box، ثم السعر، ثم الزيارات.</p>
      <div className="toolbar">
        <label className="dt">من غير بيع من
          <select value={days} onChange={(e) => setDays(Number(e.target.value))}>{[7, 14, 30, 60].map((v) => <option key={v} value={v}>{v} يوم</option>)}</select>
        </label>
        <ExportButtons onExport={exportAs} busy={ex.busy} disabled={!rows.length} />
        {canSend && <button type="button" className="btn btn-primary" disabled={!picker.picked.size} onClick={send}>ابعت لمهام الفريق{picker.picked.size ? ` (${picker.picked.size})` : ''}</button>}
      </div>
      <div className="chips">{REASONS.map(([k, l]) => <button key={k} type="button" className={f === k ? 'chip active' : 'chip'} onClick={() => setF(k)}>
        {l} <span className="chip-n">{k === 'all' ? all.length : all.filter((x) => x.reason_code === k).length}</span></button>)}</div>
      <ErrorBox error={ex.error} />
      {list.error && <ErrorBox error={list.error} onRetry={list.reload} />}
      {list.loading && !list.data ? <Loading /> : rows.length === 0 ? <Empty>مفيش منتجات جديدة واقفة.</Empty> : (
        <div className="table-wrap">
          <table className="table table-click">
            <thead><tr>{canSend && <PickAll ids={rows.map((x) => x.product_id)} picker={picker} />}
              <th>SKU</th><th>المنتج</th><th>اتحوّل من</th><th>مخزون نون</th><th>Buy Box</th><th>زيارات 30 يوم</th><th>السعر / المقترح</th><th>السبب المحتمل</th></tr></thead>
            <tbody>
              {rows.map((x) => (
                <tr key={x.product_id} {...rowLink(x.sku)} className={picker.picked.has(x.product_id) ? 'row-picked' : ''}>
                  {canSend && <PickCell id={x.product_id} picker={picker} label={`علّم ${x.sku}`} />}
                  <td className="mono" dir="ltr">{x.sku}</td>
                  <td className="name-cell">{x.product_name || '—'}</td>
                  <td className="num">{x.days_since_in} يوم<div className="small muted">{day(x.first_in_day)}</div></td>
                  <td className="num">{count(x.stock)}</td>
                  <td className="num">{x.buy_box_pct === null ? '—' : `${Math.round(x.buy_box_pct)}%`}</td>
                  <td className="num">{count(x.visitors_30)}</td>
                  <td className="num">{plain(x.current_price)}<div className="small muted">{x.display_price ? plain(x.display_price) : '—'}</div></td>
                  <td className="small">{x.reason}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </>
  )
}

// ================================================================ الصلاحية
const LOC = { noon: 'مستودع نون', showroom: 'صالة العرض', other: 'مكان تاني' }
const WINDOWS = [['30', '30 يوم'], ['90', '90 يوم'], ['180', '6 شهور'], ['3650', 'الكل']]
export function Expiry({ profile }) {
  const [win, setWin] = useState('90')
  const list = useLoad(() => expiryList(Number(win)), [win])
  const [form, setForm] = useState({ sku: '', expiry_date: '', qty: '', location: 'noon', note: '' })
  const [msg, setMsg] = useState(null)
  const [err, setErr] = useState(null)
  const [busy, setBusy] = useState(false)
  const ex = useExport()
  const editor = canEdit(profile)
  const rows = list.data || []
  async function add(rowsIn) {
    setBusy(true); setErr(null); setMsg(null)
    try {
      const r = await addProductExpiry(rowsIn)
      setMsg(`اتضاف ${r.added} صف.${r.missing.length ? ` مش لاقي في الكتالوج: ${r.missing.join('، ')}` : ''}`)
      setForm({ sku: '', expiry_date: '', qty: '', location: form.location, note: '' }); list.reload()
    } catch (e) { setErr(e) } finally { setBusy(false) }
  }
  async function fromFile(file) {
    if (!file) return
    setErr(null); setMsg(null)
    try {
      const tb = await readTable(file)
      const col = (re) => tb.headers.findIndex((h) => re.test(h))
      const cs = col(/sku|barcode|باركود|الكود/i); const cd = col(/expir|date|صلاحية|انتهاء|تاريخ/i); const cq = col(/qty|quantity|الكمية|كمية/i); const cl = col(/location|المكان|مكان/i)
      if (cs < 0 || cd < 0) throw new Error('الملف لازم يكون فيه عمود SKU (أو باركود) وعمود تاريخ الصلاحية')
      const norm = (v) => { const s = String(v || '').trim(); const m = s.match(/^(\d{1,2})[/-](\d{1,2})[/-](\d{4})$/); return m ? `${m[3]}-${m[2].padStart(2, '0')}-${m[1].padStart(2, '0')}` : s.slice(0, 10) }
      const loc = (v) => (/صالة|show/i.test(v || '') ? 'showroom' : /نون|noon/i.test(v || '') || !v ? 'noon' : 'other')
      await add(tb.rows.filter((r) => r.cells[cs]).map((r) => ({ sku: r.cells[cs], expiry_date: norm(r.cells[cd]), qty: cq >= 0 ? String(r.cells[cq] || '').replace(/\D/g, '') : '', location: cl >= 0 ? loc(r.cells[cl]) : 'noon' })))
    } catch (e) { setErr(e) }
  }
  async function del(id) {
    setErr(null)
    try { await deleteProductExpiry(id); list.reload() } catch (e) { setErr(e) }
  }
  function exportAs(format) {
    ex.run(format, { fileName: 'expiry-dates', title: 'تواريخ الصلاحية', rows, filters: [['خلال', WINDOWS.find(([k]) => k === win)[1]]],
      columns: [['SKU', (x) => t(x.sku)], ['المنتج', (x) => t(x.product_name)], ['تاريخ الانتهاء', (x) => d(x.expiry_date)], ['فاضل (يوم)', (x) => n(x.days_left)],
        ['الكمية', (x) => n(x.qty)], ['المكان', (x) => t(LOC[x.location])], ['القيمة بالتكلفة', (x) => n(x.value)], ['مخزون نون دلوقتي', (x) => n(x.noon_stock)], ['ملاحظة', (x) => t(x.note)]] })
  }
  const expired = rows.filter((x) => x.days_left < 0); const soon = rows.filter((x) => x.days_left >= 0 && x.days_left <= 30)
  return (
    <>
      <p className="muted small">Odoo مش بيسجل تواريخ صلاحية (مفيش Lots)، فالتواريخ بتتسجل هنا: منتج منتج، أو من ملف Excel/CSV فيه عمود SKU أو باركود وعمود تاريخ الانتهاء.</p>
      {editor && (
        <form className="card expiry-form" onSubmit={(e) => { e.preventDefault(); add([{ ...form }]) }}>
          <label className="field">SKU أو باركود<input value={form.sku} onChange={(e) => setForm({ ...form, sku: e.target.value })} required dir="ltr" /></label>
          <label className="field">تاريخ الانتهاء<input type="date" value={form.expiry_date} onChange={(e) => setForm({ ...form, expiry_date: e.target.value })} required /></label>
          <label className="field">الكمية<input type="number" min="0" value={form.qty} onChange={(e) => setForm({ ...form, qty: e.target.value })} /></label>
          <label className="field">المكان<select value={form.location} onChange={(e) => setForm({ ...form, location: e.target.value })}>
            {Object.entries(LOC).map(([k, l]) => <option key={k} value={k}>{l}</option>)}</select></label>
          <label className="field">ملاحظة<input value={form.note} onChange={(e) => setForm({ ...form, note: e.target.value })} maxLength={300} /></label>
          <button type="submit" className="btn btn-primary" disabled={busy}>سجّل</button>
          <label className="btn btn-sm file-btn">من ملف…<input type="file" accept=".csv,.xlsx" onChange={(e) => { fromFile(e.target.files?.[0]); e.target.value = '' }} hidden /></label>
        </form>
      )}
      {msg && <div className="alert alert-ok">{msg}</div>}
      {err && <div className="alert alert-bad">{errorText(err)}</div>}
      <div className="stats">
        <Stat label="خلصت صلاحيتها" value={count(expired.length)} tone={expired.length ? 'bad' : undefined} />
        <Stat label="تخلص خلال 30 يوم" value={count(soon.length)} tone={soon.length ? 'warn' : undefined} />
        <Stat label="قيمتهم بالتكلفة" value={money(Math.round(sum([...expired, ...soon], (x) => x.value)))} />
      </div>
      <div className="toolbar">
        <div className="chips">{WINDOWS.map(([k, l]) => <button key={k} type="button" className={win === k ? 'chip active' : 'chip'} onClick={() => setWin(k)}>{l}</button>)}</div>
        <ExportButtons onExport={exportAs} busy={ex.busy} disabled={!rows.length} />
      </div>
      {list.error && <ErrorBox error={list.error} onRetry={list.reload} />}
      {list.loading && !list.data ? <Loading /> : rows.length === 0 ? <Empty>مفيش تواريخ في الفترة دي.</Empty> : (
        <div className="table-wrap">
          <table className="table">
            <thead><tr><th>SKU</th><th>المنتج</th><th>تنتهي</th><th>فاضل</th><th>الكمية</th><th>المكان</th><th>القيمة</th><th>مخزون نون</th><th>ملاحظة</th>{editor && <th />}</tr></thead>
            <tbody>
              {rows.map((x) => (
                <tr key={x.id} className={x.days_left < 0 ? 'row-bad' : x.days_left <= 30 ? 'row-warn' : ''}>
                  <td className="mono" dir="ltr"><a href={`#/product/${encodeURIComponent(x.sku)}`}>{x.sku}</a></td>
                  <td className="name-cell">{x.product_name}</td>
                  <td className="num">{day(x.expiry_date)}</td>
                  <td className={`num strong ${x.days_left < 0 ? 'bad-text' : x.days_left <= 30 ? 'warn-text' : ''}`}>{x.days_left < 0 ? `خلصت من ${-x.days_left} يوم` : `${x.days_left} يوم`}</td>
                  <td className="num">{x.qty ?? '—'}</td>
                  <td className="small">{LOC[x.location]}</td>
                  <td className="num">{plain(x.value)}</td>
                  <td className="num">{x.noon_stock ?? '—'}</td>
                  <td className="small">{x.note || ''}</td>
                  {editor && <td><button type="button" className="btn btn-sm btn-ghost" onClick={() => del(x.id)} aria-label={`امسح ${x.sku}`}>امسح</button></td>}
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </>
  )
}
