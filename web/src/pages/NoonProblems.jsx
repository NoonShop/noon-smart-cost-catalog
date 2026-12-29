import { useMemo, useState } from 'react'
import { noonProblems } from '@api'
import { useLoad, Loading, ErrorBox, Empty, go } from '../ui.jsx'
import { count, dateTime } from '../lib/format.js'
import './NoonProblems.css'
import { useKept } from '../lib/kept.js'
import { useBarcodeSkus, matches } from '../lib/codeSearch.js'

const GROUP_TONE = { 'مخزون': 'bad', 'السعر': 'warn', 'محتوى': 'warn', 'علامة تجارية': 'warn', 'حالة المنتج': 'bad', 'مخزون غير قابل للبيع': 'info', 'نون': 'warn' }
const SRC = { offer: 'من حالة المنتج على نون', content: 'من فحص المحتوى في نون', stock: 'من تقرير مخزون FBN' }

// one product's problems: a chip each (name + pieces); a click opens why, Noon's own words and what to do
export function ProblemList({ problems, compact = false }) {
  const [open, setOpen] = useState(null)
  if (!problems?.length) return compact ? null : <p className="muted small">مفيش مشاكل من نون على المنتج ده.</p>
  const cur = open !== null ? problems[open] : null
  return (
    <div className="np-list">
      <div className="np-chips">
        {problems.map((x, i) => (
          <button key={i} type="button" className={`np-chip t-${GROUP_TONE[x.group] || 'warn'} ${open === i ? 'on' : ''}`}
            aria-expanded={open === i} onClick={(e) => { e.stopPropagation(); setOpen(open === i ? null : i) }}>
            {x.label}{x.qty ? <b>{count(x.qty)}</b> : null}<span aria-hidden="true">{open === i ? '▴' : '▾'}</span>
          </button>
        ))}
      </div>
      {cur && (
        <div className="np-detail" onClick={(e) => e.stopPropagation()}>
          <div className="np-d-head"><b>{cur.label}</b><span className="muted small">{cur.group} · {SRC[cur.src] || ''}{cur.at ? ` · ${String(cur.at).length > 10 ? dateTime(cur.at) : cur.at}` : ''}</span></div>
          <p><span className="np-d-k">إيه المشكلة</span>{cur.why}</p>
          {cur.noon && <p><span className="np-d-k">نون كاتبة</span><span dir="auto" className="np-noon">{cur.noon}</span></p>}
          {cur.qty ? <p><span className="np-d-k">القطع</span>{count(cur.qty)} قطعة في مستودع نون</p> : null}
          <p className="np-fix"><span className="np-d-k">المقترح</span>{cur.fix}</p>
        </div>
      )}
    </div>
  )
}

// «مشاكل نون»: every product with a problem, filtered by kind
export default function NoonProblems() {
  const { data, error, loading, reload } = useLoad(() => noonProblems(), [])
  const [kind, setKind] = useKept('NoonProblems.kind', '')
  const [q, setQ] = useKept('NoonProblems.q', '')
  const kinds = useMemo(() => {
    const m = new Map()
    for (const r of data || []) for (const x of r.problems) {
      const e = m.get(x.k) || { k: x.k, label: x.label, group: x.group, products: 0, qty: 0 }
      e.products += 1; e.qty += Number(x.qty || 0); m.set(x.k, e)
    }
    return [...m.values()].sort((a, b) => b.products - a.products)
  }, [data])
  const codes = useBarcodeSkus(q)
  const rows = (data || []).filter((r) => (!kind || r.problems.some((x) => x.k === kind))
    && matches(q, codes, r.sku, r.product_name))
  if (error) return <ErrorBox error={error} onRetry={reload} />
  if (loading && !data) return <Loading />
  if (!data?.length) return <Empty>مفيش مشاكل من نون على أي منتج دلوقتي.</Empty>
  return (
    <div className="npp">
      <p className="muted small">كل مشكلة نون كاتباها على منتجاتك: حالة المنتج على نون، فحص المحتوى، والقطع غير القابلة للبيع في مستودعات نون. اضغط على أي مشكلة تشوف سببها والمقترح.</p>
      <div className="npp-kinds" role="group" aria-label="نوع المشكلة">
        <button type="button" className={kind === '' ? 'on' : ''} onClick={() => setKind('')}><small>الكل</small><b>{count(data.length)}</b><span>منتج</span></button>
        {kinds.map((k) => (
          <button key={k.k} type="button" className={`t-${GROUP_TONE[k.group] || 'warn'} ${kind === k.k ? 'on' : ''}`} onClick={() => setKind(kind === k.k ? '' : k.k)}>
            <small>{k.label}</small><b>{count(k.products)}</b><span>منتج{k.qty ? ` · ${count(k.qty)} قطعة` : ''}</span>
          </button>
        ))}
      </div>
      <input className="search npp-q" type="search" placeholder="ابحث بالـ SKU أو الباركود أو الاسم" value={q} onChange={(e) => setQ(e.target.value)} />
      <div className="table-wrap npp-wrap">
        <table className="table npp-table no-sort">
          <thead><tr><th>المنتج</th><th>على نون</th><th>المخزون</th><th>المشاكل (اضغط للتفاصيل)</th></tr></thead>
          <tbody>
            {rows.map((r) => (
              <tr key={r.id} data-sku={r.sku}>
                <td className="npp-prod"><button type="button" className="btn-link" onClick={() => go(`product/${encodeURIComponent(r.sku)}`)}>{r.product_name || r.sku}</button><small dir="ltr">{r.sku}</small></td>
                <td>{r.live === true ? <span className="badge badge-ok">Live</span> : r.live === false ? <span className="badge badge-bad">مش Live</span> : <span className="muted">—</span>}</td>
                <td className="num">{r.stock ?? '—'}</td>
                <td><ProblemList problems={kind ? [...r.problems].sort((a, b) => (b.k === kind) - (a.k === kind)) : r.problems} compact /></td>
              </tr>
            ))}
          </tbody>
        </table>
        {!rows.length && <p className="muted npp-none">مفيش منتجات بالفلتر ده.</p>}
      </div>
    </div>
  )
}
