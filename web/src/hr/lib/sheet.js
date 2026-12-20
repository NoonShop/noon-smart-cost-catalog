// بيقرا شيت البصمة بنفس مكتبات الموقع: read-excel-file للـ xlsx و papaparse للـ csv

const pad = (n) => String(n).padStart(2, '0');
const ID_RE = /^(ac-?no\.?|no\.?|id|user ?id|userid|enroll ?(no|number)?|emp(loyee)?[ _]?(id|no|code)|pin|badge|person ?id|رقم|كود|الكود|رقم الموظف|الرقم|رقم البصمة)$/i;
const DT_RE = /^(date ?time|datetime|time|check ?time|checktime|punch ?time|التاريخ والوقت|الوقت والتاريخ|وقت البصمة|الوقت)$/i;
const D_RE = /^(date|التاريخ|اليوم)$/i;
const T_RE = /^(time|الوقت|الساعة)$/i;
const IN_RE = /^(clock ?in|check ?in|in|on ?duty|دخول|حضور|الحضور|وقت الحضور)$/i;
const OUT_RE = /^(clock ?out|check ?out|out|off ?duty|خروج|انصراف|الانصراف|وقت الانصراف)$/i;

// بيحوّل أي قيمة تاريخ/وقت لـ YYYY-MM-DDTHH:MM:SS
export function toStamp(v, order = 'ymd', dateOnly = null) {
  if (v == null || v === '') return null;
  // read-excel-file بيرجّع التاريخ والوقت زي ما هم مكتوبين في الشيت (بتوقيت UTC)، فبنقرا أجزاءه UTC
  if (v instanceof Date && !isNaN(v)) {
    if (v.getUTCFullYear() < 1901 && dateOnly) return `${dateOnly}T${pad(v.getUTCHours())}:${pad(v.getUTCMinutes())}:${pad(v.getUTCSeconds())}`;
    return `${v.getUTCFullYear()}-${pad(v.getUTCMonth() + 1)}-${pad(v.getUTCDate())}T${pad(v.getUTCHours())}:${pad(v.getUTCMinutes())}:${pad(v.getUTCSeconds())}`;
  }
  if (typeof v === 'number') {   // رقم تاريخ Excel (أيام من 30 ديسمبر 1899)
    const d = new Date(Math.round((v - 25569) * 86400) * 1000);
    if (v < 1 && dateOnly) return `${dateOnly}T${pad(d.getUTCHours())}:${pad(d.getUTCMinutes())}:${pad(d.getUTCSeconds())}`;
    return toStamp(d);
  }
  const s = String(v).trim().replace(/[٠-٩]/g, (d) => '٠١٢٣٤٥٦٧٨٩'.indexOf(d)).replace(/\s+/g, ' ');
  const tm = s.match(/(\d{1,2}):(\d{2})(?::(\d{2}))?\s*(am|pm|ص|م)?/i);
  let H = tm ? +tm[1] : 0; const M = tm ? +tm[2] : 0; const S = tm && tm[3] ? +tm[3] : 0;
  if (tm && tm[4]) { const pm = /pm|م/i.test(tm[4]); if (pm && H < 12) H += 12; if (!pm && H === 12) H = 0; }
  const time = `${pad(H)}:${pad(M)}:${pad(S)}`;
  let dm = s.match(/(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})/);
  if (dm) return `${dm[1]}-${pad(dm[2])}-${pad(dm[3])}T${time}`;
  dm = s.match(/(\d{1,2})[-/.](\d{1,2})[-/.](\d{2,4})/);
  if (dm) {
    const y = dm[3].length === 2 ? '20' + dm[3] : dm[3];
    const [m, d] = order === 'dmy' ? [dm[2], dm[1]] : [dm[1], dm[2]];
    return `${y}-${pad(m)}-${pad(d)}T${time}`;
  }
  if (tm && dateOnly) return `${dateOnly}T${time}`;
  return null;
}

// نص ملف attlog.dat من الـ USB
function parseDat(text, order) {
  const out = [];
  for (const line of text.split(/\r?\n/)) {
    const parts = line.trim().split(/\t+|\s{2,}|\s(?=\d{4}-)/).filter(Boolean);
    if (parts.length < 2) continue;
    const id = parts[0].trim();
    const rest = parts.slice(1).join(' ');
    const ts = toStamp(rest, order);
    if (id && ts) out.push({ device_user_id: id, punched_at: ts });
  }
  return out;
}

export async function parseFile(file, order = 'ymd') {
  const name = file.name.toLowerCase();
  if (name.endsWith('.dat') || name.endsWith('.txt')) return { rows: parseDat(await file.text(), order), how: 'ملف البصمة (dat)' };
  let grids;
  if (name.endsWith('.csv')) {
    const { default: Papa } = await import('papaparse');
    grids = [await new Promise((resolve, reject) => Papa.parse(file, { skipEmptyLines: 'greedy', complete: (r) => resolve(r.data), error: reject }))];
  } else if (name.endsWith('.xlsx')) {
    const { readSheet } = await import('read-excel-file/browser');
    grids = [await readSheet(file)];
  } else {
    throw new Error('نوع الملف مش مدعوم. استخدم xlsx أو csv أو ملف attlog.dat من الجهاز (لو الشيت xls قديم، افتحه في Excel واحفظه xlsx)');
  }
  const all = [];
  let how = '';
  for (const raw of grids) {
    const grid = raw.map((row) => row.map((c) => (c === null || c === undefined ? '' : c)));
    for (let h = 0; h < Math.min(grid.length, 15); h++) {
      const head = grid[h].map((x) => String(x).trim());
      const iId = head.findIndex((x) => ID_RE.test(x));
      if (iId < 0) continue;
      const iDt = head.findIndex((x) => DT_RE.test(x));
      const iD = head.findIndex((x) => D_RE.test(x));
      const iT = head.findIndex((x) => T_RE.test(x));
      const iIn = head.findIndex((x) => IN_RE.test(x));
      const iOut = head.findIndex((x) => OUT_RE.test(x));
      for (const r of grid.slice(h + 1)) {
        const id = String(r[iId] ?? '').trim().replace(/\.0$/, '');
        if (!id) continue;
        if (iD >= 0 && (iIn >= 0 || iOut >= 0)) {
          const d = toStamp(r[iD], order)?.slice(0, 10);
          for (const i of [iIn, iOut]) if (i >= 0 && r[i] !== '') { const ts = toStamp(r[i], order, d); if (ts) all.push({ device_user_id: id, punched_at: ts }); }
          how = 'شيت حضور وانصراف';
        } else if (iD >= 0 && iT >= 0 && iD !== iT) {
          const d = toStamp(r[iD], order)?.slice(0, 10);
          const ts = toStamp(r[iT], order, d); if (ts) all.push({ device_user_id: id, punched_at: ts });
          how = 'شيت تاريخ ووقت';
        } else if (iDt >= 0 || iD >= 0) {
          const ts = toStamp(r[iDt >= 0 ? iDt : iD], order); if (ts) all.push({ device_user_id: id, punched_at: ts });
          how = 'شيت بصمات';
        }
      }
      break;
    }
  }
  return { rows: all, how };
}
