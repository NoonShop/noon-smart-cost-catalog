import React, { useEffect, useState } from 'react';
import { supabase } from '../lib/supabase.js';
import { Loading } from '../components/ui.jsx';

// التطبيق ← «مهامي»: المهام المفتوحة عليا (عرض بس). التنفيذ والتسليم من الموقع.
const ST = { new: ['جديدة', 'c-blue'], doing: ['شغال عليها', 'c-amber'], review: ['للمراجعة', 'c-gray'], todo: ['جديد', 'c-blue'], hold: ['انتظار', 'c-gray'] };
const when = (v) => new Date(v).toLocaleString('ar-EG', { weekday: 'short', day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit' });

function Row({ title, sub, note, x }) {
  const held = !!x.hold_reason || x.status === 'hold';
  const late = !held && x.status !== 'review' && x.due_at && new Date(x.due_at) < new Date();
  const [label, cls] = held ? ST.hold : ST[x.status] || [x.status, 'c-gray'];
  return (
    <div className="card" style={{ gap: 6 }}>
      <div className="between" style={{ alignItems: 'flex-start', gap: 8 }}>
        <b style={{ overflowWrap: 'anywhere' }}>{title}</b>
        <span style={{ display: 'flex', gap: 4, flexShrink: 0 }}>{x.urgent && <span className="chip c-red">عاجل</span>}<span className={`chip ${cls}`}>{label}</span></span>
      </div>
      {sub && <div className="muted small">{sub}</div>}
      {note && <div style={{ overflowWrap: 'anywhere', whiteSpace: 'pre-line' }}>{note}</div>}
      {held && x.hold_reason && <div className="muted small">سبب الانتظار: {x.hold_reason}</div>}
      {x.returned && <div className="amber small">راجعة لك تتعدّل</div>}
      {x.due_at && <div className={`small ${late ? 'red' : 'muted'}`}>{late ? 'متأخرة، كان ميعادها' : 'ميعادها'} {when(x.due_at)}</div>}
    </div>
  );
}

export default function MyTasks() {
  const [d, setD] = useState(null);
  useEffect(() => { supabase.rpc('hr_my_work').then(({ data, error }) => setD(error ? { error: true } : data || {}), () => setD({ error: true })); }, []);
  if (!d) return <Loading />;
  const tasks = d.tasks || []; const work = d.work || [];
  return (
    <div className="page narrow form-page">
      <div className="between"><h1>مهامي</h1><a className="btn sm" href="#/hr/me">رجوع لصفحتي</a></div>
      {d.error && <div className="card red">المهام ماتحمّلتش. اقفل الصفحة وافتحها تاني.</div>}
      {!d.error && !tasks.length && !work.length && <div className="card"><div className="empty">مفيش مهام مفتوحة عليك 👌</div></div>}
      {tasks.map((t) => <Row key={`t${t.id}`} title={t.type} sub={t.from ? `من ${t.from}` : null} note={t.note} x={t} />)}
      {work.length > 0 && <h3>شغل الأقسام</h3>}
      {work.map((w) => <Row key={`w${w.id}`} title={w.name || w.sku} sub={`${w.section} · ${w.sku}`} note={w.reason} x={w} />)}
      {(tasks.length > 0 || work.length > 0) && <div className="muted small">عشان تنفّذ المهمة أو تسلّمها، ادخل على الموقع من المتصفح.</div>}
    </div>
  );
}
