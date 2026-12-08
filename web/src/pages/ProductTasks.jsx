import { teamTasksForSku } from '@api'
import { useLoad, ErrorBox, Empty, can } from '../ui.jsx'
import { TASK_STATUS, ago } from '../lib/team.js'
import './TeamTasks.css'

// Product page: the team's tasks on this SKU, and a shortcut to send a new one
export default function ProductTasks({ sku, profile }) {
  const list = useLoad(() => teamTasksForSku(sku), [sku])
  return (
    <section className="card">
      <div className="section-head">
        <h2>مهام الفريق على المنتج ده</h2>
        {can(profile, 'team_send') && <a className="btn btn-sm" href={`#/team/all?new=${encodeURIComponent(sku)}`}>+ مهمة على المنتج ده</a>}
      </div>
      {list.error && <ErrorBox error={list.error} onRetry={list.reload} />}
      {list.data && (list.data.length === 0 ? <Empty>مفيش مهام على المنتج ده.</Empty> : (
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
      ))}
    </section>
  )
}
