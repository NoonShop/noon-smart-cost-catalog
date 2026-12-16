// «متابعة الأجهزة» — the managing tabs: devices, employees & groups, settings (policies), updates, audit log.
import { Fragment, useEffect, useState } from 'react'
import { monitor } from '@api'
import { useLoad, Loading, ErrorBox, Empty, Notice, go } from '../../ui.jsx'
import { dateTime, errorText } from '../../lib/format.js'
import { clock, since, eventLabel, eventTone, COMMAND, cairoToday, agentCost, costTone, mbText, dayShortLabel } from './shared.jsx'

export default function MonitorAdmin({ tab, id, access }) {
  if (tab === 'devices') return <Devices openId={id} manage={access.manage} />
  if (!access.manage) return <Empty>الجزء ده لمدير المتابعة بس.</Empty>
  if (tab === 'people') return <People />
  if (tab === 'policies') return <Policies />
  if (tab === 'releases') return <Releases />
  return <Audit />
}

/** run one write with busy / error / done state */
function useAction() {
  const [s, setS] = useState({ busy: false, error: null, done: null })
  async function run(fn, done = 'تم الحفظ') {
    setS({ busy: true, error: null, done: null })
    try { const r = await fn(); setS({ busy: false, error: null, done }); return r } catch (e) { setS({ busy: false, error: e, done: null }); return undefined }
  }
  return { ...s, run, clear: () => setS({ busy: false, error: null, done: null }) }
}
function ActionMsg({ a }) {
  if (a.error) return <ErrorBox error={a.error} />
  if (a.done) return <Notice>{a.done}</Notice>
  return null
}

// ================================================================ الأجهزة
function Devices({ openId, manage }) {
  const { data, error, reload } = useLoad(() => monitor.devices(), [])
  const emps = useLoad(() => monitor.employees(), [])
  const [f, setF] = useState('active')
  if (error) return <ErrorBox error={error} onRetry={reload} />
  if (!data) return <Loading />
  const rows = data.filter((d) => f === 'all' || (f === 'offline' ? d.status === 'active' && !d.online : d.status === f))
  const offline = data.filter((d) => d.status === 'active' && !d.online).length
  return (
    <>
      {manage && <Enroll employees={emps.data || []} />}
      <div className="chips">
        <button className={f === 'active' ? 'chip active' : 'chip'} onClick={() => setF('active')}>شغّالة ({data.filter((d) => d.status === 'active').length})</button>
        <button className={f === 'offline' ? 'chip active' : 'chip'} onClick={() => setF('offline')}>مش متصلة ({offline})</button>
        <button className={f === 'revoked' ? 'chip active' : 'chip'} onClick={() => setF('revoked')}>موقوفة ({data.filter((d) => d.status === 'revoked').length})</button>
        <button className={f === 'all' ? 'chip active' : 'chip'} onClick={() => setF('all')}>الكل</button>
      </div>
      {!rows.length ? <Empty>{data.length ? 'مفيش أجهزة هنا.' : 'لسه مفيش أجهزة. اعمل كود تسجيل فوق وسطّب البرنامج على جهاز الموظف.'}</Empty> : (
        <div className="table-wrap">
          <table className="table">
            <thead><tr><th>الجهاز</th><th>الموظف</th><th>الاتصال</th><th>النسخة</th><th>الإعدادات</th><th>ساعة الجهاز</th><th title="ذاكرة ومعالج البرنامج على الجهاز ده">استهلاك البرنامج</th><th>مستخدمي ويندوز</th><th /></tr></thead>
            <tbody>
              {rows.map((d) => (
                <Fragment key={d.id}>
                  <tr className={`row-link ${openId === d.id ? 'row-open' : ''}`} onClick={() => go(openId === d.id ? 'monitor/devices' : `monitor/devices/${d.id}`)}>
                    <td><b>{d.hostname}</b><div className="muted small">{d.os || ''}</div></td>
                    <td>{d.employee || <span className="badge badge-warn">مش متوزع</span>}<div className="muted small">{d.group || ''}</div></td>
                    <td>{d.status === 'revoked' ? <span className="badge badge-bad">موقوف</span>
                      : d.online ? <span className="badge badge-ok">متصل</span> : <span className="badge badge-muted">{since(d.last_seen_at)}</span>}</td>
                    <td className="mono">{d.agent_version || '—'}{d.ring === 'pilot' && <span className="badge badge-warn mon-ring">تجريبي</span>}</td>
                    <td>{d.config_ok ? <span className="badge badge-ok">محدّثة</span> : <span className="badge badge-warn">لسه مستلمهاش</span>}</td>
                    <td>{d.clock_skew_ms === null || d.clock_skew_ms === undefined ? '—'
                      : Math.abs(d.clock_skew_ms) > 120000 ? <span className="badge badge-bad">فرق {Math.round(d.clock_skew_ms / 60000)} دقيقة</span> : <span className="muted">مظبوطة</span>}</td>
                    <td><Cost d={d} /></td>
                    <td>{d.users.length}</td>
                    <td className="muted">{openId === d.id ? '▲' : '▼'}</td>
                  </tr>
                  {openId === d.id && (
                    <tr className="row-detail"><td colSpan={9}><DeviceDetail device={d} employees={emps.data || []} manage={manage} onChanged={reload} /></td></tr>
                  )}
                </Fragment>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </>
  )
}

function Enroll({ employees }) {
  const [emp, setEmp] = useState('')
  const [ring, setRing] = useState('stable')
  const [code, setCode] = useState(null)
  const [show, setShow] = useState(false)
  const a = useAction()
  const codes = useLoad(() => (show ? monitor.enrollCodes() : Promise.resolve([])), [show, code])
  return (
    <div className="card mon-enroll">
      <h2>تسجيل جهاز جديد</h2>
      <p className="muted small">اعمل كود، وعلى جهاز الموظف شغّل ملف التسطيب كمسؤول واكتب الكود. الكود صالح 48 ساعة ولجهاز واحد بس.</p>
      <div className="row-gap">
        <select value={emp} onChange={(e) => setEmp(e.target.value)} aria-label="الموظف">
          <option value="">الموظف (ممكن تحدده بعدين)</option>
          {employees.filter((e) => e.active).map((e) => <option key={e.id} value={e.id}>{e.full_name}</option>)}
        </select>
        <select value={ring} onChange={(e) => setRing(e.target.value)} aria-label="مجموعة التحديث">
          <option value="stable">تحديثات عادية</option>
          <option value="pilot">تجريبي (يستلم التحديثات الأول)</option>
        </select>
        <button className="btn btn-primary" disabled={a.busy} onClick={async () => { const r = await a.run(() => monitor.createEnrollCode(emp ? Number(emp) : null, ring), null); if (r) setCode(r) }}>
          اعمل كود
        </button>
        <button className="btn btn-link btn-sm" onClick={() => setShow((v) => !v)}>{show ? 'إخفاء الأكواد السابقة' : 'الأكواد السابقة'}</button>
      </div>
      <ActionMsg a={a} />
      {code && (
        <div className="mon-code">
          <span className="mono" dir="ltr">{code.code}</span>
          <button className="btn btn-sm" onClick={() => navigator.clipboard?.writeText(code.code)}>نسخ</button>
          <span className="muted small">صالح لحد {dateTime(code.expires_at)} — مش هيظهر تاني، انسخه دلوقتي</span>
        </div>
      )}
      {show && (codes.error ? <ErrorBox error={codes.error} /> : !codes.data ? <Loading /> : (
        <table className="table table-compact mt">
          <thead><tr><th>اتعمل</th><th>للموظف</th><th>الحالة</th><th>الجهاز</th></tr></thead>
          <tbody>
            {codes.data.map((c) => (
              <tr key={c.id}>
                <td>{dateTime(c.created_at)}</td>
                <td>{c.employee || '—'}</td>
                <td>{c.used_at ? <span className="badge badge-ok">اتستخدم</span> : new Date(c.expires_at) < new Date() ? <span className="badge badge-muted">انتهى</span> : <span className="badge badge-warn">مستني</span>}</td>
                <td>{c.device || '—'}</td>
              </tr>
            ))}
          </tbody>
        </table>
      ))}
    </div>
  )
}

function Cost({ d }) {
  const now = agentCost(d.health)
  if (!now) return <span className="muted">—</span>
  const w = d.health_7d
  return (
    <span className="mon-cost" title="البرنامج كله (الخدمة + جامع البيانات) دلوقتي، وتحتها أعلى قيمة في آخر 7 أيام">
      <span className={`badge badge-${costTone(now.mem, now.cpu ?? 0)}`}>{now.mem} ميجا{now.cpu !== null ? ` · ${now.cpu}%` : ''}</span>
      {w?.mem_max !== null && w?.mem_max !== undefined && <span className="muted small">أعلى: {Math.round(w.mem_max)} ميجا · {w.cpu_max ?? 0}%</span>}
    </span>
  )
}

function Health({ device, days }) {
  const h = device.health
  return (
    <div>
      <h3>استهلاك البرنامج على الجهاز</h3>
      {!h ? <Empty>الجهاز لسه مبعتش أرقام (النسخة 1.0.1 أو أحدث بتبعتها).</Empty> : (
        <>
          <div className="mon-device-info small">
            <span>الخدمة {mbText(h.svc_mb)}{h.svc_cpu !== undefined ? ` · ${h.svc_cpu}%` : ''}</span>
            <span>جامع البيانات {h.col_mb !== undefined ? `${mbText(h.col_mb)}${h.col_cpu !== undefined ? ` · ${h.col_cpu}%` : ''}` : 'مش شغّال (محدش داخل)'}</span>
            <span>رامات الجهاز {mbText(h.ram_mb)} (فاضي {mbText(h.ram_free_mb)})</span>
            <span>الهارد فاضي {mbText(h.disk_free_mb)}</span>
            <span>مستني يتبعت {mbText(h.queue_mb)}</span>
            <span>{h.cores} معالج</span>
          </div>
          {days.length > 0 && (
            <table className="table table-compact mt">
              <thead><tr><th>اليوم</th><th>الذاكرة (متوسط · أعلى)</th><th>المعالج (متوسط · أعلى)</th><th>أقل رامات فاضية</th><th>أكبر طابور</th></tr></thead>
              <tbody>
                {days.map((x) => (
                  <tr key={x.day}>
                    <td>{dayShortLabel(x.day)}</td>
                    <td><span className={`badge badge-${costTone(x.mem_max, 0)}`}>{x.mem_avg} · {x.mem_max} ميجا</span></td>
                    <td>{x.cpu_avg === null ? '—' : <span className={`badge badge-${costTone(0, x.cpu_avg)}`}>{x.cpu_avg}% · {x.cpu_max}%</span>}</td>
                    <td>{mbText(x.ram_free_min)}</td>
                    <td>{mbText(x.queue_mb_max)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          )}
          <p className="muted small">المعالج كنسبة من الجهاز كله. الهدف على الأجهزة القديمة: أقل من 60 ميجا وأقل من 2% في المتوسط.</p>
        </>
      )}
    </div>
  )
}

function Logs({ list }) {
  const [open, setOpen] = useState(null)
  const [file, setFile] = useState(null)
  const [err, setErr] = useState(null)
  async function show(id) {
    setErr(null)
    try { const l = await monitor.deviceLog(id); setOpen(l); setFile(Object.keys(l.files)[0] || null) } catch (e) { setErr(e) }
  }
  function download() {
    const text = Object.entries(open.files).map(([k, v]) => `===== ${k} =====\n${v}`).join('\n\n')
    const a = document.createElement('a')
    a.href = URL.createObjectURL(new Blob([text], { type: 'text/plain;charset=utf-8' }))
    a.download = `raqeeb-logs-${open.id}.txt`
    a.click(); setTimeout(() => URL.revokeObjectURL(a.href), 1000)
  }
  return (
    <div className="mon-logs">
      <h3>سجلات البرنامج</h3>
      <p className="muted small">دوس «ابعت السجلات» فوق، والجهاز بيبعت آخر جزء من ملفات السجل بتاعته مع أول اتصال. بنحتفظ بآخر 5 مرات لمدة 30 يوم.</p>
      {err && <ErrorBox error={err} />}
      {!list.length ? <Empty>لسه مفيش سجلات.</Empty> : (
        <ul className="mon-events">
          {list.map((l) => (
            <li key={l.id}>
              <span className="mono small">{dateTime(l.at)}</span>
              <span className="small muted">{Object.keys(l.files || {}).length} ملف</span>
              <button className="btn btn-sm" onClick={() => show(l.id)}>اعرض</button>
            </li>
          ))}
        </ul>
      )}
      {open && (
        <div className="mon-log-view">
          <div className="row-gap">
            <span className="chips">
              {Object.keys(open.files).map((k) => <button key={k} className={file === k ? 'chip active' : 'chip'} onClick={() => setFile(k)}>{k}</button>)}
            </span>
            <button className="btn btn-sm" onClick={download}>⇩ تنزيل</button>
            <button className="btn btn-sm" onClick={() => setOpen(null)}>قفل</button>
          </div>
          <pre dir="ltr">{file ? open.files[file] : ''}</pre>
        </div>
      )}
    </div>
  )
}

function DeviceDetail({ device, employees, manage, onChanged }) {
  const { data, error, reload } = useLoad(() => monitor.device(device.id), [device.id])
  const [emp, setEmp] = useState(device.employee_id || '')
  const [ring, setRing] = useState(device.ring)
  const a = useAction()
  const active = employees.filter((e) => e.active)
  async function save(status = device.status) {
    if (status === 'revoked' && !window.confirm(`إيقاف الجهاز ${device.hostname}؟ البرنامج هيتمنع يبعت أي بيانات لحد ما تشغّله تاني.`)) return
    const ok = await a.run(() => monitor.setDevice(device.id, emp ? Number(emp) : null, ring, status))
    if (ok !== undefined) onChanged()
  }
  async function command(kind) {
    if (kind === 'uninstall' && !window.confirm(`إزالة البرنامج من ${device.hostname}؟ المتابعة على الجهاز ده هتقف خالص.`)) return
    const r = await a.run(() => monitor.command(device.id, kind), `اتبعت الأمر «${COMMAND[kind]}» — هيتنفذ أول ما الجهاز يتصل`)
    if (r !== undefined) reload()
  }
  return (
    <div className="mon-device">
      {manage && (
        <div className="mon-device-controls">
          <label className="field">الموظف الأساسي
            <select value={emp} onChange={(e) => setEmp(e.target.value)}>
              <option value="">— من غير —</option>
              {active.map((e) => <option key={e.id} value={e.id}>{e.full_name}</option>)}
            </select>
          </label>
          <label className="field">التحديثات
            <select value={ring} onChange={(e) => setRing(e.target.value)}>
              <option value="stable">عادية</option>
              <option value="pilot">تجريبي</option>
            </select>
          </label>
          <div className="row-gap">
            <button className="btn btn-primary btn-sm" disabled={a.busy} onClick={() => save()}>حفظ</button>
            {device.status === 'active'
              ? <button className="btn btn-sm mon-danger" disabled={a.busy} onClick={() => save('revoked')}>إيقاف الجهاز</button>
              : <button className="btn btn-sm" disabled={a.busy} onClick={() => save('active')}>تشغيل الجهاز تاني</button>}
          </div>
          {device.status === 'active' && (
            <div className="row-gap mon-commands">
              <span className="muted small">أوامر:</span>
              {Object.entries(COMMAND).map(([k, l]) => (
                <button key={k} className={`btn btn-sm ${k === 'uninstall' ? 'mon-danger' : ''}`} disabled={a.busy} onClick={() => command(k)}>{l}</button>
              ))}
            </div>
          )}
          <ActionMsg a={a} />
        </div>
      )}
      <div className="mon-device-info small">
        <span>اتسجل {dateTime(device.enrolled_at)}</span>
        <span>آخر اتصال {dateTime(device.last_seen_at)}</span>
        {device.last_ip && <span dir="ltr">IP {device.last_ip}</span>}
        <span className="mono" dir="ltr">{device.id}</span>
      </div>
      {device.users.length > 0 && (
        <>
          <h3>مستخدمي ويندوز على الجهاز</h3>
          <p className="muted small">لو أكتر من موظف بيستخدموا نفس الجهاز بحسابات ويندوز مختلفة، حدد كل حساب لمين.</p>
          <table className="table table-compact">
            <thead><tr><th>حساب ويندوز</th><th>آخر ظهور</th><th>الموظف</th></tr></thead>
            <tbody>{device.users.map((u) => <WinUser key={u.win_sid} device={device} u={u} employees={active} manage={manage} onChanged={onChanged} />)}</tbody>
          </table>
        </>
      )}
      {error ? <ErrorBox error={error} /> : !data ? <Loading /> : (
        <div className="grid-2 mt">
          <div>
            <h3>آخر الأحداث</h3>
            {!data.events.length ? <Empty>مفيش.</Empty> : (
              <ul className="mon-events">
                {data.events.slice(0, 30).map((e, i) => (
                  <li key={i}><span className="mono small">{dateTime(e.at)}</span><span className={`badge badge-${eventTone(e.kind)}`}>{eventLabel(e.kind)}</span></li>
                ))}
              </ul>
            )}
          </div>
          <div>
            <h3>الأوامر</h3>
            {!data.commands.length ? <Empty>مفيش أوامر.</Empty> : (
              <table className="table table-compact">
                <tbody>
                  {data.commands.map((c) => (
                    <tr key={c.id}>
                      <td>{COMMAND[c.kind] || c.kind}<div className="muted small">{c.by || ''} · {dateTime(c.created_at)}</div></td>
                      <td>{c.done_at ? (c.ok ? <span className="badge badge-ok">تم</span> : <span className="badge badge-bad" title={c.result || ''}>فشل</span>)
                        : c.delivered_at ? <span className="badge badge-warn">وصل</span> : <span className="badge badge-muted">مستني الجهاز</span>}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            )}
            <p className="muted small">آخر 7 أيام: {data.queue.batches_7d} دفعة بيانات، {data.queue.rejected_7d} سطر مرفوض.</p>
          </div>
          <Health device={device} days={data.health_days || []} />
          {manage && data.logs && <Logs list={data.logs} />}
        </div>
      )}
    </div>
  )
}

function WinUser({ device, u, employees, manage, onChanged }) {
  const [emp, setEmp] = useState(u.employee_id || '')
  const a = useAction()
  return (
    <tr>
      <td>{u.win_name || '—'}<div className="mono small muted" dir="ltr">{u.win_sid}</div></td>
      <td>{dateTime(u.last_seen)}</td>
      <td>
        {manage ? (
          <span className="row-gap">
            <select value={emp} onChange={(e) => setEmp(e.target.value)} aria-label="الموظف">
              <option value="">الموظف الأساسي للجهاز</option>
              {employees.map((e) => <option key={e.id} value={e.id}>{e.full_name}</option>)}
            </select>
            <button className="btn btn-sm" disabled={a.busy || String(emp) === String(u.employee_id || '')}
              onClick={async () => { if (await a.run(() => monitor.setDeviceUser(device.id, u.win_sid, emp ? Number(emp) : null)) !== undefined) onChanged() }}>حفظ</button>
            {a.error && <span className="badge badge-bad">{errorText(a.error)}</span>}
          </span>
        ) : (employees.find((e) => e.id === u.employee_id)?.full_name || 'الموظف الأساسي')}
      </td>
    </tr>
  )
}

// ================================================================ الموظفين والأقسام
function People() {
  const emps = useLoad(() => monitor.employees(), [])
  const groups = useLoad(() => monitor.groups(), [])
  const people = useLoad(() => monitor.people(), [])
  const [edit, setEdit] = useState(null)   // employee being edited, or {} for a new one
  const [gEdit, setGEdit] = useState(null)
  const reload = () => { emps.reload(); groups.reload() }
  if (emps.error || groups.error) return <ErrorBox error={emps.error || groups.error} onRetry={reload} />
  if (!emps.data || !groups.data) return <Loading />
  const gName = Object.fromEntries(groups.data.map((g) => [g.id, g.name]))
  return (
    <div className="grid-2 mon-people">
      <div className="card">
        <div className="mon-card-title"><h2>الأقسام</h2><button className="btn btn-sm" onClick={() => setGEdit({ supervisors: [], active: true })}>+ قسم</button></div>
        <p className="muted small">المشرف على قسم بيشوف موظفي القسم ده بس (لو عنده صلاحية «يتابع موظفي الأقسام اللي هو مشرف عليها»).</p>
        {gEdit && <GroupForm g={gEdit} people={people.data || []} onDone={(saved) => { setGEdit(null); if (saved) reload() }} />}
        {!groups.data.length ? <Empty>مفيش أقسام.</Empty> : (
          <table className="table table-compact">
            <tbody>
              {groups.data.map((g) => (
                <tr key={g.id} className="row-link" onClick={() => setGEdit(g)}>
                  <td className="strong">{g.name} {!g.active && <span className="badge badge-muted">موقوف</span>}</td>
                  <td className="small muted">{g.supervisors.map((s) => people.data?.find((p) => p.id === s)?.name || '…').join('، ') || 'من غير مشرف'}</td>
                  <td>{emps.data.filter((e) => e.group_id === g.id && e.active).length} موظف</td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </div>
      <div className="card">
        <div className="mon-card-title"><h2>الموظفين</h2><button className="btn btn-sm" onClick={() => setEdit({ active: true })}>+ موظف</button></div>
        {edit && <EmployeeForm e={edit} groups={groups.data} people={people.data || []} onDone={(saved) => { setEdit(null); if (saved) reload() }} />}
        {!emps.data.length ? <Empty>لسه مفيش موظفين.</Empty> : (
          <table className="table table-compact">
            <thead><tr><th>الاسم</th><th>القسم</th><th>أجهزة</th><th>الموافقة</th><th /></tr></thead>
            <tbody>
              {emps.data.map((e) => (
                <tr key={e.id} className={e.active ? '' : 'dim'}>
                  <td className="strong">{e.full_name}{e.code && <span className="muted small"> · {e.code}</span>}</td>
                  <td>{gName[e.group_id] || '—'}</td>
                  <td>{e.devices}</td>
                  <td>{e.consent_at ? <span className="badge badge-ok" title="وقّع إقرار المتابعة">{e.consent_at}</span> : <span className="badge badge-warn">مفيش</span>}</td>
                  <td className="row-gap">
                    <button className="btn btn-link btn-sm" onClick={() => setEdit(e)}>تعديل</button>
                    <button className="btn btn-link btn-sm" onClick={() => go(`monitor/day/${e.id}?d=${cairoToday()}`)}>يومه</button>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </div>
    </div>
  )
}

function GroupForm({ g, people, onDone }) {
  const [name, setName] = useState(g.name || '')
  const [sup, setSup] = useState(g.supervisors || [])
  const [active, setActive] = useState(g.active ?? true)
  const a = useAction()
  const toggle = (id) => setSup((s) => (s.includes(id) ? s.filter((x) => x !== id) : [...s, id]))
  return (
    <form className="mon-form" onSubmit={async (ev) => { ev.preventDefault(); if (await a.run(() => monitor.saveGroup(g.id || null, name, sup, active)) !== undefined) onDone(true) }}>
      <label className="field">اسم القسم <input value={name} onChange={(e) => setName(e.target.value)} required minLength={2} /></label>
      <div className="field">المشرفين
        <div className="mon-checks">
          {people.map((p) => (
            <label key={p.id} title={p.can_view_group || p.role === 'admin' ? '' : 'محتاج صلاحية متابعة الأقسام علشان يشوف حاجة'}>
              <input type="checkbox" checked={sup.includes(p.id)} onChange={() => toggle(p.id)} /> {p.name}
              {!p.can_view_group && p.role !== 'admin' && <span className="badge badge-muted">من غير صلاحية</span>}
            </label>
          ))}
        </div>
      </div>
      {g.id && <label className="mon-inline"><input type="checkbox" checked={active} onChange={(e) => setActive(e.target.checked)} /> القسم شغّال</label>}
      <ActionMsg a={a} />
      <div className="row-gap">
        <button className="btn btn-primary btn-sm" disabled={a.busy}>حفظ</button>
        <button type="button" className="btn btn-sm btn-ghost" onClick={() => onDone(false)}>إلغاء</button>
      </div>
    </form>
  )
}

function EmployeeForm({ e, groups, people, onDone }) {
  const [v, setV] = useState({ full_name: '', code: '', group_id: '', profile_id: '', consent_at: '', notes: '', active: true, ...e })
  const a = useAction()
  const set = (k) => (ev) => setV((x) => ({ ...x, [k]: ev.target.type === 'checkbox' ? ev.target.checked : ev.target.value }))
  return (
    <form className="mon-form" onSubmit={async (ev) => { ev.preventDefault(); if (await a.run(() => monitor.saveEmployee(e.id || null, { ...v, group_id: v.group_id ? Number(v.group_id) : null })) !== undefined) onDone(true) }}>
      <div className="field-row">
        <label className="field">الاسم <input value={v.full_name} onChange={set('full_name')} required minLength={2} maxLength={100} /></label>
        <label className="field">كود الموظف <input value={v.code || ''} onChange={set('code')} dir="ltr" /></label>
      </div>
      <div className="field-row">
        <label className="field">القسم
          <select value={v.group_id || ''} onChange={set('group_id')}>
            <option value="">— من غير —</option>
            {groups.map((g) => <option key={g.id} value={g.id}>{g.name}</option>)}
          </select>
        </label>
        <label className="field">حسابه على الموقع (لو عنده)
          <select value={v.profile_id || ''} onChange={set('profile_id')}>
            <option value="">— مفيش —</option>
            {people.map((p) => <option key={p.id} value={p.id}>{p.name}</option>)}
          </select>
        </label>
      </div>
      <div className="field-row">
        <label className="field">تاريخ توقيع إقرار المتابعة <input type="date" value={v.consent_at || ''} onChange={set('consent_at')} /></label>
        <label className="field">ملاحظات <input value={v.notes || ''} onChange={set('notes')} /></label>
      </div>
      {e.id && <label className="mon-inline"><input type="checkbox" checked={v.active} onChange={set('active')} /> موظف حالي (لو شلت العلامة مش هيظهر في الحضور)</label>}
      <ActionMsg a={a} />
      <div className="row-gap">
        <button className="btn btn-primary btn-sm" disabled={a.busy}>حفظ</button>
        <button type="button" className="btn btn-sm btn-ghost" onClick={() => onDone(false)}>إلغاء</button>
      </div>
    </form>
  )
}

// ================================================================ الإعدادات (السياسات)
const DAYS = [[6, 'السبت'], [0, 'الأحد'], [1, 'الاتنين'], [2, 'التلات'], [3, 'الأربع'], [4, 'الخميس'], [5, 'الجمعة']]
// key, label, kind, [min, max], hint
const KEYS = [
  ['work_days', 'أيام الشغل', 'days'],
  ['work_start', 'بداية المواعيد', 'time'],
  ['work_end', 'نهاية المواعيد', 'time'],
  ['idle_after_seconds', 'يتحسب خامل بعد (ثانية) من غير ماوس ولا كيبورد', 'number', [30, 3600], 'القراءة من غير لمس الماوس لحد المدة دي بتتحسب شغل'],
  ['screenshots_per_hour', 'لقطات الشاشة في الساعة', 'number', [0, 30], 'في أوقات عشوائية. 0 = من غير لقطات'],
  ['screenshots_outside_hours', 'لقطات برة مواعيد الشغل كمان', 'bool'],
  ['screenshot_blur', 'تغبيش اللقطات (للخصوصية)', 'bool'],
  ['screenshot_max_width', 'أقصى عرض للّقطة (بكسل)', 'number', [640, 3840], 'أصغر = أخف على النت والسيرفر'],
  ['screenshot_quality', 'جودة اللقطة', 'number', [20, 95]],
  ['screenshot_keep_days', 'الاحتفاظ باللقطات (يوم)', 'number', [7, 365], 'بعد المدة دي اللقطات بتتمسح من السيرفر لوحدها'],
  ['track_titles', 'تسجيل أسماء النوافذ (المواقع والملفات)', 'bool'],
  ['tray_icon', 'إظهار العلامة الحمرا جنب الساعة', 'bool', null, 'الموظف عارف إنه متابَع — يفضل تفضل ظاهرة'],
  ['break_button', 'زرار «ابدأ استراحة» في أيقونة البرنامج', 'bool', null, 'الموظف بيختار: استراحة، صلاة، غدا — ودقايقها بتتحسب استراحة مش خامل'],
  ['break_max_minutes', 'أقصى مدة للاستراحة (دقيقة)', 'number', [0, 240], 'بعدها الاستراحة بتخلص لوحدها. 0 = من غير حد (السيرفر بيقفلها بعد 4 ساعات)'],
  ['ask_away', 'سؤال «كنت فين؟» بعد الغياب', 'bool', null, 'لما يرجع للجهاز بعد غياب في مواعيد الشغل: اجتماع، مكالمة شغل، شغل بعيد عن الجهاز…'],
  ['ask_away_minutes', 'يتسأل «كنت فين؟» بعد غياب (دقيقة)', 'number', [5, 240]],
  ['heartbeat_seconds', 'الجهاز يطمّن السيرفر كل (ثانية)', 'number', [30, 300]],
  ['upload_seconds', 'إرسال البيانات كل (ثانية)', 'number', [30, 3600]],
]

function Policies() {
  const pol = useLoad(() => monitor.policies(), [])
  const groups = useLoad(() => monitor.groups(), [])
  const emps = useLoad(() => monitor.employees(), [])
  const [level, setLevel] = useState('company:')
  if (pol.error) return <ErrorBox error={pol.error} onRetry={pol.reload} />
  if (!pol.data || !groups.data || !emps.data) return <Loading />
  const company = pol.data.levels.find((l) => l.scope === 'company')?.settings || {}
  const [scope, target] = level.split(':')
  const stored = scope === 'company' ? company
    : pol.data.levels.find((l) => l.scope === scope && String(scope === 'group' ? l.group_id : l.employee_id) === target)?.settings || {}
  const overrides = pol.data.levels.filter((l) => l.scope !== 'company')
  const nameOf = (l) => (l.scope === 'group' ? `قسم: ${groups.data.find((g) => g.id === l.group_id)?.name || l.group_id}`
    : `موظف: ${emps.data.find((e) => e.id === l.employee_id)?.full_name || l.employee_id}`)
  return (
    <>
      <div className="card">
        <div className="row-gap">
          <label className="field mon-level">الإعدادات لـ
            <select value={level} onChange={(e) => setLevel(e.target.value)}>
              <option value="company:">الشركة كلها (الأساس)</option>
              <optgroup label="قسم">{groups.data.map((g) => <option key={g.id} value={`group:${g.id}`}>{g.name}</option>)}</optgroup>
              <optgroup label="موظف">{emps.data.filter((e) => e.active).map((e) => <option key={e.id} value={`employee:${e.id}`}>{e.full_name}</option>)}</optgroup>
            </select>
          </label>
        </div>
        <p className="muted small">الترتيب: الشركة ← القسم ← الموظف. أي إعداد مش متغيّر في القسم أو الموظف بياخد قيمة اللي فوقه. الأجهزة بتستلم التغيير في خلال دقايق من غير ما حد يلمسها.</p>
        {overrides.length > 0 && (
          <div className="chips">
            {overrides.map((l) => {
              const k = `${l.scope}:${l.scope === 'group' ? l.group_id : l.employee_id}`
              return <button key={k} className={level === k ? 'chip active' : 'chip'} onClick={() => setLevel(k)}>{nameOf(l)} ({Object.keys(l.settings).length})</button>
            })}
          </div>
        )}
      </div>
      <PolicyForm key={level} scope={scope} target={target ? Number(target) : null} stored={stored} company={company} onSaved={pol.reload} />
    </>
  )
}

function PolicyForm({ scope, target, stored, company, onSaved }) {
  const isCompany = scope === 'company'
  const [on, setOn] = useState(() => (isCompany ? KEYS.map(([k]) => k) : Object.keys(stored)))
  const [v, setV] = useState(() => ({ ...company, ...stored }))
  const a = useAction()
  useEffect(() => { a.clear() }, [scope, target])   // eslint-disable-line react-hooks/exhaustive-deps
  const set = (k, val) => setV((x) => ({ ...x, [k]: val }))
  async function save() {
    const out = {}
    for (const [k, , kind] of KEYS) {
      if (!on.includes(k)) continue
      out[k] = kind === 'number' ? Number(v[k]) : v[k]
    }
    if (isCompany) out.timezone = company.timezone || 'Africa/Cairo'
    if (await a.run(() => monitor.setPolicy(scope, target, out), 'اتحفظت — الأجهزة هتاخدها في خلال دقايق') !== undefined) onSaved()
  }
  return (
    <div className="card">
      <table className="table mon-policy">
        <tbody>
          {KEYS.map(([k, label, kind, range, hint]) => {
            const enabled = on.includes(k)
            return (
              <tr key={k} className={enabled ? '' : 'mon-inherited'}>
                {!isCompany && (
                  <td className="mon-policy-on">
                    <label title="غيّر الإعداد ده للمستوى ده"><input type="checkbox" checked={enabled}
                      onChange={(e) => setOn((s) => (e.target.checked ? [...s, k] : s.filter((x) => x !== k)))} /></label>
                  </td>
                )}
                <td>{label}{hint && <div className="muted small">{hint}</div>}</td>
                <td>
                  <PolicyInput kind={kind} range={range} value={enabled ? v[k] : company[k]} disabled={!enabled} onChange={(val) => set(k, val)} />
                  {!isCompany && !enabled && <span className="muted small"> (زي الشركة)</span>}
                </td>
              </tr>
            )
          })}
        </tbody>
      </table>
      <ActionMsg a={a} />
      <div className="row-gap">
        <button className="btn btn-primary" disabled={a.busy} onClick={save}>حفظ</button>
        {!isCompany && Object.keys(stored).length > 0 && (
          <button className="btn btn-ghost" disabled={a.busy} onClick={async () => { if (await a.run(() => monitor.setPolicy(scope, target, {}), 'رجعت لإعدادات اللي فوقها') !== undefined) { setOn([]); onSaved() } }}>
            إلغاء كل التغييرات للمستوى ده
          </button>
        )}
      </div>
    </div>
  )
}

function PolicyInput({ kind, range, value, disabled, onChange }) {
  if (kind === 'bool') return <input type="checkbox" checked={!!value} disabled={disabled} onChange={(e) => onChange(e.target.checked)} />
  if (kind === 'time') return <input type="time" value={value || ''} disabled={disabled} onChange={(e) => onChange(e.target.value)} />
  if (kind === 'days') {
    const days = Array.isArray(value) ? value : []
    return (
      <span className="mon-days">
        {DAYS.map(([d, l]) => (
          <label key={d} className={days.includes(d) ? 'on' : ''}>
            <input type="checkbox" disabled={disabled} checked={days.includes(d)}
              onChange={(e) => onChange(e.target.checked ? [...days, d].sort() : days.filter((x) => x !== d))} />{l}
          </label>
        ))}
      </span>
    )
  }
  return <input type="number" className="mon-num" value={value ?? ''} min={range?.[0]} max={range?.[1]} disabled={disabled} onChange={(e) => onChange(e.target.value)} />
}

// ================================================================ التحديثات
function Releases() {
  const { data, error, reload } = useLoad(() => monitor.releases(), [])
  if (error) return <ErrorBox error={error} onRetry={reload} />
  if (!data) return <Loading />
  return (
    <>
      <p className="muted">النسخ الجديدة بتتبني وتتوقّع تلقائيًا من GitHub وتنزل هنا. التجريبي بيستلمها الأول؛ لما تطمن خليها «عادي» علشان توصل لكل الأجهزة. «سحب» بيرجّع الأجهزة للنسخة اللي قبلها.</p>
      {!data.length ? <Empty>لسه مفيش نسخ منشورة.</Empty> : (
        <div className="table-wrap">
          <table className="table">
            <thead><tr><th>النسخة</th><th>اتنشرت</th><th>أجهزة عليها</th><th>لمين</th><th>نسبة الأجهزة</th><th>الحالة</th><th /></tr></thead>
            <tbody>{data.map((r) => <ReleaseRow key={r.version} r={r} onChanged={reload} />)}</tbody>
          </table>
        </div>
      )}
    </>
  )
}

function ReleaseRow({ r, onChanged }) {
  const [ring, setRing] = useState(r.ring)
  const [rollout, setRollout] = useState(r.rollout_percent)
  const a = useAction()
  const save = async (yanked = r.yanked) => {
    if (yanked && !r.yanked && !window.confirm(`سحب النسخة ${r.version}؟ الأجهزة اللي عليها هترجع للنسخة اللي قبلها.`)) return
    if (await a.run(() => monitor.setRelease(r.version, ring, Number(rollout), yanked)) !== undefined) onChanged()
  }
  const dirty = ring !== r.ring || Number(rollout) !== r.rollout_percent
  return (
    <tr className={r.yanked ? 'dim' : ''}>
      <td className="mono strong">{r.version}{r.notes && <div className="muted small">{r.notes}</div>}</td>
      <td>{dateTime(r.created_at)}<div className="muted small">{r.size ? `${(r.size / 1048576).toFixed(1)} MB` : ''}</div></td>
      <td>{r.devices}</td>
      <td>
        <select value={ring} onChange={(e) => setRing(e.target.value)} aria-label="لمين">
          <option value="pilot">التجريبي بس</option>
          <option value="stable">كل الأجهزة</option>
        </select>
      </td>
      <td><input type="number" className="mon-num" min={0} max={100} value={rollout} onChange={(e) => setRollout(e.target.value)} aria-label="النسبة" />%</td>
      <td>{r.yanked ? <span className="badge badge-bad">مسحوبة</span> : <span className="badge badge-ok">متاحة</span>}</td>
      <td className="row-gap">
        <button className="btn btn-sm btn-primary" disabled={a.busy || !dirty} onClick={() => save()}>حفظ</button>
        {r.yanked ? <button className="btn btn-sm" disabled={a.busy} onClick={() => save(false)}>إرجاع</button>
          : <button className="btn btn-sm mon-danger" disabled={a.busy} onClick={() => save(true)}>سحب</button>}
        {a.error && <span className="badge badge-bad">{errorText(a.error)}</span>}
      </td>
    </tr>
  )
}

// ================================================================ سجل التدقيق
const ACTION = {
  screenshot_viewed: 'فتح لقطة شاشة', device_enrolled: 'تسجيل جهاز', device_set: 'تعديل جهاز', device_user_set: 'ربط حساب ويندوز',
  policy_set: 'تغيير الإعدادات', release_published: 'نشر نسخة', release_set: 'تعديل نسخة', command: 'أمر لجهاز',
  group_saved: 'حفظ قسم', employee_saved: 'حفظ موظف', enroll_code_created: 'عمل كود تسجيل',
  alert_handled: 'التعامل مع تنبيه', alert_rule_set: 'تعديل قاعدة تنبيه', logs_viewed: 'فتح سجلات جهاز',
  period_reviewed: 'مراجعة استراحة أو «كنت فين؟»',
}
function Audit() {
  const [pages, setPages] = useState([])
  const [before, setBefore] = useState(null)
  const { data, error, loading, reload } = useLoad(() => monitor.audit(before, 100), [before])
  useEffect(() => { if (data) setPages((p) => (before === null ? [data] : [...p, data])) }, [data])   // eslint-disable-line react-hooks/exhaustive-deps
  const rows = pages.flat()
  if (error) return <ErrorBox error={error} onRetry={reload} />
  if (!rows.length && loading) return <Loading />
  return (
    <>
      <p className="muted">كل حاجة اتعملت في المتابعة: مين فتح لقطة شاشة، مين غيّر إعداد أو وقف جهاز. السجل ده مينفعش يتعدل ولا يتمسح.</p>
      {!rows.length ? <Empty>السجل فاضي.</Empty> : (
        <div className="table-wrap">
          <table className="table table-compact">
            <thead><tr><th>الوقت</th><th>مين</th><th>عمل إيه</th><th>على</th><th>تفاصيل</th></tr></thead>
            <tbody>
              {rows.map((r) => (
                <tr key={r.id}>
                  <td className="nowrap">{dateTime(r.at)}</td>
                  <td>{r.actor || <span className="muted">النظام</span>}</td>
                  <td>{ACTION[r.action] || r.action}</td>
                  <td className="mono small" dir="ltr">{r.target || ''}</td>
                  <td className="small muted mon-detail">{r.detail?.taken_at ? `لقطة ${clock(r.detail.taken_at)} · ` : ''}{auditDetail(r.detail)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
      {data?.length === 100 && <button className="btn mt" disabled={loading} onClick={() => setBefore(rows[rows.length - 1].id)}>أقدم</button>}
    </>
  )
}
function auditDetail(d) {
  if (!d || typeof d !== 'object') return ''
  return Object.entries(d).filter(([k]) => k !== 'taken_at').map(([k, v]) => `${k}: ${typeof v === 'object' ? JSON.stringify(v) : v}`).join(' · ')
}
