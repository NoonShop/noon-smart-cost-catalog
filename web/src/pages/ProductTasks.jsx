import { teamTasksForSku, teamItemsForSku } from '@api'
import { useLoad, ErrorBox, Empty, can } from '../ui.jsx'
import { TASK_STATUS, ago } from '../lib/team.js'
import { ITEM_STATUS } from '../lib/work.js'
import { useSendToTeam } from './SendToTeam.jsx'
import './TeamTasks.css'
import './TeamWork.css'

// Product page: every work item ever made on this product (section, who, attempts, result), the general tasks,
// and a button to send it to a section
export default function ProductTasks({ sku, product, profile }) {
  const items = useLoad(() => teamItemsForSku(sku), [sku])
  const list = useLoad(() => teamTasksForSku(sku), [sku])
  const team = useSendToTeam()
  const confirmed = (items.data || []).filter((i) => i.status === 'confirmed')
  const bySection = {}
  for (const i of items.data || []) bySection[i.section_id] = (bySection[i.section_id] || 0) + 1
  const repeated = Object.values(bySection).some((n) => n >= 3)
  return (
    <section className="card">
      {team.element}
      <div className="section-head">
        <h2>تاريخ المنتج في مهام الفريق</h2>
        {can(profile, 'team_send') && (
          <div className="row-gap">
            <button type="button" className="btn btn-sm btn-primary" onClick={() => team.open([{ product_id: product?.id, sku }], 'product')}>ابعت لقسم</button>
            <a className="btn btn-sm" href={`#/team/tasks?new=${encodeURIComponent(sku)}`}>+ مهمة عامة</a>
          </div>
        )}
      </div>
      {items.error && <ErrorBox error={items.error} onRetry={items.reload} />}
      {items.data && (items.data.length === 0 ? <Empty>المنتج ده ماتبعتش لأي قسم قبل كده.</Empty> : (
        <>
          <p className="muted small">{items.data.length} بند، اتأكد منهم {confirmed.length}.{repeated ? ' نفس المشكلة اتكررت 3 مرات أو أكتر في قسم واحد.' : ''}</p>
          <ul className="sku-tasks">
            {items.data.map((i) => (
              <li key={i.id}>
                <span className={`badge task-st st-${i.status}`}>{ITEM_STATUS[i.status]}</span>
                <b>{i.section_name || `قسم ${i.section_id}`}</b>
                {i.reason && <span className="small">{i.reason}</span>}
                {i.attempt > 1 && <span className="muted small">المحاولة {i.attempt}</span>}
                {i.result && ['confirmed', 'checking', 'closed'].includes(i.status) && <span className="muted small">{i.result}</span>}
                <span className="muted small">{ago(i.created_at)}</span>
              </li>
            ))}
          </ul>
        </>
      ))}
      {list.data && list.data.length > 0 && (
        <>
          <h3>مهام عامة</h3>
          <ul className="sku-tasks">
            {list.data.map((t) => (
              <li key={t.id}>
                <span className={`badge task-st st-${t.status}`}>{TASK_STATUS[t.status]}</span>
                <b>{t.type}</b>
                <span className="muted">{t.from_name} ← {t.to_name}</span>
                {t.qty && <span>الكمية {t.qty}</span>}
                {t.hold_reason && <span className="badge badge-hold">انتظار: {t.hold_reason}</span>}
                <span className="muted small">{ago(t.created_at)}</span>
              </li>
            ))}
          </ul>
        </>
      )}
    </section>
  )
}
