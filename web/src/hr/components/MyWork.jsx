import React, { useEffect, useState } from 'react';
import { supabase } from '../lib/supabase.js';
import { isApp } from '../../lib/app.js';

// صفحتي ← «شغلي»: الـ KPI بتاعي (الرقم الإجمالي بس) والمهام المفتوحة. التفاصيل في «مهام الفريق».
export default function MyWork() {
  const [kpi, setKpi] = useState(null); const [work, setWork] = useState(null);
  useEffect(() => {
    supabase.rpc('team_kpi_me').then(({ data }) => setKpi(data || false), () => setKpi(false));
    supabase.rpc('hr_my_work').then(({ data }) => setWork(data || false), () => setWork(false));
  }, []);
  const score = kpi?.month?.score != null ? Math.round(Number(kpi.month.score)) : null;
  const tasks = work?.tasks || []; const items = work?.items || [];
  const openItems = items.reduce((s, x) => s + Number(x.n || 0), 0);
  if (kpi === null && work === null) return null;
  if (score == null && !tasks.length && !openItems) return null;
  const color = score == null ? '#7A8580' : score >= 80 ? '#1E8E5A' : score >= 60 ? '#B7791F' : '#B3261E';
  return (
    <div className="card">
      <div className="between"><h3>شغلي</h3>{!isApp() && <a className="btn sm" href="#/team/me">التفاصيل</a>}</div>
      <div className="between" style={{ flexWrap: 'wrap', gap: 12 }}>
        {score != null && (
          <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
            <div style={{ width: 64, height: 64, borderRadius: '50%', display: 'grid', placeItems: 'center', fontWeight: 800, fontSize: 20, color,
              background: `conic-gradient(${color} ${score * 3.6}deg, #EEF0ED 0)` }}>
              <span style={{ background: '#fff', borderRadius: '50%', width: 50, height: 50, display: 'grid', placeItems: 'center' }}>{score}%</span>
            </div>
            <div><div className="bold">الـ KPI بتاعك الشهر ده</div><div className="muted small">{score >= 80 ? 'ممتاز، كمّل كده' : score >= 60 ? 'كويس، وفيه مكان تتحسن' : 'محتاج تركيز أكتر'}</div></div>
          </div>
        )}
        <a className="stack" style={{ gap: 2, color: 'inherit', textDecoration: 'none' }} href={isApp() ? '#/hr/my-tasks' : '#/team/mine'}>
          <span><b>{tasks.length}</b> مهمة مفتوحة{tasks.some((t) => t.urgent) ? <span className="chip c-red" style={{ marginInlineStart: 6 }}>فيها عاجل</span> : null}</span>
          {openItems > 0 && <span><b>{openItems}</b> بند عليك: <span className="muted small">{items.map((x) => `${x.section} (${x.n})`).join('، ')}</span></span>}
          {(tasks.length > 0 || openItems > 0) && <span className="small" style={{ color: '#0B3D2E', fontWeight: 700 }}>افتح مهامي ‹</span>}
        </a>
      </div>
    </div>
  );
}
