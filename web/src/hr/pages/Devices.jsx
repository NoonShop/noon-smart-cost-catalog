import React, { useMemo, useState } from 'react';
import { supabase, audit } from '../lib/supabase.js';
import { empPin, deviceName } from '../lib/data.js';
import { ago } from '../lib/format.js';
import { toast } from '../components/ui.jsx';

const norm = (s) => String(s || '').toLowerCase().replace(/[^\p{L}\p{N}]+/gu, ' ').trim();

function DeviceCard({ d, ctx, me, reload }) {
  const [name, setName] = useState(d.name || '');
  const ok = d.last_seen && Date.now() - new Date(d.last_seen).getTime() < 20 * 60000;
  const users = ctx.deviceUsers.filter((u) => u.device_sn === d.serial).length;
  async function save() {
    const { error } = await supabase.from('hr_devices').update({ name: name || null }).eq('serial', d.serial);
    if (error) return toast(error.message);
    await audit(me.id, 'device_rename', { serial: d.serial, name }); toast('اتحفظ'); reload();
  }
  return (
    <div className="card">
      <div className="between"><h3>{d.name || `جهاز ${d.serial}`}</h3><span className={`chip ${ok ? 'c-green' : 'c-amber'}`}>{ok ? 'متوصل' : 'مقطوع'}</span></div>
      <div className="muted small">الرقم التسلسلي {d.serial} · آخر اتصال {ago(d.last_seen)} · {users} موظف متسجل عليه</div>
      <div style={{ display: 'flex', gap: 8 }}>
        <input className="in" placeholder="سمّيه (مثلاً: المعرض، المخزن)" value={name} onChange={(e) => setName(e.target.value)} />
        <button className="btn" onClick={save}>احفظ</button>
      </div>
    </div>
  );
}

export default function Devices({ me, ctx, reload }) {
  const [onlyOpen, setOnlyOpen] = useState(true);
  const [busy, setBusy] = useState(null);
  const multi = ctx.devices.length > 1;

  const rows = useMemo(() => {
    const map = new Map();
    for (const u of ctx.deviceUsers) map.set(`${u.device_sn}|${u.pin}`, { sn: u.device_sn, pin: u.pin, name: u.name, punches: 0 });
    for (const p of ctx.punches) {
      const k = `${p.device_sn}|${p.device_user_id}`;
      if (!map.has(k)) map.set(k, { sn: p.device_sn, pin: p.device_user_id, name: null, punches: 0 });
      map.get(k).punches++;
    }
    return [...map.values()].map((r) => {
      const exact = ctx.employees.find((e) => e.device_sn === r.sn && empPin(e) === r.pin);
      const loose = !exact && ctx.employees.find((e) => !e.device_sn && empPin(e) === r.pin);
      const suggest = !exact && r.name ? ctx.employees.find((e) => !e.device_sn && norm(e.full_name) && (norm(e.full_name).includes(norm(r.name)) || norm(r.name).includes(norm(e.full_name).split(' ')[0]))) : null;
      return { ...r, exact, loose, suggest };
    }).sort((a, b) => (a.sn + a.pin.padStart(8, '0')).localeCompare(b.sn + b.pin.padStart(8, '0')));
  }, [ctx]);

  const open = rows.filter((r) => !r.exact && !(r.loose && !multi));
  const list = onlyOpen ? open : rows;

  async function link(r, empId) {
    setBusy(r.sn + r.pin);
    const { error } = await supabase.from('hr_employees').update({ device_sn: r.sn || null, device_user_id: r.pin }).eq('id', empId);
    setBusy(null);
    if (error) return toast(error.message.includes('duplicate') ? 'الرقم ده متربط بموظف تاني على نفس الجهاز' : error.message);
    await audit(me.id, 'device_link', { sn: r.sn, pin: r.pin, employee: empId }); toast('اتربط'); reload();
  }
  async function createEmp(r) {
    const name = r.name || window.prompt('اسم الموظف؟');
    if (!name) return;
    const codes = new Set(ctx.employees.map((e) => String(e.code)));
    let code = r.pin; let i = 2;
    while (codes.has(code)) code = `${r.pin}-${i++}`;
    setBusy(r.sn + r.pin);
    const { error } = await supabase.from('hr_employees').insert({ code, full_name: name, device_sn: r.sn || null, device_user_id: r.pin, shift_id: ctx.shifts[0]?.id || null });
    setBusy(null);
    if (error) return toast(error.message);
    await audit(me.id, 'employee_from_device', { sn: r.sn, pin: r.pin, name, code }); toast(`اتعمل موظف بالكود ${code}`); reload();
  }

  return (
    <div className="page">
      <div className="between"><h1>أجهزة البصمة</h1><button className="btn" onClick={reload}>تحديث</button></div>
      {ctx.devices.length === 0 && <div className="card"><div className="empty">لسه مفيش جهاز بعت للموقع. اربط الأجهزة من صفحة «الحضور».</div></div>}
      <div className="grid3" style={{ gridTemplateColumns: 'repeat(auto-fill, minmax(320px, 1fr))' }}>
        {ctx.devices.map((d) => <DeviceCard key={d.serial} d={d} ctx={ctx} me={me} reload={reload} />)}
      </div>

      <div className="card">
        <div className="between">
          <div className="stack" style={{ gap: 2 }}><h2>ربط أرقام البصمة بالموظفين</h2>
            <div className="muted small">نفس الرقم ممكن يتكرر على جهازين لموظفين مختلفين. كل رقم هنا مربوط بالجهاز بتاعه، فمش هيتلخبط مع التاني.</div></div>
          <label className="check"><input type="checkbox" checked={onlyOpen} onChange={(e) => setOnlyOpen(e.target.checked)} /> اللي لسه مش متربط بس ({open.length})</label>
        </div>
        <div className="scroll">
          <table className="t">
            <thead><tr><th scope="col">الجهاز</th><th scope="col">الرقم</th><th scope="col">الاسم على الجهاز</th><th scope="col">البصمات</th><th scope="col">الموظف</th></tr></thead>
            <tbody>{list.map((r) => (
              <tr key={r.sn + '|' + r.pin}>
                <td>{deviceName(ctx, r.sn)}</td>
                <th scope="row">{r.pin}</th>
                <td>{r.name || <span className="muted">—</span>}</td>
                <td>{r.punches}</td>
                <td>
                  {r.exact ? <a href={`#/hr/employee/${r.exact.id}`} className="chip c-green">{r.exact.full_name}</a> : (
                    <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap', alignItems: 'center' }}>
                      {r.loose && <span className="chip c-amber">{multi ? `${r.loose.full_name}؟ (مش محدد الجهاز)` : r.loose.full_name}</span>}
                      {r.suggest && <button className="btn sm primary" disabled={busy === r.sn + r.pin} onClick={() => link(r, r.suggest.id)}>اربط بـ {r.suggest.full_name}</button>}
                      <select className="in" style={{ width: 180, height: 34 }} value="" onChange={(e) => e.target.value && link(r, e.target.value)} aria-label="اختار موظف">
                        <option value="">اربط بموظف…</option>
                        {ctx.employees.filter((e) => e.active).map((e) => <option key={e.id} value={e.id}>{e.full_name}</option>)}
                      </select>
                      <button className="btn sm" disabled={busy === r.sn + r.pin} onClick={() => createEmp(r)}>موظف جديد{r.name ? ` (${r.name})` : ''}</button>
                    </div>
                  )}
                </td>
              </tr>
            ))}</tbody>
          </table>
          {list.length === 0 && <div className="empty">كل الأرقام متربطة ✓</div>}
        </div>
      </div>
    </div>
  );
}
