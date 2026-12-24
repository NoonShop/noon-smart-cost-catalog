import { useState } from 'react'
import { monitor } from '@api'
import { useLoad, Loading, ErrorBox, Stat } from '../ui.jsx'
import { cairoToday, addDays, dayShortLabel, clock, dur, since } from './monitor/shared.jsx'
import { useKept } from '../lib/kept.js'

const WEEK = ['الأحد', 'الاتنين', 'التلات', 'الأربع', 'الخميس', 'الجمعة', 'السبت']
const sum = (rows, k) => rows.reduce((a, r) => a + (r[k] || 0), 0)

// «جهازي» (0099): what «رقيب» keeps about me — my days, my breaks and «كنت فين؟» answers, my PCs, what is collected.
// Only my own data; never screenshots.
export default function MyPc() {
  const today = cairoToday()
  const [days, setDays] = useKept('MyPc.days', 14)
  const { data, error, loading, reload } = useLoad(() => monitor.me(addDays(today, -(days - 1)), today), [days])
  if (error) return <ErrorBox error={error} onRetry={reload} />
  if (loading && !data) return <Loading />
  if (!data.followed) {
    return (
      <div className="my-pc">
        <header className="page-head"><h1>جهازي</h1></header>
        <div className="card"><p>جهازك مش متابَع ببرنامج «رقيب». لو اتركّب عليه، هتلاقي هنا كل اللي بيتسجّل عنك.</p></div>
      </div>
    )
  }
  const worked = data.days.filter((d) => d.first)
  const c = data.collects
  return (
    <div className="my-pc">
      <header className="page-head"><h1>جهازي</h1></header>
      <p className="muted">ده كل اللي برنامج «رقيب» بيسجّله عنك على جهاز الشغل. المدير بيشوف نفس الأرقام دي، بالإضافة للقطات الشاشة.</p>

      <div className="stats">
        <Stat label={`وقت الشغل (آخر ${days} يوم)`} value={dur(sum(data.days, 'work'))} tone="ok" />
        <Stat label="متوسط اليوم" value={dur(worked.length ? sum(data.days, 'work') / worked.length : 0)} />
        <Stat label="استراحات" value={dur(sum(data.days, 'break'))} />
        <Stat label="«كنت فين؟»" value={dur(sum(data.days, 'away'))} />
      </div>

      <section className="card">
        <h3>مواعيدي</h3>
        <p>
          {data.shift.start}–{data.shift.end} · {(data.shift.days || []).map((d) => WEEK[d]).join('، ')}
          <span className="muted small"> {data.shift.hr ? '(من شؤون الموظفين)' : '(مواعيد الشركة)'}</span>
        </p>
        <h3>بيتسجّل إيه</h3>
        <ul className="my-pc-collects">
          <li>الدقايق اللي شغّال فيها والدقايق اللي الجهاز سايب فيها (من الماوس والكيبورد، من غير ما يتسجّل إيه اللي اتكتب).</li>
          <li>اسم البرنامج المفتوح{c.track_titles ? ' واسم النافذة (اسم الموقع أو الملف)' : ''}.</li>
          <li>
            {c.screenshots_per_hour ? `لقطة شاشة ${c.screenshots_per_hour} مرات في الساعة في أوقات عشوائية${c.screenshots_outside_hours ? '، حتى برة المواعيد' : '، في مواعيد الشغل بس'}${c.screenshot_blur ? '، ومغبّشة' : ''}، وبتتمسح بعد ${c.screenshot_keep_days} يوم.` : 'من غير لقطات شاشة.'}
          </li>
          {c.break_button && <li>زرار «ابدأ استراحة» من العلامة الحمرا جنب الساعة: دقايق الاستراحة مش بتتحسب عليك.</li>}
          {c.ask_away && <li>لو سبت الجهاز في مواعيد الشغل، البرنامج بيسألك «كنت فين؟» لما ترجع، والمدير بيقبل الإجابة أو يرفضها.</li>}
          <li>الإجازات الرسمية وإجازاتك المتوافق عليها مش بتتحسب غياب.</li>
        </ul>
        {data.consent_at && <p className="muted small">وقّعت على الموافقة يوم {data.consent_at}.</p>}
        {data.devices.length > 0 && (
          <p className="muted small">أجهزتي: {data.devices.map((d) => `${d.hostname} (نسخة ${d.version || '—'}، آخر اتصال ${since(d.last_seen)})`).join(' · ')}</p>
        )}
      </section>

      <div className="row-gap">
        {[7, 14, 30].map((n) => <button key={n} className={days === n ? 'chip active' : 'chip'} onClick={() => setDays(n)}>آخر {n} يوم</button>)}
      </div>
      <div className="table-wrap">
        <table className="table table-compact my-pc-days">
          <thead><tr><th>اليوم</th><th>الحالة</th><th>البصمة</th><th>أول / آخر نشاط</th><th>شغل</th><th>سايب الجهاز</th><th>استراحة</th><th>«كنت فين؟»</th></tr></thead>
          <tbody>
            {data.days.map((d) => (
              <tr key={d.day} className={d.work_day ? '' : 'dim'}>
                <td>{dayShortLabel(d.day)}</td>
                <td>{!d.work_day ? <span className="badge badge-muted">{d.off || 'إجازة'}</span>
                  : d.first ? <span className="badge badge-ok">حاضر</span>
                    : d.day < today ? <span className="badge badge-bad">مفيش نشاط</span> : '—'}</td>
                <td className="mono" dir="ltr">{d.punch ? `${d.punch.in}${d.punch.out ? ` – ${d.punch.out}` : ''}` : '—'}</td>
                <td className="mono" dir="ltr">{d.first ? `${clock(d.first)} – ${clock(d.last)}` : '—'}</td>
                <td className="strong">{d.first ? dur(d.work) : '—'}</td>
                <td>{d.first ? dur(d.idle) : '—'}</td>
                <td>{d.break ? dur(d.break) : '—'}</td>
                <td>{d.away ? dur(d.away) : '—'}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>

      <section className="card">
        <h3>استراحاتي وإجاباتي على «كنت فين؟»</h3>
        {data.periods.length ? (
          <ul className="my-pc-periods">
            {data.periods.map((p, i) => (
              <li key={i}>
                <span className="mono" dir="ltr">{dayShortLabel(p.from.slice(0, 10))} {clock(p.from)}{p.to ? ` – ${clock(p.to)}` : ''}</span>
                {' '}<b>{p.label}</b> · {dur(p.minutes)}{p.source === 'asked' ? ' · إجابة «كنت فين؟»' : ''}{p.auto_ended ? ' · خلصت لوحدها' : ''}
                {' '}{p.rejected ? <span className="badge badge-bad">المدير رفضها (اتحسبت سايب الجهاز)</span>
                  : p.reviewed ? <span className="badge badge-ok">اتقبلت</span> : null}
              </li>
            ))}
          </ul>
        ) : <p className="muted">مفيش استراحات في الفترة دي.</p>}
      </section>
    </div>
  )
}
