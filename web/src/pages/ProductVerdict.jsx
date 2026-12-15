import { useMemo } from 'react'
import { productsCheck } from '@api'
import { useLoad } from '../ui.jsx'
import { useSendToTeam } from './SendToTeam.jsx'
import './ProductVerdict.css'

// The decision bar under the product page's number cards (owner's pick, 15 Dec): the products-check verdict for this
// product in one line, why, the suggested price, and the two actions — send a task, or try the suggested price.
// Same rules and numbers as «فحص المنتجات» (public.products_check).

const VERDICT_KEYS = ['not_live', 'no_sales', 'very_slow', 'slow', 'dropped', 'new_no_sale', 'new_stock', 'selling', 'ok']
const ICON = { bad: '!', warn: '⚠', ok: '✓' }

export default function ProductVerdict({ p }) {
  const res = useLoad(() => productsCheck([p.sku]), [p.sku, p.final_cost, p.noon_price, p.quantity])
  const team = useSendToTeam()
  const it = useMemo(() => (res.data?.items || []).find((x) => x.product_id === p.id) || res.data?.items?.[0], [res.data, p.id])
  if (!it) return null
  const checks = it.checks || []
  const head = VERDICT_KEYS.map((k) => checks.find((x) => x.k === k)).find(Boolean) || checks.find((x) => x.level === 'bad') || checks[0]
  if (!head) return null
  const why = checks.find((x) => x.k === 'why')
  const sug = checks.find((x) => x.k === 'suggest')
  const rest = checks.filter((x) => x !== head && x !== why && x !== sug && (x.level === 'bad' || x.level === 'warn'))
  const level = it.level || 'ok'
  const main = checks.find((x) => x.level === 'bad' && x.section) || checks.find((x) => x.level === 'warn' && x.section) || sug

  const send = () => team.open([{ product_id: it.product_id, sku: it.sku, name: it.name, section: main?.section || undefined,
    reason: checks.filter((x) => x.level !== 'ok' && x.level !== 'info').map((x) => x.text).join(' · ').slice(0, 1000) }], 'product_page')
  const tryIt = () => {
    window.dispatchEvent(new CustomEvent('product-tab', { detail: 'overview' }))
    setTimeout(() => {   // the pricing panel may only now be mounting: give it a moment, then fill and show it
      window.dispatchEvent(new CustomEvent('try-price', { detail: sug.price }))
      document.getElementById('try-price')?.scrollIntoView({ behavior: 'smooth', block: 'center' })
    }, 400)
  }

  return (
    <section className={`verdict-bar v-${level}`} aria-label="الحكم على المنتج">
      <div className="vb-ic" aria-hidden="true">{ICON[level] || '•'}</div>
      <div className="vb-text">
        <div className="vb-head">{head.text}</div>
        {(why || sug) && (
          <p className="vb-sub">
            {why && <span>{why.text.replace(/^السبب:\s*/, 'السبب: ')}</span>}
            {sug && <span className="vb-sug">{sug.price ? <>المقترح: <b>{Number(sug.price).toFixed(2)} ر.س</b>{sug.margin != null ? ` (هامش ${sug.margin}%)` : ''}</> : sug.text}</span>}
          </p>
        )}
        {rest.length > 0 && <ul className="vb-more">{rest.slice(0, 3).map((x, i) => <li key={i} className={`m-${x.level}`}>{x.text}</li>)}</ul>}
      </div>
      {level !== 'ok' && (
        <div className="vb-acts">
          <button type="button" className="btn btn-primary" onClick={send}>ابعت مهمة</button>
          {sug?.price && <button type="button" className="btn vb-ghost" onClick={tryIt}>جرّب السعر المقترح</button>}
        </div>
      )}
      {team.element}
    </section>
  )
}
