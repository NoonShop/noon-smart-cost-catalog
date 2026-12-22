import { useState } from 'react'
import { notifySettings, notifyTypeSave, notifyMute } from '@api'
import { useLoad, Loading, ErrorBox, Notice } from '../ui.jsx'
import './TeamWork.css'
import { errorText } from '../lib/format.js'

const AUDIENCE = { employee: 'الموظف', supervisor: 'مشرف القسم (أو المدير لو مفيش)', manager: 'المديرين' }
const AUD_HEAD = { employee: 'للموظف نفسه', supervisor: 'للمشرف', manager: 'للمديرين: الفلوس والمزامنة' }
const TIMING = { instant: 'فوري', digest: 'في ملخص 9 الصبح', twice: '11 الصبح و3 العصر', weekly: 'السبت 9 الصبح', page: 'في الموقع بس' }
const OPTIONS = (code) => (['weekly_team', 'monitor_weekly'].includes(code) ? ['weekly'] : code === 'monitor_daily' ? ['digest'] : ['queue_stale', 'review_stale'].includes(code) ? ['twice', 'page'] : ['instant', 'digest', 'page'])
const PARAM = { top: 'أعلى كام منتج مبيعًا', min_value: 'أو مخزون بقيمة (ريال)', minutes: 'قبل المهلة بـ (دقيقة)', hours: 'بعد (ساعات)' }

// Settings → «الإشعارات»: every kind, who gets it, when, by e-mail or not; managers edit, everyone can mute for themselves
export default function NotifySettings() {
  const d = useLoad(() => notifySettings(), [])
  const [msg, setMsg] = useState(null)
  const [draft, setDraft] = useState({})
  if (d.error) return <ErrorBox error={d.error} onRetry={d.reload} />
  if (d.loading && !d.data) return <Loading />
  const { types, manager, email } = d.data
  const run = async (fn, ok) => {
    setMsg(null)
    try { await fn(); setMsg({ ok: true, text: ok }); d.reload() } catch (e) { setMsg({ ok: false, text: errorText(e) }) }
  }
  const groups = ['employee', 'supervisor', 'manager']
  return (
    <div className="notify-settings">
      <p className="muted">
        الإشعار بيوصل بس لما حد محتاج يتصرف. الفوري بيظهر في الجرس وبيوصل على الإيميل في ساعات الشغل (السبت للخميس، 9 لـ 5)، ماعدا إشعارات الفلوس والمزامنة بتوصل في أي وقت.
        نتايج فحص الليل بتستنى ملخص 9 الصبح. والإشعار بيقفل لوحده لما الحاجة تتحل.
      </p>
      <p className="small">الإيميل بيروح على الإيميل اللي بتدخل بيه الموقع{email ? <>: <bdi dir="ltr">{email}</bdi></> : ''}.</p>
      {msg && <Notice tone={msg.ok ? 'ok' : 'bad'}>{msg.text}</Notice>}
      {groups.map((g) => (
        <section key={g} className="card notify-group">
          <h3>{AUD_HEAD[g]}</h3>
          <div className="table-wrap">
            <table className="table notify-table">
              <thead><tr><th>الإشعار</th><th>لمين</th><th>إمتى</th><th>إيميل</th><th>شغّال</th><th>الحد</th><th>عندي</th></tr></thead>
              <tbody>
                {types.filter((t) => t.audience === g).map((t) => {
                  const keys = Object.keys(t.params || {})
                  const pd = draft[t.code] || {}
                  return (
                    <tr key={t.code} className={t.active ? '' : 'off'}>
                      <th scope="row">{t.label}{t.locked && <span className="badge badge-urgent" title="مايتكتمش ومايتقفلش">مهم</span>}</th>
                      <td className="small">{AUDIENCE[t.audience]}</td>
                      <td>
                        {manager && OPTIONS(t.code).length > 1 ? (
                          <select value={t.timing} aria-label={`توقيت ${t.label}`} onChange={(e) => run(() => notifyTypeSave(t.code, { timing: e.target.value }), `«${t.label}»: ${TIMING[e.target.value]}`)}>
                            {OPTIONS(t.code).map((o) => <option key={o} value={o}>{TIMING[o]}</option>)}
                          </select>
                        ) : TIMING[t.timing]}
                      </td>
                      <td><input type="checkbox" checked={t.email && t.timing !== 'page'} disabled={!manager || t.timing === 'page'} aria-label={`إيميل ${t.label}`}
                        onChange={(e) => run(() => notifyTypeSave(t.code, { email: e.target.checked }), e.target.checked ? `«${t.label}» هيوصل على الإيميل` : `«${t.label}» في الموقع بس`)} /></td>
                      <td><input type="checkbox" checked={t.active} disabled={!manager || t.locked} aria-label={`تشغيل ${t.label}`}
                        onChange={(e) => run(() => notifyTypeSave(t.code, { active: e.target.checked }), e.target.checked ? `«${t.label}» اشتغل` : `«${t.label}» اتقفل`)} /></td>
                      <td>
                        {keys.length > 0 && (
                          <form className="param-form" onSubmit={(e) => { e.preventDefault(); run(() => notifyTypeSave(t.code, { params: { ...t.params, ...pd } }), `حدود «${t.label}» اتحفظت`).then(() => setDraft({ ...draft, [t.code]: undefined })) }}>
                            {keys.map((k) => (
                              <label key={k} className="small">{PARAM[k] || k}
                                <input type="number" min="1" value={pd[k] ?? t.params[k]} disabled={!manager} onChange={(e) => setDraft({ ...draft, [t.code]: { ...pd, [k]: e.target.value } })} />
                              </label>
                            ))}
                            {manager && draft[t.code] && <button type="submit" className="btn btn-sm">احفظ</button>}
                          </form>
                        )}
                      </td>
                      <td>
                        {t.locked ? <span className="muted small">دايمًا</span> : (
                          <label className="check-inline small"><input type="checkbox" checked={!t.muted} aria-label={`يوصلني ${t.label}`}
                            onChange={(e) => run(() => notifyMute(t.code, !e.target.checked), e.target.checked ? `«${t.label}» هيوصلك` : `«${t.label}» اتكتم عندك`)} /> يوصلني</label>
                        )}
                      </td>
                    </tr>
                  )
                })}
              </tbody>
            </table>
          </div>
        </section>
      ))}
      <p className="muted small">«شغّال» و«إمتى» و«إيميل» والحدود بيحددها المدير للكل. «عندي» لكل واحد لنفسه.</p>
    </div>
  )
}
