// Data layer: every read/write of the app goes through here (Supabase / PostgREST).
// Writes call database functions that enforce roles and business rules.
import { createClient } from '@supabase/supabase-js'
import { SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY } from '../config.js'
import { REVIEW_STATUSES } from './format.js'

// Opened from an invitation email (or a copied invitation link)? Read before the client consumes the URL.
export const arrivedByInvite = typeof window !== 'undefined' && /type=(invite|magiclink)/.test(window.location.hash)

const sb = createClient(SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY, {
  auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true },
})

// شؤون الموظفين (web/src/hr) بتكلم الجداول بنفس الاتصال
export const supabaseClient = sb

// ------------------------------------------------------------------ Noon accounts (شوب، ستوركو، ميجا…)
// شوب lives in the database's public schema; every other account has a schema of its own holding its own copy of the
// catalog, the Noon data, the rules and the team (migration 0130). Odoo, HR, users and notifications are shared.
// A call goes to the chosen account's schema when that account has its own copy of the function / table, else to public.
const ACCT_KEY = 'noon.account.v1'
let acct = { code: 'shop', name_ar: 'شوب', schema_name: 'public' }
let own = { functions: new Set(), tables: new Set() }   // names that live in an account's own schema
try {
  const v = JSON.parse(localStorage.getItem(ACCT_KEY) || 'null')
  if (v?.code && v.schema_name && v.schema_name !== 'public' && Array.isArray(v.functions)) {
    acct = { code: v.code, name_ar: v.name_ar, schema_name: v.schema_name }
    own = { functions: new Set(v.functions), tables: new Set(v.tables || []) }
  }
} catch { /* private mode: شوب */ }

const onAccount = (kind, name) => acct.schema_name !== 'public' && own[kind].has(name)
const db = {
  rpc: (name, args, opts) => (onAccount('functions', name) ? sb.schema(acct.schema_name) : sb).rpc(name, args, opts),
  from: (table) => (onAccount('tables', table) ? sb.schema(acct.schema_name) : sb).from(table),
}

export function currentAccount() { return acct }

// the accounts this person may open (admins: all; شوب for everyone), and the one open now. A remembered account that
// was taken away (or switched off) falls back to شوب.
export async function myAccounts() {
  const list = check(await sb.rpc('my_accounts')) || []
  // the open account was taken away (or switched off), or شوب isn't given (0137): the first account this person has
  if (!list.some((a) => a.code === acct.code && a.ready)) {
    const first = list.find((a) => a.ready)
    if (first) { setAccount(first.schema_name === 'public' ? null : first); return { list, current: acct } }
    return { list, current: acct, none: true }
  }
  if (acct.code !== 'shop') {   // refresh the names (a migration may have added functions)
    const objs = check(await sb.rpc('account_objects'))
    remember(acct, objs)
    own = { functions: new Set(objs.functions), tables: new Set(objs.tables) }
  }
  return { list, current: acct }
}

function remember(a, objs) {
  try { localStorage.setItem(ACCT_KEY, JSON.stringify({ ...a, functions: objs.functions, tables: objs.tables })) } catch { /* private mode */ }
}

// open another account: every page starts over on it (nothing of the last account's pages is kept)
export async function setAccount(a, to = '') {
  if (!a || a.schema_name === 'public') {
    try { localStorage.removeItem(ACCT_KEY) } catch { /* */ }
  } else {
    remember(a, check(await sb.rpc('account_objects')))
  }
  try { sessionStorage.clear() } catch { /* */ }
  window.location.hash = `#/${to}`
  window.location.reload()
}

// «الكل مع بعض»: every account's dashboard figures (admins)
export async function accountsOverview() {
  return check(await sb.rpc('accounts_overview'))
}
// «متابعة الحساب» (0142): the open account's month, and every account side by side (admins)
export async function accountKpis(month) {
  return check(await sb.rpc('noon_account_kpis', { p_month: month }))
}
export async function accountsKpis(month) {
  return check(await sb.rpc('accounts_kpis', { p_month: month }))
}
// «مطابقة نون» (0143): stock and money at Noon, matched, for a month (admins)
export async function noonRecon(month) {
  return check(await sb.rpc('noon_recon', { p_month: month }))
}
export async function noonReconItems(month) {
  return check(await sb.rpc('noon_recon_items', { p_month: month }))
}
export async function setAccountAccess(profileId, codes) {
  return check(await sb.rpc('set_account_access', { p_profile: profileId, p_codes: codes }))
}
export async function accountAccess() {
  return check(await sb.from('account_access').select('profile_id, account_code'))
}

function check({ data, error, count }) {
  if (error) throw error
  return count !== undefined && count !== null ? { data, count } : data
}

// ------------------------------------------------------------------ auth
export const auth = {
  async session() {
    const { data, error } = await sb.auth.getSession()
    if (error) throw error
    return data.session
  },
  onChange(cb) {
    const { data } = sb.auth.onAuthStateChange((event, session) => cb(event, session))
    return () => data.subscription.unsubscribe()
  },
  async signIn(email, password) {
    // موظفين شؤون الموظفين بيدخلوا كمان بالكود أو رقم الموبايل
    if (!email.includes('@')) {
      const { data } = await db.rpc('hr_login_email', { identifier: email })
      if (!data) throw new Error('الكود أو رقم الموبايل مش متسجل، أو الحساب مش متفعّل')
      email = data
    }
    check(await sb.auth.signInWithPassword({ email, password }))
  },
  async signUp(email, password, fullName) {
    check(await sb.auth.signUp({
      email, password, options: { data: { full_name: fullName }, emailRedirectTo: window.location.origin },
    }))
  },
  async signOut() {
    await sb.auth.signOut()
  },
  async resetPassword(email) {
    check(await sb.auth.resetPasswordForEmail(email, { redirectTo: window.location.origin }))
  },
  async updatePassword(password) {
    check(await sb.auth.updateUser({ password }))
  },
}

// شؤون الموظفين: يشوف الصفحات؟ وليه سجل موظف؟
export async function hrAccess() {
  return check(await db.rpc('hr_access'))
}

export async function myProfile(userId) {
  return check(await db.from('profiles').select('*').eq('id', userId).maybeSingle())
}

// ------------------------------------------------------------------ dashboard
export async function dashboardStats() {
  return check(await db.rpc('dashboard_stats'))
}
export async function statusCounts() {
  return check(await db.rpc('status_counts'))
}
export async function recentCostRuns(limit = 5) {
  return check(await db.from('cost_runs').select('*').order('id', { ascending: false }).limit(limit))
}
export async function recentImports(limit = 5) {
  return check(await db.from('import_runs').select('*').order('id', { ascending: false }).limit(limit))
}

// ------------------------------------------------------------------ sync from Odoo
// Whole-catalog runs/requests only (single-product ones have their own status on the product page)
export async function syncStatus() {
  const [run, request] = await Promise.all([
    db.from('cost_runs').select('*').is('scope_sku', null).order('id', { ascending: false }).limit(1),
    db.from('sync_requests').select('*').is('target_sku', null).order('id', { ascending: false }).limit(1),
  ])
  if (run.error) throw run.error
  if (request.error) throw request.error
  return { lastRun: run.data[0] || null, lastRequest: request.data[0] || null }
}
export async function productSyncStatus(sku) {
  const [run, request] = await Promise.all([
    db.from('cost_runs').select('*').eq('scope_sku', sku).order('id', { ascending: false }).limit(1),
    db.from('sync_requests').select('*').eq('target_sku', sku).order('id', { ascending: false }).limit(1),
  ])
  if (run.error) throw run.error
  if (request.error) throw request.error
  const lastRun = run.data[0] || null
  let result = null
  if (lastRun && lastRun.status !== 'running') {
    result = check(await db.from('cost_run_results').select('outcome,result,reason')
      .eq('cost_run_id', lastRun.id).eq('sku', sku).maybeSingle())
  }
  return { lastRun, lastRequest: request.data[0] || null, result }
}
// sku given → that product only; no sku → whole catalog
export async function requestSync(sku) {
  const { data, error } = await sb.functions.invoke('sync-odoo', { method: 'POST', body: sku ? { sku, account: acct.code } : { account: acct.code } })
  if (error) {
    let message = error.message
    try { message = (await error.context.json()).message || message } catch { /* keep default */ }
    throw new Error(message)
  }
  return data
}

// ------------------------------------------------------------------ Noon team tools (0039)
export async function restockList(all = false) {
  return check(await db.rpc('restock_list', { p_all: all }))
}
export async function noonInventory(days = 90) {
  return check(await db.rpc('noon_inventory', { p_days: days }))
}
export async function noonShortage() {
  return check(await db.rpc('noon_shortage'))
}
export async function adCandidates() {
  return check(await db.rpc('ad_candidates'))
}
export async function noonToolSettings() {
  return check(await db.rpc('noon_tool_settings'))
}
export async function setNoonToolSettings(key, value) {
  return check(await db.rpc('set_noon_tool_settings', { p_key: key, p_value: value }))
}

// ------------------------------------------------------------------ manager overview (0048)
export async function managerOverview() {
  return check(await db.rpc('manager_overview'))
}

// ------------------------------------------------------------------ commerce tools (0047)
// rule: { min_margin, max_discount } for this check only; leave it out to use the saved rule (0091)
export async function campaignCheck(rows, rule = null) {
  const args = { p_rows: rows }
  if (rule) { args.p_min_margin = rule.min_margin; args.p_max_discount = rule.max_discount ?? null }
  return check(await db.rpc('campaign_check', args))
}
export async function campaignRule() {
  return check(await db.rpc('campaign_rule'))
}
export async function setCampaignRule(minMargin, maxDiscount) {
  return check(await db.rpc('set_campaign_rule', { p_min_margin: minMargin, p_max_discount: maxDiscount ?? null }))
}
export async function liquidationList() {
  return check(await db.rpc('liquidation_list'))
}
export async function newProductsFollowup(days = 14) {
  return check(await db.rpc('new_products_followup', { p_days: days }))
}
export async function productProfit(days = 30) {
  return check(await db.rpc('product_profit', { p_days: days }))
}
export async function returnsReport(days = 90) {
  return check(await db.rpc('returns_report', { p_days: days }))
}
export async function costAlerts(days = 90) {
  return check(await db.rpc('cost_alerts', { p_days: days }))
}
export async function expiryList(days = 3650) {
  return check(await db.rpc('expiry_list', { p_days: days }))
}
export async function addProductExpiry(rows) {
  return check(await db.rpc('add_product_expiry', { p_rows: rows }))
}
export async function deleteProductExpiry(id) {
  return check(await db.rpc('delete_product_expiry', { p_id: id }))
}

// ------------------------------------------------------------------ team tasks (0042)
export async function teamMembers() {
  return check(await db.rpc('team_task_members'))
}
export async function teamTasks(days = 30) {
  return check(await db.rpc('team_tasks_list', { p_days: days }))
}
export async function teamTasksForSku(sku) {
  return check(await db.rpc('team_tasks_for_sku', { p_sku: sku }))
}
export async function teamActivity(days = 14) {
  return check(await db.rpc('team_activity', { p_days: days }))
}
export async function createTeamTask({ to, type, items, note = null, urgent = false, due = null, sendAt = null }) {
  return check(await db.rpc('create_team_task', { p_to: to, p_type: type, p_items: items, p_note: note, p_urgent: urgent, p_due: due, p_send_at: sendAt }))
}
export async function teamTaskAction(id, action, body = null, to = null) {
  return check(await db.rpc('team_task_action', { p_id: id, p_action: action, p_body: body, p_to: to }))
}
export async function teamTasksBetween(from, to) {
  return check(await db.rpc('team_tasks_between', { p_from: from, p_to: to }))
}
export async function teamActivityRange(from, to) {
  return check(await db.rpc('team_activity_range', { p_from: from, p_to: to }))
}
export async function setTeamCapacity(userId, capacity) {
  return check(await db.rpc('set_team_capacity', { p_user: userId, p_capacity: capacity }))
}
// ------------------------------------------------------------------ sales for any period, pinned costs (0052)
export async function noonProductSales(sku, from, to) {
  return check(await db.rpc('noon_product_sales', { p_sku: sku, p_from: from, p_to: to }))
}
// the same period's money and returns, read like «صافي الربح» (0123): settled pieces, Noon's fees, refunds, net (managers)
export async function noonProductMoney(sku, from, to) {
  return check(await db.rpc('noon_product_money', { p_sku: sku, p_from: from, p_to: to }))
}
// «فحص المنتجات»: what's wrong with each of these products (codes: Noon SKU, partner SKU or barcode; database 0055)
export async function productsCheck(codes) {
  return check(await db.rpc('products_check', { p_codes: codes }))
}
// the same check over the whole catalog (0074) — what «فحص المنتجات» opens on
// the whole-catalog check is kept after each sync (0089), so this is one quick read
export async function productsCheckAll() {
  return check(await db.rpc('products_check_all'))
}
// «فحص المنتجات» rules (database 0056/0057): everyone reads, the admin changes them
export async function checkRules() { return check(await db.rpc('check_rules')) }
export async function saveCheckRules(values) { return check(await db.rpc('check_rules_save', { p_values: values })) }
// pieces from the product name (0056): unclear ones to review, ones set from the name, decisions, pin / release
export async function packQtyList() { return check(await db.rpc('pack_qty_list')) }
export async function packQtyDecide(ids, action, qty = null) { return check(await db.rpc('pack_qty_decide', { p_ids: ids, p_action: action, p_qty: qty })) }
export async function packQtyScan() { return check(await db.rpc('pack_qty_scan')) }
export async function unpinQuantity(sku) { return check(await db.rpc('product_quantity_unpin', { p_sku: sku })) }
// sales for a period, many products at once: the last N days of Noon's data (0057) or a date range (0056)
export async function salesForPeriod(skus, period) {
  if (!skus.length) return { from: null, to: null, rows: {} }
  if (period.days) return check(await db.rpc('products_sales_days', { p_skus: skus, p_days: period.days }))
  const rows = check(await db.rpc('products_sales_range', { p_skus: skus, p_from: period.from, p_to: period.to })) || []
  return { from: period.from, to: period.to, rows: Object.fromEntries(rows.map((r) => [r.sku, r])) }
}
// the dashboard's «آخر التحديثات»: everything that ran in the last hours, on lanes (database 0054)
export async function activityTimeline(hours = 24) {
  return check(await db.rpc('activity_timeline', { p_hours: hours }))
}
export async function systemHealth() {
  return check(await db.rpc('system_health'))
}
export async function runJob(job) {
  const { data, error } = await sb.functions.invoke('run-job', { method: 'POST', body: { job, account: acct.code } })
  if (error) {
    let message = error.message
    try { message = (await error.context.json()).message || message } catch { /* keep default */ }
    throw new Error(message)
  }
  return data
}
export async function storeDaily(days = 60) {
  return check(await db.rpc('store_daily', { p_days: days }))
}
export async function pinnedCosts() {
  return check(await db.rpc('pinned_costs'))
}
// ------------------------------------------------------------------ notifications (0051)
export async function notifyList() {
  return check(await db.rpc('notify_list'))
}
export async function notifySeen(ids = null) {
  return check(await db.rpc('notify_seen', { p_ids: ids }))
}
export async function notifySettings() {
  return check(await db.rpc('notify_settings'))
}
export async function notifyTypeSave(code, { timing = null, email = null, active = null, params = null }) {
  return check(await db.rpc('notify_type_save', { p_code: code, p_timing: timing, p_email: email, p_active: active, p_params: params }))
}
export async function notifyMute(code, mute) {
  return check(await db.rpc('notify_mute', { p_code: code, p_mute: mute }))
}
// ------------------------------------------------------------------ work items by section (0050)
export async function teamSectionsInfo() {
  return check(await db.rpc('team_sections_info'))
}
export async function teamItems(days = 14) {
  return check(await db.rpc('team_items_list', { p_days: days }))
}
export async function teamItemDetail(id) {
  return check(await db.rpc('team_item_detail', { p_id: id }))
}
export async function teamItemsForSku(sku) {
  return check(await db.rpc('team_items_for_sku', { p_sku: sku }))
}
export async function teamItemsSend({ section, rows, to = null, urgent = false, due = null, note = null, source = null }) {
  return check(await db.rpc('team_items_send', { p_section: section, p_rows: rows, p_to: to, p_urgent: urgent, p_due: due, p_note: note, p_source: source }))
}
export async function teamItemAction(ids, action, body = null, to = null, data = null) {
  return check(await db.rpc('team_item_action', { p_ids: ids, p_action: action, p_body: body, p_to: to, p_data: data }))
}
/** the company's work calendar {days: [0 = Sunday …], start, end} — team deadlines and monitoring (0082) */
export async function getWorkHours() { return check(await db.rpc('work_hours')) }
export async function setWorkHours(days, start, end) {
  return check(await db.rpc('work_hours_set', { p_days: days, p_start: start, p_end: end }))
}
export async function teamSectionSave({ id = null, name, sla, active, auto, steps = null, reasons = null }) {
  return check(await db.rpc('team_section_save', { p_id: id, p_name: name, p_sla: sla, p_active: active, p_auto: auto, p_steps: steps, p_reasons: reasons }))
}
export async function teamSectionMember(section, user, role) {
  return check(await db.rpc('team_section_member', { p_section: section, p_user: user, p_role: role }))
}
export async function teamSetAway(user, away, release = false) {
  return check(await db.rpc('team_set_away', { p_user: user, p_away: away, p_release: release }))
}
export async function teamSettingsSave(opts) {
  return check(await db.rpc('team_settings_save', { p_opts: opts }))
}
export async function teamRules() {
  return check(await db.rpc('team_rules_list'))
}
export async function teamRuleSave(rule) {
  return check(await db.rpc('team_rule_save', { p_rule: rule }))
}
export async function teamRuleAction(id, action) {
  return check(await db.rpc('team_rule_action', { p_id: id, p_action: action }))
}
export async function teamRulesDryRun(rule = null) {
  return check(await db.rpc('team_rules_dry_run', { p_rule: rule }))
}
export async function teamRulesRun() {
  return check(await db.rpc('team_rules_run'))
}
export async function teamItemsReport(from, to) {
  return check(await db.rpc('team_items_report', { p_from: from, p_to: to }))
}
// ------------------------------------------------------------------ the task cycle, the weekly sample, KPI (0097)
/** a section's cycle: {term, review_days, wait_days, min_units, min_lift_pct, fill_mode, distribute} */
export async function teamSectionCycleSave(id, cycle) {
  return check(await db.rpc('team_section_cycle_save', { p_id: id, p: cycle }))
}
/** an employee's place in the section's order and daily cap there (null = not handed out by the section) */
export async function teamSectionMemberCap(section, user, sort, dailyCap) {
  return check(await db.rpc('team_section_member_cap', { p_section: section, p_user: user, p_sort: sort, p_daily_cap: dailyCap }))
}
export async function teamOwnerSet(skus, user) {
  return check(await db.rpc('team_owner_set', { p_skus: skus, p_user: user }))
}
export async function teamAuditList(weeks = 4) {
  return check(await db.rpc('team_audit_list', { p_weeks: weeks }))
}
export async function teamAuditDecide(id, ok, note = null) {
  return check(await db.rpc('team_audit_decide', { p_sample: id, p_ok: ok, p_note: note }))
}
/** mine: today's numbers, this month's KPI, the frozen months */
export async function teamKpiMe() {
  return check(await db.rpc('team_kpi_me'))
}
/** managers: everyone's KPI for a month (first day, 'YYYY-MM-01'; null = this month) */
export async function teamKpiTeam(month = null) {
  return check(await db.rpc('team_kpi_team', { p_month: month }))
}
export async function teamKpiSettingsSave(opts) {
  return check(await db.rpc('team_kpi_settings_save', { p: opts }))
}
export async function teamManagerBoard() {
  return check(await db.rpc('team_manager_board'))
}
export async function teamTaskItemDone(itemId, done) {
  return check(await db.rpc('team_task_item_done', { p_item_id: itemId, p_done: done }))
}

// ------------------------------------------------------------------ database backup (admins)
export async function backupStatus() {
  const { data, error } = await db.from('db_backups').select('*').order('id', { ascending: false }).limit(1)
  // before the very first backup the table is not there yet: show "no backup yet" instead of an error
  if (error && (error.code === 'PGRST205' || error.code === '42P01')) return null
  if (error) throw error
  return data[0] || null
}
export async function requestBackup() {
  const { data, error } = await sb.functions.invoke('backup-now', { method: 'POST', body: {} })
  if (error) {
    let message = error.message
    try { message = (await error.context.json()).message || message } catch { /* keep default */ }
    throw new Error(message)
  }
  return data
}

// ------------------------------------------------------------------ catalog
const PRODUCT_COLUMNS =
  'id,sku,partner_sku,product_name,barcode,category,noon_url,noon_price,quantity,discount_value,discount_type,' +
  'unit_price,uom_name,gross_cost,final_cost,match_status,review_reason,cost_updated_at'

function applyProductFilters(q, { search, category, filter }) {
  if (search) {
    const s = search.replace(/[,()*%]/g, ' ').trim()
    if (s) q = q.or(`sku.ilike.*${s}*,product_name.ilike.*${s}*,barcode.ilike.*${s}*,partner_sku.ilike.*${s}*`)
  }
  if (category) q = q.eq('category', category)
  if (filter === 'no_cost') q = q.is('unit_price', null)
  if (filter === 'review') q = q.in('match_status', REVIEW_STATUSES)
  if (filter === 'recent') q = q.gte('cost_updated_at', new Date(Date.now() - 30 * 864e5).toISOString())
  return q
}

/** The product before / after this one in the catalog (by SKU) — «اللي قبله / اللي بعده» when it wasn't opened from a list. */
export async function catalogNeighbors(sku) {
  const [a, b] = await Promise.all([
    db.from('products').select('sku').lt('sku', sku).order('sku', { ascending: false }).limit(1),
    db.from('products').select('sku').gt('sku', sku).order('sku').limit(1),
  ])
  return { prev: check(a)?.[0]?.sku || null, next: check(b)?.[0]?.sku || null }
}

export async function listProducts({ search, category, filter, page = 0, pageSize = 50, sort = 'sku' }) {
  let q = db.from('products').select(PRODUCT_COLUMNS, { count: 'exact' })
  q = applyProductFilters(q, { search, category, filter })
  q = sort === 'recent' ? q.order('cost_updated_at', { ascending: false, nullsFirst: false }) : q.order('sku')
  const { data, count } = check(await q.range(page * pageSize, page * pageSize + pageSize - 1))
  return { rows: data || [], count: count || 0 }
}

// Combined filters (same in the catalog, the reports and the exports) — database function search_products
// the SKUs whose barcode contains these digits (the lists' search boxes find products by barcode with it)
export async function skusForBarcode(code) {
  const c = String(code || '').replace(/[^0-9]/g, '')
  if (c.length < 5) return []
  const rows = check(await db.from('products').select('sku').ilike('barcode', `%${c}%`).limit(500)) || []
  return rows.map((r) => r.sku)
}
// SKU → barcode for a sheet's rows (every export puts the barcode beside the SKU)
export async function barcodesForSkus(skus) {
  const map = new Map()
  const list = [...new Set((skus || []).flatMap((k) => [String(k), String(k).toUpperCase()]))]
  for (let i = 0; i < list.length; i += 150) {
    const rows = check(await db.from('products').select('sku,barcode').in('sku', list.slice(i, i + 150))) || []
    for (const r of rows) if (r.barcode) map.set(String(r.sku).toUpperCase(), String(r.barcode).trim())
  }
  return map
}
export async function searchProducts(filters, { page = 0, pageSize = 50, sort = 'sku' } = {}) {
  const rows = check(await db.rpc('search_products', {
    p_filters: filters || {}, p_limit: pageSize, p_offset: page * pageSize, p_sort: sort,
  }))
  return { rows, count: rows[0]?.total_count ?? 0 }
}
export async function exportSearchProducts(filters, sort = 'sku') {
  const out = []
  for (let page = 0; ; page++) {
    const { rows } = await searchProducts(filters, { page, pageSize: 1000, sort })
    out.push(...rows)
    if (rows.length < 1000) return out
  }
}

// Noon (daily sync): one product's page + the history of many products
export async function noonProduct(sku) {
  return check(await db.rpc('noon_product', { p_sku: sku }))
}
// one product updated from Noon now (0034): its last run + last request
export async function noonProductSyncStatus(sku) {
  const [run, request] = await Promise.all([
    db.from('noon_sync_runs').select('id,status,started_at,finished_at,error,warnings')
      .eq('trigger', 'product').ilike('scope_sku', sku).order('id', { ascending: false }).limit(1),
    db.from('noon_product_requests').select('*').ilike('sku', sku).order('id', { ascending: false }).limit(1),
  ])
  if (run.error) throw run.error
  if (request.error) throw request.error
  return { lastRun: run.data[0] || null, lastRequest: request.data[0] || null }
}
export async function requestNoonProductSync(sku) {
  const { data, error } = await sb.functions.invoke('noon-sync-product', { method: 'POST', body: { sku, account: acct.code } })
  if (error) {
    let message = error.message
    try { message = (await error.context.json()).message || message } catch { /* keep default */ }
    throw new Error(message)
  }
  return data
}
// ------------------------------------------------------------------ pricing (the manager's calculator, 0025)
export async function productPricing(sku) {
  return check(await db.rpc('product_pricing', { p_sku: sku }))
}
/** One product's category / delivery size / VAT; null = back to automatic. Returns the new pricing. */
export async function setProductPricing(sku, { category = null, size = null, vatExempt = null, homeContract = null } = {}) {
  return check(await db.rpc('set_product_pricing', {
    p_sku: sku, p_category: category, p_size: size, p_vat_exempt: vatExempt, p_home_contract: homeContract,
  }))
}
export async function pricingLists() {
  const [cats, sizes] = await Promise.all([
    db.from('pricing_categories').select('*').order('sort'),
    db.from('pricing_sizes').select('*').order('sort'),
  ])
  return { categories: check(cats), sizes: check(sizes) }
}
export async function pricingSettings() {
  return check(await db.from('pricing_settings').select('*').eq('id', 1).maybeSingle())
}
/** Admin only (checked by the database). values = only the keys being changed. */
export async function updatePricingSettings(values) {
  return check(await db.rpc('update_pricing_settings', { p_values: values }))
}
/** Admin only: this Noon account has a contract with Noon (on) or is priced on Noon's normal fees (off). */
export async function setPricingContract(on) {
  return check(await db.rpc('set_pricing_contract', { p_on: on }))
}
export async function pricingSettingsLog() {
  return check(await db.from('pricing_change_log').select('*').is('product_id', null).order('changed_at', { ascending: false }).limit(50))
}

// ------------------------------------------------------------------ growth + stagnation (0028)
export async function productMovement(sku) {
  return check(await db.rpc('product_movement', { p_sku: sku }))
}
export async function movementSummary() {
  return check(await db.rpc('movement_summary'))
}

export async function searchNoonChanges(filters, { page = 0, pageSize = 1000 } = {}) {
  const rows = check(await db.rpc('search_noon_changes', { p_filters: filters || {}, p_limit: pageSize, p_offset: page * pageSize }))
  return { rows, count: rows[0]?.total_count ?? 0 }
}
export async function exportNoonChanges(filters) {
  const out = []
  for (let page = 0; ; page++) {
    const { rows } = await searchNoonChanges(filters, { page, pageSize: 1000 })
    out.push(...rows)
    if (rows.length < 1000) return out
  }
}

export async function categories() {
  return check(await db.from('v_categories').select('*').order('category'))
}

export async function getProduct(sku) {
  return check(await db.from('products').select('*').eq('sku', sku).maybeSingle())
}
export async function costHistory(productId) {
  return check(await db.from('cost_history').select('*').eq('product_id', productId).order('id', { ascending: false }))
}
export async function priceHistory(productId) {
  return check(await db.from('noon_price_history').select('*').eq('product_id', productId).order('id', { ascending: false }))
}
export async function lastRunResults(productIds) {
  if (!productIds.length) return []
  return check(await db.from('cost_run_results').select('product_id,cost_run_id,outcome,result,reason,details,created_at')
    .in('product_id', productIds).order('id', { ascending: false }))
}

export async function setQuantity(sku, quantity) {
  return check(await db.rpc('set_product_quantity', { p_sku: sku, p_quantity: quantity }))
}
export async function setDiscount(sku, value, type) {
  return check(await db.rpc('set_product_discount', { p_sku: sku, p_discount_value: value, p_discount_type: type }))
}
// the other SKUs on the same barcode — a discount set here is applied to them too (database 0062)
export async function productBarcodeSiblings(sku) {
  return check(await db.rpc('product_barcode_siblings', { p_sku: sku })) || []
}
export async function setNoonPrice(sku, price) {
  return check(await db.rpc('set_noon_price', { p_sku: sku, p_price: price }))
}
export async function updateProductDetails(sku, d) {
  return check(await db.rpc('update_product_details', {
    p_sku: sku, p_partner_sku: d.partner_sku, p_product_name: d.product_name, p_barcode: d.barcode,
    p_category: d.category, p_noon_url: d.noon_url,
  }))
}
export async function setManualCost(sku, unitPrice, note) {
  return check(await db.rpc('set_manual_cost', { p_sku: sku, p_unit_price: unitPrice, p_note: note || null }))
}
export async function unlockManualCost(sku) {
  return check(await db.rpc('unlock_manual_cost', { p_sku: sku }))
}
export async function productEdits(productId) {
  return check(await db.from('product_edits').select('*').eq('product_id', productId).order('id', { ascending: false }))
}

// ------------------------------------------------------------------ review
export async function reviewProducts(status) {
  let q = db.from('v_review_products').select('*').order('match_status').order('sku')
  if (status) q = q.eq('match_status', status)
  return check(await q.limit(1000))
}

// ------------------------------------------------------------------ import
export async function savedMapping() {
  const row = check(await db.from('column_mappings').select('mapping').eq('name', 'noon_excel').maybeSingle())
  return row?.mapping || null
}
export async function saveMapping(mapping) {
  check(await db.from('column_mappings').upsert({ name: 'noon_excel', mapping }, { onConflict: 'name' }))
}
export async function importCatalog(fileName, mapping, rows) {
  return check(await db.rpc('import_noon_catalog', {
    p_source: 'excel', p_file_name: fileName, p_file_path: null, p_column_mapping: mapping, p_rows: rows,
  }))
}
export async function importErrors(runId) {
  return check(await db.from('import_row_results').select('row_no,sku,error').eq('import_run_id', runId)
    .eq('action', 'error').order('row_no').limit(1000))
}

// ------------------------------------------------------------------ exports (read everything, 1000 rows a page)
async function fetchAll(build) {
  const out = []
  for (let from = 0; ; from += 1000) {
    const rows = check(await build().range(from, from + 999))
    out.push(...rows)
    if (rows.length < 1000) return out
  }
}
export function exportProducts(filter) {
  return fetchAll(() => applyProductFilters(db.from('products').select('*'), { filter }).order('sku'))
}
export function exportCostHistory() {
  return fetchAll(() => db.from('cost_history').select('*').order('id'))
}

// ------------------------------------------------------------------ settings
export async function buyers() {
  return check(await db.from('noon_buyers').select('*').order('id'))
}
export async function addBuyer(name) {
  check(await db.from('noon_buyers').insert({ display_name_ar: name }))
}
export async function updateBuyer(id, patch) {
  check(await db.from('noon_buyers').update(patch).eq('id', id))
}
/** All employees with their team and Odoo name (buyers page). */
export async function companyPeople() {
  return check(await db.rpc('team_people'))
}
/** Link an Odoo buyer name to an employee (null = unlink). */
export async function linkBuyer(buyerId, employeeId) {
  check(await db.rpc('link_buyer', { p_buyer: buyerId, p_employee: employeeId }))
}
export async function profiles() {
  return check(await db.from('profiles').select('*').order('created_at'))
}
/** Admin: users with invitation / first sign-in state. */
export async function listUsers() {
  return check(await db.rpc('list_users'))
}
export async function setUserAccess(userId, role, active, permissions) {
  return check(await db.rpc('set_user_access', { p_user_id: userId, p_role: role, p_active: active, p_permissions: permissions }))
}
/** Admin: sends the invitation email. Returns {emailed, link?, message}. */
export async function inviteUser({ email, fullName, role, permissions }) {
  const { data, error } = await sb.functions.invoke('invite-user', {
    method: 'POST', body: { email, full_name: fullName, role, permissions },
  })
  if (error) {
    let message = error.message
    try { message = (await error.context.json()).message || message } catch { /* keep default */ }
    throw new Error(message)
  }
  return data
}
/** Admin edits an account: action 'edit' {full_name, email}, 'set_password' {password}, or 'delete' (switched-off only). */
export async function manageUser(userId, action, fields = {}) {
  const { data, error } = await sb.functions.invoke('manage-user', { method: 'POST', body: { action, user_id: userId, ...fields } })
  if (error) {
    let message = error.message
    try { message = (await error.context.json()).message || message } catch { /* keep default */ }
    throw new Error(message)
  }
  return data
}
export async function accessLog(limit = 30) {
  return check(await db.from('user_access_log').select('*').order('changed_at', { ascending: false }).limit(limit))
}
export async function setUserRole(userId, role, active) {
  return check(await db.rpc('set_user_role', { p_user_id: userId, p_role: role, p_active: active }))
}

// صافي الربح (0065/0066): Noon's finance report − goods − ads, by day and product. Managers only.
export async function netProfit(from = null, to = null) {
  return check(await db.rpc('net_profit', { p_from: from, p_to: to }))
}
// Noon's base price for one product (Pricing API, read every sync — 0068); null when never read
export async function noonBasePrice(sku) {
  const rows = check(await db.rpc('product_noon_base_price', { p_sku: sku }))
  return rows?.[0] || null
}

// «العروض» (0072): products selling under their own price on Noon, with the profit at the final price
export async function runningOffers() {
  return check(await db.rpc('running_offers'))
}

// The top of the product page (0073): final price, cost, profit, 30-day sales by day, Noon stock, status
export async function productSummary(sku) {
  return check(await db.rpc('product_summary', { p_sku: sku }))
}
// the numbers beside the sidebar links (0074)
export async function navCounts() {
  return check(await db.rpc('nav_counts'))
}
// the main Noon picture of each product on a catalog page (0074); { sku: url }
export async function productImages(skus) {
  if (!skus?.length) return {}
  const rows = check(await db.rpc('product_images', { p_skus: skus }))
  return Object.fromEntries((rows || []).map((r) => [r.sku.toUpperCase(), r.url]))
}

// ------------------------------------------------------------------ «رقيب» متابعة الأجهزة (0075 / 0076)
const rpc = async (fn, args) => check(await db.rpc(fn, args))
export const monitor = {
  live: () => rpc('monitor_live'),
  /** «جهازي» (0099): my own days, breaks and PCs */
  me: (from = null, to = null) => rpc('monitor_me', { p_from: from, p_to: to }),
  day: (employeeId, day = null) => rpc('monitor_day', { p_employee: employeeId, p_day: day }),
  reviewPeriod: (id, rejected) => rpc('monitor_period_review', { p_id: id, p_rejected: rejected }),
  screenshots: (employeeId = null, day = null, limit = 120) =>
    rpc('monitor_screenshots', { p_employee: employeeId, p_day: day, p_limit: limit }),
  attendance: (from, to, groupId = null) => rpc('monitor_attendance', { p_from: from, p_to: to, p_group: groupId }),
  /** work on the PC outside the shift and on days off (0108) */
  /** one employee's last weeks (0109) */
  trend: (employeeId, weeks = 8) => rpc('monitor_trend', { p_employee: employeeId, p_weeks: weeks }),
  /** active / online minutes by weekday and hour (0117) */
  hours: (from, to, groupId = null, employeeId = null) => rpc('monitor_hours', { p_from: from, p_to: to, p_group: groupId, p_employee: employeeId }),
  /** notes on an employee's day (0116) */
  dayNotes: (employeeId, from, to) => rpc('monitor_day_notes', { p_employee: employeeId, p_from: from, p_to: to }),
  addDayNote: (employeeId, day, body) => rpc('monitor_day_note_add', { p_employee: employeeId, p_day: day, p_body: body }),
  deleteDayNote: (id) => rpc('monitor_day_note_delete', { p_id: id }),
  /** HR's official holidays and whole-day leaves of the people I follow (0114) */
  daysOff: (from, to, groupId = null) => rpc('monitor_days_off', { p_from: from, p_to: to, p_group: groupId }),
  teamTrend: (groupId = null, weeks = 8) => rpc('monitor_team_trend', { p_group: groupId, p_weeks: weeks }),
  overtime: (from, to, groupId = null) => rpc('monitor_overtime', { p_from: from, p_to: to, p_group: groupId }),
  apps: (from, to, employeeId = null) => rpc('monitor_apps', { p_from: from, p_to: to, p_employee: employeeId }),
  /** which programs / title words count as work (0101) */
  productivity: (from, to, employeeId = null) => rpc('monitor_productivity', { p_from: from, p_to: to, p_employee: employeeId }),
  appCategories: () => rpc('monitor_app_categories'),
  setAppCategory: (match, pattern, kind) => rpc('monitor_app_category_set', { p_match: match, p_pattern: pattern, p_kind: kind || null }),
  devices: () => rpc('monitor_devices'),
  device: (id) => rpc('monitor_device_detail', { p_device: id }),
  employees: () => rpc('monitor_employees'),
  groups: () => rpc('monitor_groups'),
  policies: (employeeId = null) => rpc('monitor_policies', { p_employee_id: employeeId }),
  releases: () => rpc('monitor_releases'),
  audit: (before = null, limit = 100) => rpc('monitor_audit', { p_before: before, p_limit: limit }),
  enrollCodes: () => rpc('monitor_enroll_codes'),
  /** monitoring's own part of a team member (0082): followed or not, the consent form, notes */
  setEmployee: (id, e) => rpc('monitor_employee_set', {
    p_id: id, p_active: e.active ?? true, p_consent_at: e.consent_at || null, p_notes: e.notes || null,
  }),
  createEnrollCode: (employeeId, ring = 'stable', hours = 48) =>
    rpc('monitor_enroll_code_create', { p_employee_id: employeeId || null, p_ring: ring, p_hours: hours }),
  setDevice: (id, employeeId, ring, status) =>
    rpc('monitor_device_set', { p_device: id, p_employee_id: employeeId || null, p_ring: ring, p_status: status }),
  setDeviceUser: (id, winSid, employeeId) =>
    rpc('monitor_device_user_set', { p_device: id, p_win_sid: winSid, p_employee_id: employeeId || null }),
  setPolicy: (scope, target, settings) => rpc('monitor_policy_set', { p_scope: scope, p_target: target, p_settings: settings }),
  setRelease: (version, ring, rollout, yanked) =>
    rpc('monitor_release_set', { p_version: version, p_ring: ring, p_rollout: rollout, p_yanked: yanked }),
  command: (deviceId, kind, payload = {}) => rpc('monitor_command', { p_device: deviceId, p_kind: kind, p_payload: payload }),
  alerts: (status = 'open', employeeId = null, from = null, to = null, limit = 200) =>
    rpc('monitor_alerts', { p_status: status, p_employee: employeeId, p_from: from, p_to: to, p_limit: limit }),
  /** pause one alert kind for one employee (0118); days null = resume */
  muteAlert: (employeeId, kind, days, note = null) => rpc('monitor_alert_mute', { p_employee: employeeId, p_kind: kind, p_days: days, p_note: note }),
  alertMutes: () => rpc('monitor_alert_mutes'),
  handleAlert: (id, status, note = null) => rpc('monitor_alert_handle', { p_id: id, p_status: status, p_note: note }),
  alertRules: () => rpc('monitor_alert_rules'),
  setAlertRule: (kind, enabled, severity, params) =>
    rpc('monitor_alert_rule_set', { p_kind: kind, p_enabled: enabled, p_severity: severity, p_params: params }),
  scanNow: () => rpc('monitor_scan_now'),
  /** the logs a PC uploaded after «ابعت السجلات» (managers; opening is audited) */
  deviceLog: (id) => rpc('monitor_device_log', { p_id: id }),
  /** «التقارير» (0078): team totals + per group + per day; with an employee also per-day detail. ≤ 93 days. */
  report: (from, to, groupId = null, employeeId = null) =>
    rpc('monitor_report', { p_from: from, p_to: to, p_group: groupId, p_employee: employeeId }),
  /** One screenshot as an object URL (revoke it when done). full = opened big → written to the audit log. */
  async shotUrl(id, full = false) {
    const { data } = await sb.auth.getSession()
    const token = data.session?.access_token
    const r = await fetch(`${SUPABASE_URL}/functions/v1/monitor-shot?id=${encodeURIComponent(id)}${full ? '&full=1' : ''}`, {
      headers: { Authorization: `Bearer ${token}`, apikey: SUPABASE_PUBLISHABLE_KEY },
    })
    if (!r.ok) {
      let message = 'تعذّر تحميل اللقطة'
      try { message = (await r.json()).message || message } catch { /* keep default */ }
      throw new Error(message)
    }
    return URL.createObjectURL(await r.blob())
  },
}
// «سعر Noon» = what the customer pays (storefront) + the seller's own base price beside it (0075)
export async function productNoonPrices(sku) {
  return check(await db.rpc('product_noon_prices', { p_sku: sku }))
}
// every Noon problem of one product / of all products, by name, with why and what to do (0078)
export async function productNoonProblems(sku) {
  return check(await db.rpc('product_noon_problems', { p_sku: sku }))
}
export async function noonProblems() {
  return check(await db.rpc('noon_problems'))
}
