import React, { useMemo, useState } from 'react';
import { employeePeriod } from '../lib/data.js';
import { periodFor, periodByKey } from '../lib/engine.js';
import { AppealButton } from '../components/DayActions.jsx';
import { DaysTable } from '../components/ui.jsx';
import PeriodPicker from '../components/PeriodPicker.jsx';

export default function MyAttendance({ me, ctx, reload }) {
  const cur = periodFor(ctx.today, ctx.settings.payroll_start_day).key;
  const [key, setKey] = useState(cur);
  const data = useMemo(() => employeePeriod(ctx, me, periodByKey(key, ctx.settings.payroll_start_day)), [ctx, me, key]);
  return (
    <div className="page narrow">
      <div className="between"><h1>حضوري</h1><PeriodPicker value={key} onChange={setKey} startDay={ctx.settings.payroll_start_day} max={cur} /></div>
      {key < ctx.since.slice(0, 7) && <div className="muted">الفترة دي قبل أول بيانات متحملة.</div>}
      <div className="muted small">لو فيه يوم مش مظبوط (نسيت تبصم مثلاً)، دوس «اعترض» واكتب السبب.</div>
      <div className="card flat"><DaysTable days={data.days} action={(d) => <AppealButton d={d} ctx={ctx} emp={me} reload={reload} />} /></div>
    </div>
  );
}
