import { plain } from '../lib/format.js'

/** Shows what the engine found when it could not choose (several Odoo products or several prices). */
export default function Candidates({ details }) {
  const c = details?.candidates
  if (!Array.isArray(c) || c.length === 0) return null
  const isProducts = c[0] && 'name' in c[0] && !('price' in c[0])
  return (
    <table className="table table-compact">
      <thead>
        {isProducts
          ? <tr><th>منتج Odoo</th>{c.some((x) => x.barcode) && <th>الباركود في Odoo</th>}<th>رقم</th></tr>
          : <tr><th>طلب الشراء</th><th>السطر</th><th>سعر الوحدة</th><th>الوحدة</th><th>العملة</th></tr>}
      </thead>
      <tbody>
        {c.map((x, i) => isProducts
          ? <tr key={i}><td>{x.name}</td>{c.some((y) => y.barcode) && <td className="mono" dir="ltr">{x.barcode || '—'}</td>}<td>#{x.id}</td></tr>
          : <tr key={i}><td className="mono" dir="ltr">{x.po}</td><td>#{x.line_id}</td><td>{plain(x.price)}</td><td>{x.uom || '—'}</td><td>{x.currency || '—'}</td></tr>)}
      </tbody>
    </table>
  )
}
