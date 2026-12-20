import React from 'react';
import { shiftPeriodKey, periodByKey } from '../lib/engine.js';
import { periodLabel, dayLabel } from '../lib/format.js';

export default function PeriodPicker({ value, onChange, startDay, max }) {
  const p = periodByKey(value, startDay);
  const next = shiftPeriodKey(value, 1);
  return (
    <div style={{ display: 'flex', gap: 8, alignItems: 'center', flexWrap: 'wrap' }}>
      <button className="btn sm" onClick={() => onChange(shiftPeriodKey(value, -1))} aria-label="الفترة اللي قبلها">›</button>
      <div className="stack" style={{ gap: 0, textAlign: 'center', minWidth: 130 }}>
        <span className="bold">{periodLabel(value)}</span>
        <span className="muted small">{dayLabel(p.from, false)} – {dayLabel(p.to, false)}</span>
      </div>
      <button className="btn sm" disabled={max && next > max} onClick={() => onChange(next)} aria-label="الفترة اللي بعدها">‹</button>
    </div>
  );
}
