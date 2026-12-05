// Growth and stagnation of each product (database 0028; owner rules — project doc 06).
// Codes come from the database; labels / colours / meaning are only here.

export const GROWTH = {
  strong_growth: { label: 'نمو قوي', tone: 'ok', icon: '🚀', rule: '+50% أو أكتر عن الـ 30 يوم اللي قبلها' },
  growth: { label: 'نمو', tone: 'ok', icon: '📈', rule: 'من +15% لأقل من +50%' },
  stable: { label: 'مستقر', tone: 'muted', icon: '➖', rule: 'من +5% لأقل من +15%' },
  unstable: { label: 'غير مستقر', tone: 'warn', icon: '〰️', rule: 'من 0% لأقل من +5%' },
  decline: { label: 'تراجع', tone: 'warn', icon: '📉', rule: 'نقص لحد 50%' },
  strong_decline: { label: 'تراجع قوي', tone: 'bad', icon: '🔻', rule: 'نقص أكتر من 50%' },
  started: { label: 'بدأ يبيع', tone: 'ok', icon: '🆕', rule: 'الـ 30 يوم اللي قبل صفر، والأخيرة فيها مبيعات' },
  resumed: { label: 'باع بعد توقف', tone: 'ok', icon: '🔁', rule: 'فضل 30 يوم أو أكتر من غير بيع، وبعدين رجع باع' },
  stopped: { label: 'وقف بيع', tone: 'bad', icon: '⛔', rule: 'الـ 30 يوم اللي قبل فيها مبيعات، والأخيرة صفر' },
  out_of_stock: { label: 'نفد المخزون', tone: 'muted', icon: '📦', rule: 'المبيعات قلّت أو وقفت والمخزون صفر — مش تراجع' },
  no_sales: { label: 'مافيش مبيعات', tone: 'muted', icon: '·', rule: 'مفيش بيع في الـ 60 يوم' },
}

export const STAG = {
  high: { label: 'ركود عالي', tone: 'bad', icon: '🔴' },
  medium: { label: 'ركود متوسط', tone: 'warn', icon: '🟠' },
  mild: { label: 'ركود بسيط', tone: 'warn', icon: '🟡' },
  resumed: { label: 'باع بعد توقف', tone: 'ok', icon: '🔁' },
  good: { label: 'حركة جيدة', tone: 'ok', icon: '✅' },
  recent: { label: 'وارد حديثًا', tone: 'muted', icon: '🕒' },
  no_stock: { label: 'مافيش مخزون', tone: 'muted', icon: '📦' },
  no_transfer: { label: 'مايتحكمش عليه', tone: 'muted', icon: '❔', why: 'مفيش تحويل وارد متسجل في Odoo' },
  no_barcode: { label: 'مايتحكمش عليه', tone: 'muted', icon: '❔', why: 'مفيش باركود يربطه بتحويلات Odoo' },
}

// catalog filters (database search_products 0029): a status or a group
export const GROWTH_FILTER = {
  growing: 'بينمو (نمو أو نمو قوي)', declining: 'بيتراجع (تراجع / قوي / وقف بيع)',
  ...Object.fromEntries(Object.entries(GROWTH).map(([k, v]) => [k, v.label])),
}
export const STAG_FILTER = {
  stagnant: 'راكد (بسيط / متوسط / عالي)', high: 'ركود عالي', medium: 'ركود متوسط', mild: 'ركود بسيط',
  resumed: 'باع بعد توقف', good: 'حركة جيدة', recent: 'وارد حديثًا', no_stock: 'مافيش مخزون',
  not_assessable: 'مايتحكمش عليه (مفيش تحويل أو باركود)',
}

export const growthText = (p) => (p.growth_pct === null || p.growth_pct === undefined ? '' : `${Number(p.growth_pct) > 0 ? '+' : ''}${Number(p.growth_pct).toFixed(0)}%`)
