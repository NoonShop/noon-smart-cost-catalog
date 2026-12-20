// The manager's calculator ("حاسبة تسعير نون شوب"), same formula line for line — used on the product page to try
// other profit % / prices without saving. The saved base price comes from the database (same formula, migration 0025).

/** Calculator inputs from one product's pricing data (public.product_pricing). target: 0.15 = 15 %. */
export function paramsOf(j, { target, cost } = {}) {
  const s = j.settings || {}
  const n = (x) => (x === null || x === undefined || x === '' ? null : Number(x))
  return {
    cost: cost ?? n(j.cost), k: j.vat_exempt ? 1 : 1.15,
    r1: n(j.r1), lim: n(j.lim), r2: n(j.r2), portion: !!j.portion,
    contract: j.contract || null, u25: n(j.u25), o25: n(j.o25),
    target: target ?? n(s.target_pct) / 100,
    ads: n(s.ads_pct) / 100, oth: n(s.other_pct) / 100, off: n(s.offplatform_pct) / 100, ret: n(s.returns_pct) / 100,
    stor: n(s.extra_storage) || 0, credit: n(s.ad_credit_pct) / 100,
    flat: n(s.health_rate), homeRate: n(s.home_rate), homeFixed: n(s.home_fixed), v: s.fee_vat ? 1.15 : 1,
  }
}

// everything on the customer price S
export function calc(S, p) {
  const R = S / p.k
  const productVat = S - R
  const rate = p.contract === 'health' ? p.flat : p.contract === 'home' ? p.homeRate
    : ((p.lim !== null && S > p.lim) ? p.r2 : p.r1)
  const portion = !p.contract && p.portion
  const referral = portion ? Math.max(Math.min(S, p.lim) * p.r1 / 100 + Math.max(S - p.lim, 0) * p.r2 / 100, 1)
    : Math.max(S * rate / 100, 1)
  const fbn = p.contract === 'health' ? 0 : p.contract === 'home' ? p.homeFixed : (S < 25 ? p.u25 : p.o25)
  const noonFees = referral + fbn + p.stor
  const feeVat = noonFees * (p.v - 1)
  const adsAmt = R * p.ads * p.v
  const creditAmt = p.contract ? Math.min(adsAmt, S * p.credit * p.v) : 0
  const othAmt = R * p.oth * p.v
  const offAmt = R * p.off
  const retAmt = R * p.ret
  const profit = R - (p.cost + noonFees + feeVat + adsAmt - creditAmt + othAmt + offAmt + retAmt)
  return {
    S, R, productVat, rate: portion ? Math.round(referral / S * 1000) / 10 : rate, referral, fbn, stor: p.stor, feeVat,
    adsAmt, creditAmt, othAmt, offAmt, retAmt, profit, margin: R > 0 ? profit / R : -1,
    ok: R > 0 && profit >= p.target * R - 1e-9,
  }
}

/** Lowest customer price (cent) reaching the target — the calculator's solve(). */
export function solve(p) {
  if (!Number.isFinite(p.cost)) return null
  const max = Math.max(200, p.cost * 20 + 200)
  for (let c = 1; c <= max * 100; c++) {
    const r = calc(c / 100, p)
    if (r.ok) return r
  }
  return null
}

/** Nearest price ending in .45 or .95 that still reaches the target — the calculator's displayPrice(). */
export function displayPrice(S, p) {
  let base = Math.floor(S)
  for (let k = 0; k < 400; k++) {
    for (const f of [0.45, 0.95]) {
      const c = Math.round((base + f) * 100) / 100
      if (c >= S - 1e-9 && calc(c, p).ok) return c
    }
    base++
  }
  return S
}

// «بيخسر» = a margin under 1 % at the price (the owner's line, 2026-12-20); from 1 % up a product is fine.
// Same line in the database: app_private.loss_margin().
export const LOSS_MARGIN = 0.01
export const isLosing = (margin) => margin !== null && margin !== undefined && Number(margin) < LOSS_MARGIN
