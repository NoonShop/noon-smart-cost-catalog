import { useEffect, useMemo, useState } from 'react'
import PasteBox from '../lib/PasteBox.jsx'
import { isLosing } from '../lib/pricing.js'
import { campaignCheck, campaignRule, setCampaignRule, productProfit, returnsReport, costAlerts } from '@api'
import { useLoad, Loading, ErrorBox, Empty, Stat, go, can } from '../ui.jsx'
import { plain, count, money, day, errorText } from '../lib/format.js'
import { n, t, d } from '../lib/exporter.js'
import { readTable } from '../lib/importer.js'
import { parseItems } from '../lib/team.js'
import { ExportButtons, useExport, rowLink, ltr, sum, usePicker, PickCell, PickAll } from './toolkit.jsx'
import { useSendToTeam } from './SendToTeam.jsx'
import NetProfit from './NetProfit.jsx'
import Offers from './Offers.jsx'
import './NetProfit.css'
import './NoonTools.css'
import { useKept } from '../lib/kept.js'
import { useBarcodeSkus, matches } from '../lib/codeSearch.js'

const TABS = [['net', 'صافي الربح'], ['offers', 'العروض'], ['campaign', 'فحص أسعار الحملات'], ['profit', 'الربح الحقيقي'], ['returns', 'المرتجعات'], ['costs', 'زيادة التكلفة']]
const pctTxt = (v) => (v === null || v === undefined ? '—' : ltr(`${Number(v).toFixed(1)}%`))
const money2 = (v) => (v === null || v === undefined ? '—' : ltr(Number(v).toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })))

/** الربح والأسعار: campaign check, real profit, returns, cost increases (database 0047). */
export default function ProfitTools({ tab, profile }) {
  const boss = can(profile, 'team_manage')   // صافي الربح: the admin and team managers only (like the money alerts)
  const tabs = TABS.filter(([k]) => k !== 'net' || boss)
  const active = tabs.some(([k]) => k === tab) ? tab : tabs[0][0]
  return (
    <>
      <header className="page-head">
        <h1>الربح والأسعار</h1>
        <span className="muted">{active === 'net' ? 'من كشف نون الفعلي: اللي نون دفعته على كل قطعة، ناقص تكلفة البضاعة والإعلانات'
          : active === 'offers' ? 'المنتجات اللي بتتباع بأقل من سعرك على نون، والمكسب على السعر النهائي'
          : 'بنفس حاسبة التسعير: عقد 25%، والإعلانات والتخزين وباقي رسوم نون، ومن غير ضريبة على المنتجات الطبية'}</span>
      </header>
      <div className="chips page-tabs tools-tabs" role="tablist">
        {tabs.map(([k, label]) => (
          <button key={k} role="tab" aria-selected={active === k} className={active === k ? 'chip active' : 'chip'} onClick={() => go(`profit/${k}`)}>{label}</button>
        ))}
      </div>
      {active === 'net' && <NetProfit />}
      {active === 'offers' && <Offers />}
      {active === 'campaign' && <Campaign profile={profile} />}
      {active === 'profit' && <Profit />}
      {active === 'returns' && <Returns />}
      {active === 'costs' && <Costs profile={profile} />}
    </>
  )
}

// ================================================================ فحص أسعار الحملات
const VERDICT = {
  loss: ['هتخسر', 'badge-bad'], below_rule: ['تحت القاعدة', 'badge-warn'], ok: ['تمام', 'badge-ok'],
  no_product: ['مش في الكتالوج', 'badge-muted'], no_cost: ['من غير تكلفة', 'badge-muted'], bad_price: ['السعر غلط', 'badge-muted'], bad_line: ['سطر فاضي', 'badge-muted'],
}
// the rule: the lowest margin accepted in a campaign, and the most % off the current price (empty = no limit)
function RuleBox({ rule, setRule, saved, isAdmin, onSaved }) {
  const [busy, setBusy] = useState(false)
  const [msg, setMsg] = useState('')
  const [err, setErr] = useState(null)
  const changed = saved && (Number(rule.min_margin) !== Number(saved.min_margin) || (rule.max_discount ?? '') !== (saved.max_discount ?? ''))
  async function save() {
    setBusy(true); setErr(null); setMsg('')
    try {
      const r = await setCampaignRule(Number(rule.min_margin), rule.max_discount === '' || rule.max_discount == null ? null : Number(rule.max_discount))
      onSaved(r); setMsg('اتحفظت القاعدة')
    } catch (e) { setErr(e) } finally { setBusy(false) }
  }
  return (
    <div className="card camp-rule">
      <b>القاعدة</b>
      <label>أقل هامش مسموح
        <span className="camp-in"><input type="number" step="0.5" inputMode="decimal" value={rule.min_margin ?? ''} aria-label="أقل هامش مسموح"
          onChange={(e) => setRule({ ...rule, min_margin: e.target.value })} />%</span>
      </label>
      <label>أقصى خصم من السعر الحالي
        <span className="camp-in"><input type="number" step="1" inputMode="decimal" placeholder="من غير حد" value={rule.max_discount ?? ''} aria-label="أقصى خصم"
          onChange={(e) => setRule({ ...rule, max_discount: e.target.value === '' ? null : e.target.value })} />%</span>
      </label>
      {isAdmin && changed && <button type="button" className="btn btn-sm" disabled={busy} onClick={save}>{busy ? 'بيحفظ…' : 'احفظها كقاعدة ثابتة'}</button>}
      {!isAdmin && changed && <span className="muted small">للفحص ده بس (المدير بس اللي يحفظ القاعدة)</span>}
      {msg && <span className="ok-text small">{msg}</span>}
      {err && <span className="bad-text small">{errorText(err)}</span>}
      <span className="muted small camp-why">أي سعر هامشه أقل من 1% = «هتخسر». أقل من القاعدة = «تحت القاعدة»، ومعاه أقل سعر مسموح.</span>
    </div>
  )
}

function Campaign({ profile }) {
  const [rule, setRule] = useState({ min_margin: 1, max_discount: null })
  const [saved, setSaved] = useState(null)
  useEffect(() => { campaignRule().then((r) => { if (r) { setSaved(r); setRule(r) } }).catch(() => {}) }, [])
  const isAdmin = profile?.role === 'admin'
  const [text, setText] = useState('')
  const [res, setRes] = useState(null)
  const [busy, setBusy] = useState(false)
  const [err, setErr] = useState(null)
  const [f, setF] = useState('all')
  const ex = useExport()
  const lines = useMemo(() => parseItems(text).map((x) => ({ sku: x.sku, price: x.qty })), [text])   // "SKU | price" (2nd column)
  async function run(rows = lines) {
    setBusy(true); setErr(null)
    const r = { min_margin: Number(rule.min_margin) || 0, max_discount: rule.max_discount === '' || rule.max_discount == null ? null : Number(rule.max_discount) }
    try { setRes(await campaignCheck(rows, r)); setF('all') } catch (e) { setErr(e) } finally { setBusy(false) }
  }
  async function fromFile(file) {
    if (!file) return
    setErr(null)
    try {
      const tb = await readTable(file)
      const cs = tb.headers.findIndex((h) => /partner.?sku|^sku$|sku/i.test(h))
      const cp = tb.headers.findIndex((h) => /campaign|deal|offer|sale.?price|price|السعر|سعر/i.test(h))
      if (cs < 0 || cp < 0) throw new Error('الملف لازم يكون فيه عمود SKU وعمود سعر الحملة')
      const rows = tb.rows.filter((r) => r.cells[cs]).map((r) => ({ sku: r.cells[cs], price: r.cells[cp] }))
      setText(rows.map((r) => `${r.sku} | ${r.price}`).join('\n'))
      run(rows)
    } catch (e) { setErr(e) }
  }
  const all = res || []
  const rows = all.filter((x) => f === 'all' || x.verdict === f || (f === 'other' && !['loss', 'below_rule', 'ok'].includes(x.verdict)))
  function exportAs(format) {
    ex.run(format, { fileName: 'campaign-check', title: 'فحص أسعار الحملة', rows, filters: [['الفلتر', f], ['عدد المنتجات', rows.length], ['أقل هامش مسموح %', all[0]?.rule_min_margin ?? ''], ['أقصى خصم %', all[0]?.rule_max_discount ?? 'من غير حد']],
      columns: [['SKU', (x) => t(x.sku)], ['المنتج', (x) => t(x.product_name)], ['التكلفة', (x) => n(x.cost)], ['السعر الحالي', (x) => n(x.current_price)],
        ['سعر الحملة', (x) => n(x.campaign_price)], ['المكسب في القطعة', (x) => n(x.profit)], ['الربح %', (x) => n(x.margin)], ['سعر التعادل', (x) => n(x.breakeven)],
        ['الخصم %', (x) => n(x.discount)], ['أقل سعر مسموح', (x) => n(x.floor_price)], ['النتيجة', (x) => t(VERDICT[x.verdict]?.[0])], ['ملاحظة', (x) => t(x.note)]] })
  }
  return (
    <>
      <p className="muted small">الزق SKU وسعر الحملة اللي نون طالبه (سعر العميل)، كل منتج في سطر: <span dir="ltr">SKU | السعر</span>، أو ارفع ملف الحملة. هيطلعلك هتكسب كام في كل قطعة، وكل سعر ماشي مع القاعدة ولا لأ، وأقل سعر مسموح بيها.</p>
      <RuleBox rule={rule} setRule={setRule} saved={saved} isAdmin={isAdmin} onSaved={(r) => { setSaved(r); setRule(r) }} />
      <div className="card campaign-input">
        <PasteBox rows={6} value={text} onChange={setText} placeholder={'N40292817A | 49.95\nN50011223A | 35'} aria-label="SKU والسعر" />
        <div className="row-gap">
          <button type="button" className="btn btn-primary" disabled={busy || !lines.length} onClick={() => run()}>{busy ? 'بحسب…' : `افحص ${lines.length || ''} منتج`}</button>
          <label className="btn file-btn">ارفع ملف الحملة…<input type="file" accept=".csv,.xlsx" hidden onChange={(e) => { fromFile(e.target.files?.[0]); e.target.value = '' }} /></label>
          {res && <ExportButtons onExport={exportAs} busy={ex.busy} disabled={!rows.length} />}
        </div>
      </div>
      {err && <div className="alert alert-bad">{errorText(err)}</div>}
      <ErrorBox error={ex.error} />
      {res && (
        <>
          <div className="stats">
            <Stat label="هتخسر فيهم" value={count(all.filter((x) => x.verdict === 'loss').length)} tone="bad" onClick={() => setF('loss')} />
            <Stat label="تحت القاعدة" value={count(all.filter((x) => x.verdict === 'below_rule').length)} tone="warn" onClick={() => setF('below_rule')} />
            <Stat label="تمام" value={count(all.filter((x) => x.verdict === 'ok').length)} tone="ok" onClick={() => setF('ok')} />
            <Stat label="مش متحسوبين" value={count(all.filter((x) => !['loss', 'below_rule', 'ok'].includes(x.verdict)).length)} onClick={() => setF('other')} />
          </div>
          {rows.length === 0 ? <Empty>مفيش منتجات هنا.</Empty> : (
            <div className="table-wrap">
              <table className="table">
                <thead><tr><th>SKU</th><th>المنتج</th><th>التكلفة</th><th>السعر الحالي</th><th>سعر الحملة</th><th>المكسب/قطعة</th><th>الربح</th><th>الخصم</th><th>سعر التعادل</th><th>أقل سعر مسموح</th><th>النتيجة</th></tr></thead>
                <tbody>
                  {rows.map((x) => (
                    <tr key={x.line} className={x.verdict === 'loss' ? 'row-bad' : ''}>
                      <td className="mono" dir="ltr">{x.product_id ? <a href={`#/product/${encodeURIComponent(x.sku)}`}>{x.sku}</a> : x.sku}</td>
                      <td className="name-cell">{x.product_name || <span className="muted small">{x.note}</span>}</td>
                      <td className="num">{plain(x.cost)}</td>
                      <td className="num">{plain(x.current_price)}</td>
                      <td className="num strong">{plain(x.campaign_price)}</td>
                      <td className={`num strong ${x.profit < 0 ? 'bad-text' : ''}`}>{money2(x.profit)}</td>
                      <td className="num">{pctTxt(x.margin)}</td>
                      <td className="num">{x.discount == null ? '' : `${x.discount}%`}</td>
                      <td className="num">{plain(x.breakeven)}</td>
                      <td className={`num strong ${x.verdict === 'below_rule' || x.verdict === 'loss' ? 'bad-text' : ''}`}>{plain(x.floor_price)}</td>
                      <td><span className={`badge ${VERDICT[x.verdict]?.[1]}`} title={x.note}>{VERDICT[x.verdict]?.[0]}</span></td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </>
      )}
    </>
  )
}

// ================================================================ الربح الحقيقي
const PERIODS = [[7, '7 أيام'], [30, '30 يوم'], [90, '90 يوم'], [180, '180 يوم']]
function Profit() {
  const [days, setDays] = useKept('Profit.days', 30)
  const [f, setF] = useState('all')
  const [q, setQ] = useKept('Profit.q', '')
  const list = useLoad(() => productProfit(days), [days])
  const ex = useExport()
  const all = list.data || []
  const codes = useBarcodeSkus(q)
  const rows = useMemo(() => {
    const s = q.trim().toLowerCase()
    return all.filter((x) => (f === 'all' || (f === 'loss' && x.profit < 0) || (f === 'nocost' && x.profit === null))
      && matches(s, codes, x.sku, x.product_name))
  }, [all, f, q, codes])
  const priced = all.filter((x) => x.profit !== null)
  const rev = sum(priced, (x) => x.revenue); const prof = sum(priced, (x) => x.profit)
  function exportAs(format) {
    ex.run(format, { fileName: 'real-profit', title: 'الربح الحقيقي', rows, filters: [['الفترة', `آخر ${days} يوم`]],
      columns: [['SKU', (x) => t(x.sku)], ['المنتج', (x) => t(x.product_name)], ['اتشحن', (x) => n(x.units)], ['اتلغى', (x) => n(x.cancelled)], ['المبيعات', (x) => n(x.revenue)],
        ['متوسط السعر', (x) => n(x.avg_price)], ['التكلفة', (x) => n(x.final_cost)], ['المكسب/قطعة', (x) => n(x.profit_per_unit)], ['المكسب', (x) => n(x.profit)],
        ['الربح %', (x) => n(x.margin)], ['السعر الحالي', (x) => n(x.current_price)], ['الربح % بالسعر الحالي', (x) => n(x.margin_now)]] })
  }
  return (
    <>
      <p className="muted small">من تقرير مبيعات نون اليومي: اللي اتشحن فعلًا وبكام اتباع (متوسط السعر)، وبعدين المكسب في القطعة بحاسبة التسعير (التكلفة + عقد 25% + الإعلانات والتخزين وباقي الرسوم) × عدد القطع.</p>
      <div className="toolbar">
        <div className="chips">{PERIODS.map(([v, l]) => <button key={v} type="button" className={days === v ? 'chip active' : 'chip'} onClick={() => setDays(v)}>{l}</button>)}</div>
        <input className="search" type="search" placeholder="ابحث بالـ SKU أو الباركود أو الاسم…" value={q} onChange={(e) => setQ(e.target.value)} aria-label="بحث" />
        <ExportButtons onExport={exportAs} busy={ex.busy} disabled={!rows.length} />
      </div>
      {list.error && <ErrorBox error={list.error} onRetry={list.reload} />}
      {list.loading && !list.data ? <Loading /> : (
        <>
          <div className="stats">
            <Stat label="المبيعات (المتحسوبة)" value={money(Math.round(rev))} />
            <Stat label="المكسب الصافي" value={money(Math.round(prof))} tone={prof < 0 ? 'bad' : 'ok'} />
            <Stat label="نسبة الربح" value={rev ? pctTxt((prof / rev) * 100) : '—'} />
            <Stat label="منتجات بتخسر" value={count(priced.filter((x) => x.profit < 0).length)} tone="bad" onClick={() => setF('loss')} />
            <Stat label="من غير تكلفة" value={count(all.filter((x) => x.profit === null).length)} onClick={() => setF('nocost')} />
          </div>
          <div className="chips">{[['all', 'الكل'], ['loss', 'بتخسر'], ['nocost', 'من غير تكلفة']].map(([k, l]) => <button key={k} type="button" className={f === k ? 'chip active' : 'chip'} onClick={() => setF(k)}>{l}</button>)}</div>
          <ErrorBox error={ex.error} />
          {rows.length === 0 ? <Empty>مفيش مبيعات هنا.</Empty> : (
            <div className="table-wrap">
              <table className="table table-click">
                <thead><tr><th>SKU</th><th>المنتج</th><th>اتشحن</th><th>المبيعات</th><th>متوسط السعر</th><th>التكلفة</th><th>المكسب/قطعة</th><th>المكسب</th><th>الربح</th><th>بالسعر الحالي</th></tr></thead>
                <tbody>
                  {rows.slice(0, 600).map((x) => (
                    <tr key={x.product_id} {...rowLink(x.sku)}>
                      <td className="mono" dir="ltr">{x.sku}</td>
                      <td className="name-cell">{x.product_name || '—'}</td>
                      <td className="num">{count(x.units)}{x.cancelled ? <div className="small muted">{x.cancelled} اتلغى</div> : null}</td>
                      <td className="num">{plain(x.revenue)}</td>
                      <td className="num">{plain(x.avg_price)}</td>
                      <td className="num">{x.final_cost === null ? <span className="muted small">بدون تكلفة</span> : plain(x.final_cost)}</td>
                      <td className={`num ${x.profit_per_unit < 0 ? 'bad-text' : ''}`}>{money2(x.profit_per_unit)}</td>
                      <td className={`num strong ${x.profit < 0 ? 'bad-text' : 'ok-text'}`}>{money2(x.profit)}</td>
                      <td className="num">{pctTxt(x.margin)}</td>
                      <td className="num">{pctTxt(x.margin_now)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
          {rows.length > 600 && <p className="muted small">ظاهر أول 600. صدّر الملف عشان تشوف الكل.</p>}
        </>
      )}
    </>
  )
}

// ================================================================ المرتجعات
function Returns() {
  const [days, setDays] = useKept('Returns.days', 90)
  const [unusual, setUnusual] = useState(false)
  const list = useLoad(() => returnsReport(days), [days])
  const ex = useExport()
  const all = list.data || []
  const rows = all.filter((x) => !unusual || x.unusual)
  const store = all[0]?.store_rate
  function exportAs(format) {
    ex.run(format, { fileName: 'returns', title: 'المرتجعات والإلغاء', rows, filters: [['الفترة', `آخر ${days} يوم`], ['غير عادي بس', unusual ? 'أيوه' : 'لأ']],
      columns: [['SKU', (x) => t(x.sku)], ['المنتج', (x) => t(x.product_name)], ['اتسلّم', (x) => n(x.delivered)], ['فشل التوصيل (رجع)', (x) => n(x.undeliverable)],
        ['اتلغى', (x) => n(x.cancelled)], ['نسبة الرجوع %', (x) => n(x.return_rate)], ['نسبة الإلغاء %', (x) => n(x.cancel_rate)], ['غير عادي', (x) => t(x.unusual ? 'أيوه' : '')]] })
  }
  return (
    <>
      <p className="muted small">من طلبات نون: الطلبات اللي اتسلّمت، واللي فشل توصيلها ورجعت (undeliverable)، واللي اتلغت. «غير عادي» = 3 قطع أو أكتر رجعت، ونسبتها أكبر من ضعف متوسط المتجر (أو 5%).
        المرتجعات بعد الاستلام (العميل رجّع المنتج) مش موجودة في تقرير الطلبات من نون.</p>
      <div className="toolbar">
        <div className="chips">{PERIODS.slice(1).map(([v, l]) => <button key={v} type="button" className={days === v ? 'chip active' : 'chip'} onClick={() => setDays(v)}>{l}</button>)}</div>
        <label className="inline-check"><input type="checkbox" checked={unusual} onChange={(e) => setUnusual(e.target.checked)} /> غير عادي بس</label>
        <ExportButtons onExport={exportAs} busy={ex.busy} disabled={!rows.length} />
      </div>
      {list.error && <ErrorBox error={list.error} onRetry={list.reload} />}
      {list.loading && !list.data ? <Loading /> : (
        <>
          <div className="stats">
            <Stat label="قطع رجعت (فشل التوصيل)" value={count(sum(all, (x) => x.undeliverable))} />
            <Stat label="متوسط الرجوع في المتجر" value={store === null || store === undefined ? '—' : pctTxt(store)} />
            <Stat label="قطع اتلغت" value={count(sum(all, (x) => x.cancelled))} />
            <Stat label="منتجات رجوعها غير عادي" value={count(all.filter((x) => x.unusual).length)} tone="bad" onClick={() => setUnusual(true)} />
          </div>
          <ErrorBox error={ex.error} />
          {rows.length === 0 ? <Empty>مفيش مرتجعات هنا.</Empty> : (
            <div className="table-wrap">
              <table className="table table-click">
                <thead><tr><th>SKU</th><th>المنتج</th><th>اتسلّم</th><th>رجع</th><th>نسبة الرجوع</th><th>اتلغى</th><th>نسبة الإلغاء</th></tr></thead>
                <tbody>
                  {rows.slice(0, 600).map((x) => (
                    <tr key={x.product_id} {...rowLink(x.sku)} className={x.unusual ? 'row-bad' : ''}>
                      <td className="mono" dir="ltr">{x.sku}</td>
                      <td className="name-cell">{x.product_name || '—'}{x.unusual && <div><span className="badge badge-bad">غير عادي</span></div>}</td>
                      <td className="num">{count(x.delivered)}</td>
                      <td className="num strong">{count(x.undeliverable)}</td>
                      <td className={`num ${x.unusual ? 'bad-text strong' : ''}`}>{pctTxt(x.return_rate)}</td>
                      <td className="num">{count(x.cancelled)}</td>
                      <td className="num">{pctTxt(x.cancel_rate)}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </>
      )}
    </>
  )
}

// ================================================================ زيادة التكلفة
function Costs({ profile }) {
  const [days, setDays] = useKept('Costs.days', 90)
  const list = useLoad(() => costAlerts(days), [days])
  const ex = useExport()
  const picker = usePicker()
  const canSend = can(profile, 'team_send')
  const rows = list.data || []
  const team = useSendToTeam()
  function send() {
    const chosen = rows.filter((x) => picker.picked.has(x.product_id))
    team.open(chosen.map((x) => ({ product_id: x.product_id, sku: x.sku, target: x.display_price ? { price: String(x.display_price) } : {},
      reason: `التكلفة ${x.old_cost} ← ${x.new_cost} (+${x.increase_pct}%)، الربح دلوقتي ${x.margin_now}%` })), 'cost_alerts')
  }
  function exportAs(format) {
    ex.run(format, { fileName: 'cost-increases', title: 'زيادة التكلفة ومحتاج تسعير جديد', rows, filters: [['الفترة', `آخر ${days} يوم`]],
      columns: [['SKU', (x) => t(x.sku)], ['المنتج', (x) => t(x.product_name)], ['تاريخ الزيادة', (x) => d(x.changed_at)], ['التكلفة القديمة', (x) => n(x.old_cost)],
        ['التكلفة الجديدة', (x) => n(x.new_cost)], ['الزيادة %', (x) => n(x.increase_pct)], ['طلب الشراء', (x) => t(x.source_po)], ['المشتري', (x) => t(x.buyer_name)],
        ['السعر الحالي', (x) => n(x.current_price)], ['الربح % دلوقتي', (x) => n(x.margin_now)], ['السعر المقترح', (x) => n(x.display_price)],
        ['السعر اتغير بعد الزيادة', (x) => t(x.price_changed_after ? 'أيوه' : 'لأ')]] })
  }
  return (
    <>
      {team.element}
      <p className="muted small">المنتجات اللي آخر طلب شراء في Odoo جه أغلى من اللي قبله، والسعر الحالي على نون بقى بيكسب أقل من الهدف. «السعر المقترح» = أقل سعر بالهدف، آخره .45 أو .95.</p>
      <div className="toolbar">
        <div className="chips">{PERIODS.slice(1).map(([v, l]) => <button key={v} type="button" className={days === v ? 'chip active' : 'chip'} onClick={() => setDays(v)}>{l}</button>)}</div>
        <ExportButtons onExport={exportAs} busy={ex.busy} disabled={!rows.length} />
        {canSend && <button type="button" className="btn btn-primary" disabled={!picker.picked.size} onClick={send}>ابعت لمهام الفريق{picker.picked.size ? ` (${picker.picked.size})` : ''}</button>}
      </div>
      {list.error && <ErrorBox error={list.error} onRetry={list.reload} />}
      <ErrorBox error={ex.error} />
      {list.loading && !list.data ? <Loading /> : rows.length === 0 ? <Empty>مفيش منتجات زادت تكلفتها وسعرها محتاج يتغير.</Empty> : (
        <div className="table-wrap">
          <table className="table table-click">
            <thead><tr>{canSend && <PickAll ids={rows.map((x) => x.product_id)} picker={picker} />}
              <th>SKU</th><th>المنتج</th><th>إمتى</th><th>التكلفة</th><th>الزيادة</th><th>طلب الشراء</th><th>السعر دلوقتي</th><th>الربح دلوقتي</th><th>السعر المقترح</th></tr></thead>
            <tbody>
              {rows.map((x) => (
                <tr key={x.product_id} {...rowLink(x.sku)} className={picker.picked.has(x.product_id) ? 'row-picked' : ''}>
                  {canSend && <PickCell id={x.product_id} picker={picker} label={`علّم ${x.sku}`} />}
                  <td className="mono" dir="ltr">{x.sku}</td>
                  <td className="name-cell">{x.product_name || '—'}{x.price_changed_after && <div className="small muted">السعر اتغير بعد الزيادة ولسه أقل من الهدف</div>}</td>
                  <td className="num">{day(x.changed_at)}</td>
                  <td className="num">{ltr(`${plain(x.old_cost)} → ${plain(x.new_cost)}`)}</td>
                  <td className="num bad-text">{ltr(`+${x.increase_pct}%`)}</td>
                  <td className="small">{x.source_po || '—'}{x.buyer_name ? <div className="muted">{x.buyer_name}</div> : null}</td>
                  <td className="num">{plain(x.current_price)}</td>
                  <td className={`num ${isLosing(x.margin_now) ? 'bad-text strong' : ''}`}>{pctTxt(x.margin_now)}</td>
                  <td className="num strong ok-text">{plain(x.display_price)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </>
  )
}
