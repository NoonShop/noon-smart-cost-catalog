import React, { useState } from 'react';

// الاستقطاعات: تأمينات، ضرايب، صندوق الشهداء، وأي قاعدة تضيفها. كل قاعدة على الكل أو على موظفين مختارين،
// وكل موظف ممكن يتشال من قاعدة أو يتحطله مبلغ بتاعه من صفحته.
const KINDS = { percent: 'نسبة %', fixed: 'مبلغ ثابت', tax: 'ضريبة بشرائح' };
const BASES = { insured: 'أجر الاشتراك التأميني', gross: 'المستحق (بعد الخصومات)', base: 'الأساسي' };

function Num({ label, value, onChange, step = 1, hint }) {
  return (
    <label className="f">{label}
      <input type="number" step={step} value={value ?? ''} onChange={(e) => onChange(e.target.value === '' ? null : +e.target.value)} />
      {hint && <span className="muted small">{hint}</span>}
    </label>
  );
}

function Brackets({ value, onChange }) {
  const rows = value || [];
  const set = (i, k, v) => onChange(rows.map((b, j) => (j === i ? { ...b, [k]: v } : b)));
  return (
    <div className="stack" style={{ gap: 6 }}>
      <span className="muted small">الشرائح (سنوي، بعد الإعفاء). آخر شريحة «لحد» فاضية = أي حاجة فوق.</span>
      {rows.map((b, i) => (
        <div key={i} className="grid3" style={{ gridTemplateColumns: '1fr 1fr auto', alignItems: 'end' }}>
          <Num label={i === 0 ? 'من 0 لحد' : `من ${rows[i - 1].upto ?? '…'} لحد`} value={b.upto} onChange={(v) => set(i, 'upto', v)} />
          <Num label="النسبة %" step={0.5} value={b.rate} onChange={(v) => set(i, 'rate', v)} />
          <button type="button" className="btn sm" onClick={() => onChange(rows.filter((_, j) => j !== i))} aria-label="امسح الشريحة">✕</button>
        </div>
      ))}
      <button type="button" className="btn sm" style={{ alignSelf: 'flex-start' }} onClick={() => onChange([...rows, { upto: null, rate: 0 }])}>+ شريحة</button>
    </div>
  );
}

function Rule({ rule, onChange, onDelete, employees }) {
  const [open, setOpen] = useState(false);
  const set = (k) => (v) => onChange({ ...rule, [k]: v });
  const picked = rule.employees || [];
  return (
    <div className="card flat" style={{ padding: 12, gap: 8 }}>
      <div className="between" style={{ flexWrap: 'wrap', gap: 8 }}>
        <label className="check" style={{ fontWeight: 700 }}><input type="checkbox" checked={!!rule.active} onChange={(e) => set('active')(e.target.checked)} /> {rule.name}</label>
        <span className="muted small">
          {KINDS[rule.kind]}{rule.kind === 'percent' ? ` · ${rule.rate}% من ${BASES[rule.base]}` : rule.kind === 'fixed' ? ` · ${rule.amount} ج.م` : ''}
          {' · '}{rule.scope === 'selected' ? `${picked.length} موظف مختار` : 'كل الموظفين'}
          {!rule.active && <span className="chip c-gray" style={{ marginInlineStart: 6 }}>موقوفة</span>}
        </span>
        <button type="button" className="btn sm" onClick={() => setOpen(!open)}>{open ? 'اقفل' : 'عدّل'}</button>
      </div>
      {open && (
        <div className="stack" style={{ gap: 8 }}>
          <label className="f">الاسم<input value={rule.name} onChange={(e) => set('name')(e.target.value)} /></label>
          <label className="f">النوع<select value={rule.kind} onChange={(e) => set('kind')(e.target.value)}>{Object.entries(KINDS).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></label>
          {rule.kind === 'percent' && <>
            <label className="f">بتتحسب من<select value={rule.base || 'gross'} onChange={(e) => set('base')(e.target.value)}>{Object.entries(BASES).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></label>
            <div className="grid2">
              <Num label="نسبة الموظف %" step={0.01} value={rule.rate} onChange={set('rate')} />
              <Num label="نسبة الشركة % (مابتتخصمش)" step={0.01} value={rule.employer_rate} onChange={set('employer_rate')} />
            </div>
            {rule.base === 'insured' && <div className="grid2">
              <Num label="أقل أجر اشتراك" value={rule.min_base} onChange={set('min_base')} />
              <Num label="أقصى أجر اشتراك" value={rule.max_base} onChange={set('max_base')} />
            </div>}
            <label className="check"><input type="checkbox" checked={!!rule.pre_tax} onChange={(e) => set('pre_tax')(e.target.checked)} /> بتتخصم من وعاء الضريبة قبل حسابها (زي التأمينات)</label>
          </>}
          {rule.kind === 'fixed' && <Num label="المبلغ في الشهر" value={rule.amount} onChange={set('amount')} />}
          {rule.kind === 'tax' && <>
            <Num label="الإعفاء الشخصي في السنة" value={rule.exemption} onChange={set('exemption')} hint="الضريبة = (المستحق − التأمينات) × 12 − الإعفاء، على الشرائح، ÷ 12" />
            <Brackets value={rule.brackets} onChange={set('brackets')} />
          </>}
          <div className="pills">
            <button type="button" className={`pill ${rule.scope !== 'selected' ? 'on' : ''}`} onClick={() => set('scope')('all')}>على كل الموظفين</button>
            <button type="button" className={`pill ${rule.scope === 'selected' ? 'on' : ''}`} onClick={() => set('scope')('selected')}>على موظفين أختارهم</button>
          </div>
          {rule.scope === 'selected' && (
            <div className="pills">{employees.map((e) => (
              <button type="button" key={e.id} className={`pill ${picked.includes(e.id) ? 'on' : ''}`}
                onClick={() => set('employees')(picked.includes(e.id) ? picked.filter((x) => x !== e.id) : [...picked, e.id])}>{e.full_name}</button>
            ))}</div>
          )}
          <div className="muted small">وأي موظف تقدر تشيله من القاعدة أو تحطله مبلغ بتاعه من صفحته ← تعديل البيانات ← الاستقطاعات.</div>
          <button type="button" className="btn sm danger" style={{ alignSelf: 'flex-start' }} onClick={onDelete}>امسح القاعدة</button>
        </div>
      )}
    </div>
  );
}

export default function Deductions({ value, onChange, employees }) {
  const list = value || [];
  const add = () => onChange([...list, { id: `d${Date.now().toString(36)}`, name: 'استقطاع جديد', active: false, kind: 'percent', base: 'gross', rate: 1, scope: 'all', employees: [] }]);
  return (
    <div className="card">
      <h2>الاستقطاعات (تأمينات وضرايب)</h2>
      <div className="muted small">بتتحسب على المستحق بعد خصومات الحضور، وبتطلع في المرتب وقسيمة الموظف. اللي عليها ✓ بس هي اللي شغالة. الأرقام الجاهزة من قوانين 2026، راجعها مع المحاسب قبل ما تشغّلها.</div>
      {list.map((r, i) => (
        <Rule key={r.id} rule={r} employees={employees} onChange={(v) => onChange(list.map((x, j) => (j === i ? v : x)))}
          onDelete={() => confirm(`تمسح «${r.name}»؟`) && onChange(list.filter((_, j) => j !== i))} />
      ))}
      <button type="button" className="btn" style={{ alignSelf: 'flex-start' }} onClick={add}>+ استقطاع جديد</button>
    </div>
  );
}

// في صفحة الموظف: أجر الاشتراك، وكل قاعدة: حسب القاعدة / مش عليه / عليه، ومبلغ بتاعه لو عاوز
export function EmployeeDeductions({ rules, emp, value, insured, onChange, onInsured }) {
  const o = value || {};
  const set = (id, patch) => {
    const next = { ...o, [id]: { ...(o[id] || {}), ...patch } };
    for (const k of Object.keys(next[id])) if (next[id][k] == null || next[id][k] === '' || next[id][k] === false) delete next[id][k];
    if (!Object.keys(next[id]).length) delete next[id];
    onChange(next);
  };
  const usable = (rules || []).filter((r) => r.active);
  return (
    <div className="stack" style={{ gap: 8 }}>
      <label className="f">أجر الاشتراك التأميني<input type="number" value={insured ?? ''} onChange={(e) => onInsured(e.target.value)} placeholder="فاضي = المرتب الأساسي" /></label>
      {usable.length === 0 && <div className="muted small">مفيش استقطاعات شغالة. بتتشغّل من القواعد.</div>}
      {usable.map((r) => {
        const mine = o[r.id] || {};
        const byRule = r.scope !== 'selected' || (r.employees || []).includes(emp?.id);
        const state = mine.off ? 'off' : mine.on ? 'on' : 'rule';
        return (
          <div key={r.id} className="grid3" style={{ gridTemplateColumns: '1.2fr 1fr 1fr', alignItems: 'end' }}>
            <label className="f">{r.name}
              <select value={state} onChange={(e) => set(r.id, { off: e.target.value === 'off' || null, on: e.target.value === 'on' || null })}>
                <option value="rule">{byRule ? 'عليه (القاعدة)' : 'مش عليه (القاعدة)'}</option>
                <option value="off">مش عليه</option>
                {!byRule && <option value="on">عليه</option>}
              </select>
            </label>
            {state !== 'off' && (byRule || state === 'on') && <label className="f">مبلغ بتاعه (اختياري)<input type="number" value={mine.amount ?? ''} onChange={(e) => set(r.id, { amount: e.target.value === '' ? null : +e.target.value })} placeholder="حسب القاعدة" /></label>}
          </div>
        );
      })}
    </div>
  );
}
