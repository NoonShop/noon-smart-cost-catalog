// التطبيق (PWA): التسجيل، التحديث لوحده، زرار «ثبّت»، وإشعارات الموبايل.
import { supabaseClient as sb } from '@api'

let installEvt = null
const listeners = new Set()
const emit = () => listeners.forEach((f) => f())
export const onAppChange = (f) => { listeners.add(f); return () => listeners.delete(f) }

export function registerApp() {
  if (typeof window === 'undefined') return
  window.addEventListener('beforeinstallprompt', (e) => { e.preventDefault(); installEvt = e; emit() })
  window.addEventListener('appinstalled', () => { installEvt = null; emit() })
  if (!('serviceWorker' in navigator) || location.hostname === 'localhost' || import.meta.env.MODE === 'mock') return
  navigator.serviceWorker.register('/sw.js').then((reg) => {
    // تحديث لوحده: كل ما التطبيق يرجع قدام الموظف بيشيك، والنسخة الجديدة بتشتغل من غير ما يسطّب تاني
    const check = () => document.visibilityState === 'visible' && reg.update().catch(() => {})
    document.addEventListener('visibilitychange', check)
    setInterval(check, 30 * 60 * 1000)
  }).catch(() => {})
  // الصفحة نفسها: لو اتنزل موقع جديد والتطبيق مفتوح من زمان، أول رجوع بيحمّل الجديد
  let loadedAt = Date.now()
  document.addEventListener('visibilitychange', async () => {
    if (document.visibilityState !== 'visible' || Date.now() - loadedAt < 10 * 60 * 1000) return
    loadedAt = Date.now()
    try {
      const html = await (await fetch('/index.html', { cache: 'no-store' })).text()
      const now = [...document.querySelectorAll('script[type=module][src]')].map((s) => s.getAttribute('src')).join()
      const next = [...html.matchAll(/<script[^>]+type="module"[^>]+src="([^"]+)"/g)].map((m) => m[1]).join()
      if (now && next && now !== next) location.reload()
    } catch { /* offline */ }
  })
}

export const isStandalone = () => typeof window !== 'undefined' && (window.matchMedia?.('(display-mode: standalone)').matches || window.navigator.standalone === true)
// جوه تطبيق BeCare (الـ APK أو الموقع المتثبّت كتطبيق) ولا في المتصفح العادي؟
// sessionStorage بس: الـ APK وكروم على نفس الموبايل بيشتركوا في localStorage.
const inApp = (() => {
  if (typeof window === 'undefined') return false
  try {
    if (isStandalone() || document.referrer.startsWith('android-app://com.becare.app')) sessionStorage.setItem('becare-app', '1')
    return sessionStorage.getItem('becare-app') === '1'
  } catch { return isStandalone() }
})()
export const isApp = () => inApp || isStandalone()
export const isIOS = () => typeof navigator !== 'undefined' && /iphone|ipad|ipod/i.test(navigator.userAgent) && !window.MSStream
export const canPromptInstall = () => !!installEvt
export async function promptInstall() {
  if (!installEvt) return false
  installEvt.prompt()
  const r = await installEvt.userChoice.catch(() => null)
  installEvt = null; emit()
  return r?.outcome === 'accepted'
}

// ---------- إشعارات الموبايل ----------
export const pushSupported = () => typeof window !== 'undefined' && 'serviceWorker' in navigator && 'PushManager' in window && 'Notification' in window
const fromB64u = (s) => Uint8Array.from(atob(s.replace(/-/g, '+').replace(/_/g, '/') + '==='.slice((s.length + 3) % 4)), (c) => c.charCodeAt(0))

export async function pushState() {
  if (!pushSupported()) return 'unsupported'
  if (Notification.permission === 'denied') return 'denied'
  const reg = await navigator.serviceWorker.getRegistration()
  const sub = reg && await reg.pushManager.getSubscription()
  return sub ? 'on' : 'off'
}

export async function enablePush() {
  if (!pushSupported()) throw new Error(isIOS() && !isStandalone() ? 'على الآيفون: ثبّت التطبيق الأول (مشاركة ← إضافة إلى الشاشة الرئيسية) وافتحه منها.' : 'المتصفح ده مابيدعمش الإشعارات.')
  const perm = await Notification.requestPermission()
  if (perm !== 'granted') throw new Error('الإشعارات مقفولة. افتحها من إعدادات المتصفح للموقع ده.')
  const reg = await navigator.serviceWorker.register('/sw.js')
  await navigator.serviceWorker.ready
  const { data, error } = await sb.functions.invoke('push-send', { method: 'GET' })
  if (error || !data?.key) throw new Error('السيرفر مارجعش مفتاح الإشعارات. جرّب كمان شوية.')
  let sub = await reg.pushManager.getSubscription()
  if (!sub) sub = await reg.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: fromB64u(data.key) })
  const j = sub.toJSON()
  const { data: u } = await sb.auth.getUser()
  const row = { user_id: u.user.id, endpoint: j.endpoint, p256dh: j.keys.p256dh, auth: j.keys.auth, agent: navigator.userAgent.slice(0, 200) }
  const r = await sb.from('push_subscriptions').upsert(row, { onConflict: 'endpoint' })
  if (r.error) throw new Error(r.error.message)
  return true
}

export async function disablePush() {
  const reg = await navigator.serviceWorker.getRegistration()
  const sub = reg && await reg.pushManager.getSubscription()
  if (sub) { await sb.from('push_subscriptions').delete().eq('endpoint', sub.endpoint); await sub.unsubscribe() }
}

// بعد أي حاجة بتعمل إشعار (طلب، رد، اعتماد مرتب، خطاب): ابعت على طول. ومن الجرس كل دقيقة لو فيه حاجة اتأخرت.
let lastKick = 0
export function kickPush(force = false) {
  if (!sb || (!force && Date.now() - lastKick < 60 * 1000)) return
  lastKick = Date.now()
  sb.functions.invoke('push-send', { method: 'POST' }).catch(() => {})
}
