// «الكل مع بعض»: the manager's figures of every Noon account side by side, with the total.
// Clicking an account's name opens it (the switcher); the figures come from each account's own dashboard.
import { accountsOverview, setAccount, myAccounts } from '@api'
import { useLoad, Loading, ErrorBox } from '../ui.jsx'
import './AllAccounts.css'

const int = new Intl.NumberFormat('en-US', { maximumFractionDigits: 0 })
const n0 = (v) => (v === null || v === undefined ? '—' : int.format(Math.round(Number(v))))

// [label, where the number is, unit, a total makes sense?, tone when > 0]
const ROWS = [
  ['group', 'المبيعات'],
  ['آخر يوم وصل من نون', (o) => o.sales?.revenue, 'ر.س', true],
  ['قطع آخر يوم', (o) => o.sales?.units, '', true],
  ['آخر 30 يوم', (o) => o.sales?.revenue_30, 'ر.س', true],
  ['قطع آخر 30 يوم', (o) => o.sales?.units_30, '', true],
  ['group', 'المخزون'],
  ['المخزون في نون بالتكلفة', (o) => o.stock?.value, 'ر.س', true],
  ['قطع في نون', (o) => o.stock?.units, '', true],
  ['خلص من نون', (o) => o.restock?.out, '', true, 'bad'],
  ['هيخلص قريب', (o) => o.restock?.soon, '', true, 'warn'],
  ['راكد للتصفية', (o) => o.issues?.stagnant_value, 'ر.س', true, 'warn'],
  ['group', 'محتاج قرار'],
  ['بيخسر بالسعر الحالي', (o) => o.issues?.losing, '', true, 'bad'],
  ['مش Live وعليه مخزون', (o) => o.issues?.not_live, '', true, 'bad'],
  ['خسر الـ Buy Box', (o) => o.issues?.buy_box_lost, '', true, 'warn'],
  ['التكلفة زادت والسعر لأ', (o) => o.issues?.cost_up, '', true, 'warn'],
  ['من غير تكلفة', (o) => o.issues?.no_cost, '', true],
]

export default function AllAccounts() {
  const { data, error, loading, reload } = useLoad(async () => {
    const [list, acc] = await Promise.all([accountsOverview(), myAccounts()])
    return { list, accounts: acc.list }
  }, [])
  if (loading) return <Loading />
  if (error) return <ErrorBox error={error} onRetry={reload} />
  const { list, accounts } = data
  const cols = list.map((a) => ({ ...a, o: a.overview && !a.overview.error ? a.overview : null }))
  return (
    <>
      <header className="page-head">
        <h1>الكل مع بعض</h1>
        <p className="muted">أرقام كل حسابات نون جنب بعض. دوس على اسم الحساب علشان تفتحه.</p>
      </header>
      <div className="allac-wrap">
        <table className="allac">
          <thead>
            <tr>
              <th scope="col"><span className="sr-only">الرقم</span></th>
              {cols.map((c) => (
                <th key={c.code} scope="col">
                  <button type="button" className="allac-acct" title={`افتح حساب ${c.name_ar}`}
                    onClick={() => setAccount(accounts.find((a) => a.code === c.code) || { code: c.code, schema_name: 'public' })}>
                    {c.name_ar}
                  </button>
                  {c.o?.sales?.day && <span className="allac-day">{c.o.sales.day}</span>}
                </th>
              ))}
              {cols.length > 1 && <th scope="col" className="allac-total">الإجمالي</th>}
            </tr>
          </thead>
          <tbody>
            {ROWS.map(([label, get, unit, sum, tone], i) => {
              if (label === 'group') return <tr key={i} className="allac-group"><th colSpan={cols.length + 2} scope="colgroup">{get}</th></tr>
              const vals = cols.map((c) => (c.o ? get(c.o) : null))
              const total = vals.reduce((a, v) => a + (Number(v) || 0), 0)
              return (
                <tr key={i}>
                  <th scope="row">{label}</th>
                  {vals.map((v, j) => (
                    <td key={cols[j].code} className={tone && Number(v) > 0 ? `t-${tone}` : ''}>
                      {cols[j].o ? <>{n0(v)}{unit && v !== null && v !== undefined && <small> {unit}</small>}</> : <span className="muted small">{cols[j].overview?.error ? 'مش متاح' : '—'}</span>}
                    </td>
                  ))}
                  {cols.length > 1 && <td className="allac-total">{sum ? <>{n0(total)}{unit && <small> {unit}</small>}</> : ''}</td>}
                </tr>
              )
            })}
          </tbody>
        </table>
      </div>
    </>
  )
}
