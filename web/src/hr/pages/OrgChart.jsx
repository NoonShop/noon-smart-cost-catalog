import React, { useState } from 'react';
import { supabase } from '../lib/supabase.js';
import { infoOf } from '../lib/info.js';
import { teamName } from '../lib/data.js';
import { toast } from '../components/ui.jsx';

// الهيكل من «المدير المباشر»: شجرة تنفع للموبايل والكمبيوتر
export default function OrgChart({ ctx, reload }) {
  const [edit, setEdit] = useState(false);
  const act = ctx.employees.filter((e) => e.active); const ids = new Set(act.map((e) => e.id));
  const boss = (e) => { const m = infoOf(ctx, e.id).manager_id; return m && ids.has(m) ? m : ''; };
  const kids = (id) => act.filter((e) => boss(e) === id); const tops = act.filter((e) => !boss(e)); const roots = tops.filter((e) => kids(e.id).length); const alone = tops.filter((e) => !kids(e.id).length);
  async function set(e, v) { const { error } = await supabase.from('hr_employee_info').upsert({ employee_id: e.id, manager_id: v || null }, { onConflict: 'employee_id' }); if (error) return toast(error.message); reload(); }
  const Node = ({ e }) => <li><a className="org-box" href={`#/hr/employee/${e.id}`}><b>{e.full_name}</b><span className="muted small">{[e.job_title, teamName(ctx, e.team_id)].filter(Boolean).join(' · ') || '—'}{kids(e.id).length ? ` · تحته ${kids(e.id).length}` : ''}</span></a>{kids(e.id).length > 0 && <ul>{kids(e.id).map((k) => <Node key={k.id} e={k} />)}</ul>}</li>;
  return (
    <div className="page">
      <div className="between"><h1>الهيكل الإداري</h1><button className="btn" onClick={() => setEdit(!edit)}>{edit ? 'خلصت' : 'حدد المديرين'}</button></div>
      {edit ? <div className="card"><div className="muted">اختار المدير المباشر لكل واحد.</div>{act.map((e) => <div key={e.id} className="between"><span><b>{e.full_name}</b> <span className="muted small">{e.job_title}</span></span>
        <select className="in" style={{ width: 200 }} aria-label={`مدير ${e.full_name}`} value={boss(e)} onChange={(x) => set(e, x.target.value)}><option value="">مالوش مدير</option>{act.filter((x) => x.id !== e.id).map((x) => <option key={x.id} value={x.id}>{x.full_name}</option>)}</select></div>)}</div>
        : <>{roots.length > 0 ? <div className="card"><ul className="org">{roots.map((e) => <Node key={e.id} e={e} />)}</ul></div> : <div className="card"><div className="empty">لسه المديرين مش متحددين. دوس «حدد المديرين».</div></div>}
          {roots.length > 0 && alone.length > 0 && <div className="card"><h3>لسه مالهمش مدير ({alone.length})</h3><div className="muted">{alone.map((e) => e.full_name).join('، ')}</div></div>}</>}
    </div>
  );
}
