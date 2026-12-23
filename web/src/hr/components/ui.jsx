import React, { useEffect, useState } from 'react';
import { STATUS_LABELS, REQUEST_LABELS, permHours, hoursLabel } from '../lib/engine.js';
import { dayLabel, timeLabel, num } from '../lib/format.js';

export function Modal({ title, onClose, children }) {
  useEffect(() => { const k = (e) => e.key === 'Escape' && onClose(); window.addEventListener('keydown', k); return () => window.removeEventListener('keydown', k); }, [onClose]);
  return (
    <div className="modal-bg" onMouseDown={(e) => e.target === e.currentTarget && onClose()}>
      <div className="modal" role="dialog" aria-label={title}>
        <div className="between"><h2>{title}</h2><button className="btn sm" onClick={onClose} aria-label="قفل">✕</button></div>
        {children}
      </div>
    </div>
  );
}

let toastSet = null;
export function toast(msg) { toastSet && toastSet(msg); }
export function Toaster() {
  const [m, setM] = useState(null);
  useEffect(() => { toastSet = (x) => { setM(x); setTimeout(() => setM(null), 3000); }; return () => { toastSet = null; }; }, []);
  return m ? <div className="toast" role="status">{m}</div> : null;
}

const STATUS_CHIP = { present: 'c-green', absent: 'c-red', leave: 'c-blue', sick: 'c-blue', unpaid: 'c-amber', mission: 'c-purple', off: 'c-gray', holiday: 'c-gray', future: 'c-gray', before_hire: 'c-gray', today: 'c-gray', no_punch: 'c-gray' };
export function DayStatus({ d }) {
  let cls = STATUS_CHIP[d.status] || 'c-gray'; let label = STATUS_LABELS[d.status];
  if (d.status === 'present' && d.lateMin && !d.flags.includes('في السماح')) { cls = 'c-amber'; label = `متأخر ${d.lateMin} د`; }
  if (d.status === 'present' && d.flags.includes('بصمة ناقصة')) { cls = 'c-purple'; label = 'بصمة ناقصة'; }
  if (d.exception) { cls = 'c-blue'; label = 'استثناء'; }
  return <span className={`chip ${cls}`}>{label}</span>;
}
export function dayEffect(d) {
  const parts = [];
  if (d.balanceDays) parts.push(`${num(d.balanceDays)} من الرصيد`);
  const ded = d.deductDays + d.permissionDays;
  if (ded) parts.push(`خصم ${num(ded)} يوم`);
  if (d.penaltyDays) parts.push(`جزاء ${num(d.penaltyDays)} يوم`);
  return parts.join(' + ');
}

export function DaysTable({ days, onDay, action = null }) {
  const shown = days.filter((d) => d.status !== 'future').slice().reverse();
  if (!shown.length) return <div className="empty">مفيش أيام لسه في الفترة دي</div>;
  return (
    <div className="scroll">
      <table className="t">
        <thead><tr><th scope="col">اليوم</th><th scope="col">حضور</th><th scope="col">انصراف</th><th scope="col">الحالة</th><th scope="col">الأثر</th><th scope="col">ملاحظات</th>{action && <th scope="col"></th>}</tr></thead>
        <tbody>
          {shown.map((d) => (
            <tr key={d.date} className={onDay ? 'click' : ''} onClick={onDay ? () => onDay(d) : undefined}>
              <th scope="row" style={{ fontWeight: 600 }}>{dayLabel(d.date)}</th>
              <td>{timeLabel(d.in)}</td><td>{timeLabel(d.out)}</td>
              <td><DayStatus d={d} /></td>
              <td className={d.deductDays || d.penaltyDays || d.permissionDays ? 'red' : 'muted'}>{dayEffect(d) || '—'}</td>
              <td className="muted">{[d.note, ...d.flags.filter((f) => f !== 'في السماح')].filter(Boolean).join(' · ')}</td>
              {action && <td>{action(d)}</td>}
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}

const REQ_CHIP = { pending: ['c-amber', 'مستني الموافقة'], approved: ['c-green', 'اتوافق'], rejected: ['c-red', 'اترفض'], cancelled: ['c-gray', 'اتلغى'] };
export function ReqStatus({ r }) {
  const [c, l] = REQ_CHIP[r.status];
  return <span className={`chip ${c}`}>{r.is_exception && r.status === 'approved' ? 'اتوافق كاستثناء' : l}</span>;
}
export function reqWhen(r) {
  if (r.type === 'half') return `${dayLabel(r.start_date)} · ${r.half === 'first' ? 'أول النهار (هييجي في نص اليوم)' : 'آخر النهار (هيمشي في نص اليوم)'}`;
  if (['late', 'early'].includes(r.type)) return `${dayLabel(r.start_date)}${r.at_time ? ' · ' + timeLabel(+r.at_time.slice(0, 2) * 60 + +r.at_time.slice(3, 5)) : ''}${r.minutes ? ` · ${hoursLabel(permHours(r.minutes))}` : ''}`;
  if (r.start_date === r.end_date) return dayLabel(r.start_date);
  return `من ${dayLabel(r.start_date)} لـ ${dayLabel(r.end_date)}`;
}
export const reqTitle = (r) => REQUEST_LABELS[r.type];

export function Loading() { return <div className="empty">بيحمّل…</div>; }
export function ErrorBox({ error }) { return error ? <div className="err">{String(error.message || error)}</div> : null; }
