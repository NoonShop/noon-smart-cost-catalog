export const money = (n) => (n == null || isNaN(n) ? '—' : Math.round(n).toLocaleString('en-US'));
export const num = (n) => (Math.round(n * 100) / 100).toString();
const DAYS = ['الأحد', 'الاتنين', 'التلات', 'الأربع', 'الخميس', 'الجمعة', 'السبت'];
const MONTHS = ['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];
export const WEEKDAYS = DAYS;
export function dayLabel(s, withName = true) {
  const [y, m, d] = s.split('-').map(Number);
  const wd = new Date(Date.UTC(y, m - 1, d)).getUTCDay();
  return `${withName ? DAYS[wd] + ' ' : ''}${d} ${MONTHS[m - 1]}`;
}
export function periodLabel(key) { const [y, m] = key.split('-').map(Number); return `${MONTHS[m - 1]} ${y}`; }
export function timeLabel(min) {
  if (min == null) return '—';
  let h = Math.floor(min / 60) % 24; const mm = String(min % 60).padStart(2, '0');
  const suf = h >= 12 ? 'م' : 'ص'; h = h % 12 || 12;
  return `${h}:${mm} ${suf}${min >= 1440 ? ' (بعد نص الليل)' : ''}`;
}
export function ago(ts) {
  if (!ts) return 'لسه ماوصلش';
  const m = Math.round((Date.now() - new Date(ts).getTime()) / 60000);
  if (m < 1) return 'دلوقتي'; if (m < 60) return `من ${m} دقيقة`;
  const h = Math.round(m / 60); if (h < 24) return `من ${h} ساعة`;
  return `من ${Math.round(h / 24)} يوم`;
}
