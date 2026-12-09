import { useEffect, useState } from 'react'
import { systemHealth, runJob, syncStatus, requestSync, backupStatus, requestBackup } from '@api'
import { useLoad, Loading, ErrorBox, Notice, can } from '../ui.jsx'
import { dateTime, errorText } from '../lib/format.js'
import { phaseOf } from './SyncPanel.jsx'
import './SystemHealth.css'

// Cairo wall-clock now (Egypt moves its clocks in summer, so ask the browser rather than add a fixed offset)
function cairoNow() {
  const p = Object.fromEntries(new Intl.DateTimeFormat('en-GB', { timeZone: 'Africa/Cairo', hour12: false, year: 'numeric', month: '2-digit', day: '2-digit',
    hour: '2-digit', minute: '2-digit', weekday: 'short' }).formatToParts(new Date()).map((x) => [x.type, x.value]))
  return { h: Number(p.hour) % 24, m: Number(p.minute), dow: p.weekday }
}
const hm = (h, m) => `${((h + 11) % 12) + 1}:${String(m).padStart(2, '0')} ${h < 12 ? 'ص' : 'م'}`
// the next of several daily Cairo times, as «النهارده 9:03 م» / «بكره 2:03 ص»
function nextOf(times) {
  const n = cairoNow(); const now = n.h * 60 + n.m
  const mins = times.map(([h, m]) => h * 60 + m).sort((a, b) => a - b)
  const today = mins.find((t) => t > now)
  const t = today ?? mins[0]
  return `${today !== undefined ? 'النهارده' : 'بكره'} ${hm(Math.floor(t / 60), t % 60)}`
}
const hoursSince = (iso) => (iso ? (Date.now() - Date.parse(iso)) / 36e5 : Infinity)
const ago = (iso) => {
  if (!iso) return '—'
  const h = hoursSince(iso)
  if (h < 1) return `من ${Math.max(1, Math.round(h * 60))} دقيقة`
  if (h < 24) return `من ${Math.round(h)} ساعة`
  return dateTime(iso)
}
const SETUP = [
  'لو هتبعت من Gmail: فعّل التحقق بخطوتين في الحساب، واعمل «App Password» من إعدادات حساب جوجل.',
  'في الريبو على GitHub: Settings ← Secrets and variables ← Actions ← New repository secret.',
  <>ضيف الخمسة دول:
    <ul className="sh-keys">
      <li><code dir="ltr">SMTP_HOST</code> = <code dir="ltr">smtp.gmail.com</code></li>
      <li><code dir="ltr">SMTP_PORT</code> = <code dir="ltr">587</code></li>
      <li><code dir="ltr">SMTP_USER</code> = الإيميل اللي هتبعت منه</li>
      <li><code dir="ltr">SMTP_PASSWORD</code> = الـ App Password</li>
      <li><code dir="ltr">SMTP_FROM</code> = نفس الإيميل</li>
    </ul></>,
]

function Row({ tone, name, about, last, lastSub, next, action, extra }) {
  return (
    <li className={`sh-row t-${tone}`}>
      <span className="sh-dot" aria-hidden="true" />
      <div className="sh-name"><b>{name}</b><small>{about}</small></div>
      <div className="sh-last"><span>{last}</span>{lastSub && <small>{lastSub}</small>}</div>
      <div className="sh-next">{next}</div>
      <div className="sh-act">{action}</div>
      {extra && <div className="sh-extra">{extra}</div>}
    </li>
  )
}

// Settings → «صحة النظام»: every background job, its last run and result, the next run, and a button to run it now
export default function SystemHealth({ profile }) {
  const h = useLoad(() => systemHealth(), [])
  const odoo = useLoad(() => syncStatus(), [])
  const backup = useLoad(() => backupStatus(), [])
  const [msg, setMsg] = useState(null)
  const [busy, setBusy] = useState('')
  const [setup, setSetup] = useState(false)
  const admin = profile?.role === 'admin' && profile?.active
  const odooPhase = phaseOf(odoo.data)
  const backupActive = backup.data && ['requested', 'running'].includes(backup.data.status)
  const anyActive = h.data?.noon_running || odooPhase === 'running' || odooPhase === 'queued' || backupActive
  useEffect(() => {
    if (!anyActive) return undefined
    const t = setInterval(() => { h.reload(); odoo.reload(); backup.reload() }, 10000)
    return () => clearInterval(t)
  }, [anyActive])   // eslint-disable-line react-hooks/exhaustive-deps

  async function run(key, fn, ok) {
    setBusy(key); setMsg(null)
    try { const r = await fn(); setMsg({ ok: true, text: r?.message || ok }); h.reload(); odoo.reload(); backup.reload() } catch (e) { setMsg({ ok: false, text: errorText(e) }) } finally { setBusy('') }
  }
  if (h.error) return <ErrorBox error={h.error} onRetry={h.reload} />
  if (!h.data) return <Loading />
  const d = h.data
  const full = d.noon_full; const sales = d.noon_sales; const nt = d.notify || null
  const running = d.noon_running
  const btn = (key, label, fn, ok, disabled) => (
    <button type="button" className="btn btn-sm" disabled={!!busy || disabled} onClick={() => run(key, fn, ok)}>{busy === key ? '…' : label}</button>
  )

  // tones: running (blue), ok (green), warn (amber: late / not set up), bad (red: failed)
  const fullTone = running ? 'run' : !full ? 'warn' : full.status === 'failed' ? 'bad' : hoursSince(full.finished_at) > 30 ? 'warn' : 'ok'
  const lastDay = sales?.last_day
  const dayGap = lastDay ? Math.round((Date.now() - Date.parse(`${lastDay}T12:00:00Z`)) / 864e5) : null
  const salesTone = running ? 'run' : !lastDay ? 'warn' : sales.status === 'failed' ? 'bad' : dayGap > 2 ? 'warn' : 'ok'
  const odooRun = odoo.data?.lastRun
  const odooTone = ['running', 'queued'].includes(odooPhase) ? 'run' : !odooRun ? 'warn' : odooRun.status === 'failed' ? 'bad' : hoursSince(odooRun.finished_at || odooRun.started_at) > 30 ? 'warn' : 'ok'
  const b = backup.data
  const backupTone = backupActive ? 'run' : !b ? 'warn' : b.status === 'failed' ? 'bad' : !b.on_drive || hoursSince(b.finished_at) > 30 ? 'warn' : 'ok'
  const notifyTone = !nt ? 'warn' : !nt.smtp ? 'warn' : nt.failed ? 'bad' : hoursSince(nt.at) > 3 ? 'warn' : 'ok'
  const counts = (c) => (c && !c.error ? c : null)

  return (
    <div className="system-health">
      <p className="muted">كل الشغل اللي بيحصل لوحده في الخلفية: آخر مرة اشتغل، والنتيجة، والمرة الجاية. النقطة الخضرا يعني تمام، والصفرا متأخر أو محتاج إعداد، والحمرا فشل، والزرقا شغال دلوقتي.</p>
      {msg && <Notice tone={msg.ok ? 'ok' : 'bad'}>{msg.text}</Notice>}
      <section className="ov-panel">
        <div className="sh-head" aria-hidden="true"><span /><span>المزامنة</span><span>آخر مرة</span><span>الجاية</span><span /></div>
        <ul className="sh-list">
          <Row tone={fullTone} name="مزامنة نون الكاملة" about="الكتالوج، المخزون، حالة Live، الطلبات، الرسوم، التسعير"
            last={running ? 'شغالة دلوقتي…' : full ? ago(full.finished_at || full.started_at) : 'لسه ماشتغلتش'}
            lastSub={full?.status === 'failed' ? (full.error || 'فشلت') : counts(full?.catalog) ? `${full.catalog.new ?? 0} منتج جديد · ${full.catalog.products?.updated ?? 0} محدّث` : null}
            next={nextOf([[2, 3]])} action={admin && btn('noon_full', 'شغّل', () => runJob('noon_full'), 'بدأت', running)} />
          <Row tone={salesTone} name="مبيعات نون" about={lastDay ? `آخر يوم وصل: ${new Date(`${lastDay}T12:00:00Z`).toLocaleDateString('ar-EG-u-nu-latn', { weekday: 'long', day: 'numeric', month: 'long' })}` : 'لسه مفيش مبيعات'}
            last={running ? 'شغالة دلوقتي…' : sales ? ago(sales.finished_at || sales.started_at) : '—'}
            lastSub={counts(sales?.sales) ? `${Number(sales.sales.rows || 0).toLocaleString('en-US')} سطر${sales.catch_up ? ' · قراية زيادة' : ''}` : sales?.sales?.error || null}
            next={nextOf([[2, 3], [12, 3], [21, 3]])} action={admin && btn('noon_sales', 'شغّل', () => runJob('noon_sales'), 'بدأت', running)} />
          <Row tone={odooTone} name="التكلفة من Odoo" about="أسعار آخر طلبات الشراء · Odoo بيتقرا بس"
            last={odooPhase === 'running' ? 'شغالة دلوقتي…' : odooPhase === 'queued' ? 'اتطلبت — هتبدأ خلال لحظات' : odooRun ? ago(odooRun.finished_at || odooRun.started_at) : 'لسه ماشتغلتش'}
            lastSub={odooRun?.status === 'failed' ? (odooRun.error_message || 'فشلت') : odooRun ? `${odooRun.counts?.cost_updated ?? 0} تكلفة جديدة · ${odooRun.counts?.review ?? 0} تحتاج مراجعة` : null}
            next={nextOf([[5, 17]])}
            action={can(profile, 'sync_catalog') && btn('odoo', ['running', 'queued'].includes(odooPhase) ? 'جاري المزامنة…' : 'مزامنة الآن', () => requestSync(), 'بدأت المزامنة', ['running', 'queued'].includes(odooPhase))} />
          {admin && (
            <Row tone={backupTone} name="النسخة الاحتياطية" about="مشفّرة على Google Drive · آخر 7 يومية وآخر أسبوعية"
              last={backupActive ? 'شغالة دلوقتي…' : b?.status === 'success' ? ago(b.finished_at) : b?.status === 'failed' ? 'آخر محاولة فشلت' : 'لسه ما اتعملتش'}
              lastSub={b?.status === 'success' ? `${b.size_bytes ? `${(b.size_bytes / 1048576).toFixed(1)} ميجا` : ''}${b.on_drive ? ' · على Google Drive' : ' · على GitHub بس'}` : b?.message || null}
              next={nextOf([[23, 31]])} action={btn('backup', backupActive ? 'جاري النسخ…' : 'نسخة احتياطية الآن', () => requestBackup(), 'بدأت النسخة الاحتياطية', backupActive)} />
          )}
          <Row tone={notifyTone} name="الإشعارات على الإيميل" about={!nt ? 'لسه ماشتغلتش' : nt.smtp ? 'حساب الإيميل متظبط' : 'حساب الإيميل مش متظبط'}
            last={nt ? ago(nt.at) : '—'}
            lastSub={nt ? (nt.smtp ? `اتبعت ${nt.sent || 0}${nt.failed ? ` · فشل ${nt.failed}` : ''}` : `${d.notify_waiting || 0} شخص مستني إيميل`) : null}
            next={cairoNow().dow === 'Fri' ? 'كل ساعة' : 'كل ربع ساعة في الشغل'}
            action={<>
              {nt && !nt.smtp && <button type="button" className="btn btn-sm btn-ghost" onClick={() => setSetup(!setup)} aria-expanded={setup}>إزاي أظبطه</button>}
              {admin && btn('notify', 'شغّل', () => runJob('notify'), 'بدأ')}
            </>}
            extra={setup && <ol className="sh-setup">{SETUP.map((x, i) => <li key={i}>{x}</li>)}</ol>} />
        </ul>
      </section>
      <p className="muted small">المواعيد بتوقيت القاهرة. GitHub ساعات بيأخر الميعاد ربع ساعة أو أكتر في الزحمة. «شغّل» للمدير بس.</p>
    </div>
  )
}
