import { useState } from 'react'
import { savedMapping, saveMapping, importCatalog, importErrors } from '@api'
import { ErrorBox, Notice, Stat, can, go } from '../ui.jsx'
import { readTable, guessMapping, buildRows, analyzeRows, FIELDS } from '../lib/importer.js'

export default function Import({ profile }) {
  const [file, setFile] = useState(null)
  const [table, setTable] = useState(null)       // { headers, rows }
  const [mapping, setMapping] = useState({})
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState(null)
  const [report, setReport] = useState(null)
  const [errors, setErrors] = useState([])

  if (!can(profile, 'import')) return <Notice tone="warn">ليس لديك صلاحية استيراد كتالوج Noon — اطلبها من المدير.</Notice>

  async function onFile(e) {
    const f = e.target.files?.[0]
    if (!f) return
    setError(null); setReport(null); setErrors([]); setBusy(true)
    try {
      const t = await readTable(f)
      let saved = null
      try { saved = await savedMapping() } catch { /* not critical */ }
      setFile(f); setTable(t); setMapping(guessMapping(t.headers, saved))
    } catch (err) {
      setError(err); setFile(null); setTable(null)
    } finally {
      setBusy(false)
    }
  }

  const rows = table ? buildRows(table, mapping) : []
  const check = table ? analyzeRows(rows) : null

  async function runImport() {
    setBusy(true); setError(null)
    try {
      const used = Object.fromEntries(Object.entries(mapping).filter(([, v]) => v !== ''))
      const rep = await importCatalog(file.name, used, rows)
      setReport(rep)
      setErrors(rep.errors > 0 ? await importErrors(rep.import_run_id) : [])
      saveMapping(used).catch(() => {})
      setTable(null); setFile(null)
    } catch (err) {
      setError(err)
    } finally {
      setBusy(false)
    }
  }

  return (
    <>
      <header className="page-head"><h1>استيراد كتالوج Noon</h1></header>

      <section className="card">
        <h2>1. اختار الملف</h2>
        <p className="muted">ملف Excel (‎.xlsx) أو CSV من Noon. المنتجات بتتحدث بالـ SKU: الجديد يتضاف، والموجود يتحدث اسمه وسعره وتصنيفه ورابطه. التكلفة والخصم وعدد القطع مش بيتغيروا، ومفيش منتج بيتمسح.</p>
        <p className="muted small">الباركود بيتاخد من الملف اللي بترفعه (مثلًا ملف الكتالوج اللي نزّلته من هنا وكتبت فيه الباركود)، وهو اللي بيتربط بيه مع Odoo. المزامنة مع Noon نفسها مش بتجيب باركود (باركود Noon مش مضبوط) — لو بترفع تقرير من Noon، سيب عمود الباركود «لا يوجد».</p>
        <input type="file" accept=".xlsx,.csv,text/csv,application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
          onChange={onFile} disabled={busy} aria-label="ملف الكتالوج" />
        {busy && !table && <div className="muted">جاري قراءة الملف…</div>}
        <ErrorBox error={error} />
      </section>

      {table && (
        <section className="card">
          <h2>2. ربط الأعمدة</h2>
          <p className="muted">الملف فيه <b>{table.rows.length}</b> صف. اختار العمود المقابل لكل حقل (الحقول الفاضية مش هتتغير).</p>
          <div className="mapping">
            {FIELDS.map((f) => (
              <label key={f.key} className="field">
                <span>{f.label}{f.required && <span className="req"> *</span>}</span>
                <select value={mapping[f.key] || ''} onChange={(e) => setMapping({ ...mapping, [f.key]: e.target.value })}>
                  <option value="">— لا يوجد —</option>
                  {table.headers.map((h) => <option key={h} value={h}>{h}</option>)}
                </select>
              </label>
            ))}
          </div>
        </section>
      )}

      {table && check && (
        <section className="card">
          <h2>3. مراجعة قبل الاستيراد</h2>
          {!mapping.sku && <Notice tone="bad">لازم تختار عمود الـ SKU.</Notice>}
          {mapping.sku && (
            <ul className="checks">
              <li>صفوف بها SKU: <b>{check.withSku}</b></li>
              {check.missingSku > 0 && <li className="warn">صفوف بدون SKU (هتتسجل كأخطاء): <b>{check.missingSku}</b></li>}
              {check.duplicates.length > 0 && (
                <li>SKU متكرر داخل الملف: <b>{check.duplicates.length}</b> منتج في <b>{check.repeatedRows + check.duplicates.length}</b> صف — هيتدمجوا في منتج واحد لكل SKU لو بياناتهم متطابقة، ولو فيه اختلاف (زي باركودين مختلفين) الـ SKU ده بس هيترفض وهيتكتب السبب.
                  <span className="muted small"> مثال: <span dir="ltr">{check.duplicates.slice(0, 3).join(', ')}</span></span></li>
              )}
              {check.priceErrors > 0 && <li className="warn">خانة السعر فيها خطأ Excel (زي #N/A): <b>{check.priceErrors}</b> صف — المنتج هيتسجل من غير سعر</li>}
              {mapping.barcode && <li>صفوف بدون باركود: <b>{check.missingBarcode}</b></li>}
              {check.sciBarcodes > 0 && <li className="warn">باركود مكتوب بصيغة علمية (زي 6.28E+12) — هيترفض؛ صدّر العمود كنص: <b>{check.sciBarcodes}</b></li>}
            </ul>
          )}
          <div className="table-wrap">
            <table className="table table-compact">
              <thead><tr><th>#</th>{FIELDS.filter((f) => mapping[f.key]).map((f) => <th key={f.key}>{f.label}</th>)}</tr></thead>
              <tbody>
                {rows.slice(0, 8).map((r) => (
                  <tr key={r.row_no}><td>{r.row_no}</td>{FIELDS.filter((f) => mapping[f.key]).map((f) => <td key={f.key} className="ellipsis">{r[f.key]}</td>)}</tr>
                ))}
              </tbody>
            </table>
          </div>
          <div className="row-gap mt">
            <button className="btn btn-primary" disabled={!mapping.sku || busy} onClick={runImport}>
              {busy ? 'جاري الاستيراد…' : `استيراد ${rows.length} صف`}
            </button>
            <button className="btn btn-ghost" onClick={() => { setTable(null); setFile(null) }} disabled={busy}>إلغاء</button>
          </div>
        </section>
      )}

      {report && (
        <section className="card">
          <h2>تقرير الاستيراد #{report.import_run_id}</h2>
          <div className="stats">
            <Stat label="منتجات جديدة" value={report.new} tone="ok" />
            <Stat label="تم تحديثها" value={report.updated} />
            <Stat label="بدون تغيير" value={report.unchanged} />
            <Stat label="أخطاء" value={report.errors} tone={report.errors ? 'bad' : undefined} />
            <Stat label="تحتاج تكلفة" value={report.needs_cost} tone="warn" onClick={() => go('catalog?no_cost')} />
          </div>
          {(report.merged > 0 || report.price_ignored > 0) && (
            <ul className="checks">
              {report.merged > 0 && <li><b>{report.merged}</b> صف مكرر لنفس الـ SKU اتدمج مع أول صف ليه (من {report.total} صف في الملف).</li>}
              {report.price_ignored > 0 && <li className="warn"><b>{report.price_ignored}</b> صف السعر فيه خطأ Excel (زي #N/A) — اتسجلوا من غير سعر.</li>}
            </ul>
          )}
          {errors.length > 0 && (
            <>
              <h3>الصفوف اللي ماتستوردتش</h3>
              <table className="table table-compact">
                <thead><tr><th>الصف</th><th>SKU</th><th>السبب</th></tr></thead>
                <tbody>{errors.map((e, i) => <tr key={i}><td>{e.row_no}</td><td className="mono" dir="ltr">{e.sku || '—'}</td><td>{e.error}</td></tr>)}</tbody>
              </table>
            </>
          )}
          <p className="muted mt">التكلفة للمنتجات الجديدة هتتحسب في التحديث اليومي الجاي (الصبح)، أو اضغط «مزامنة الآن» في لوحة المتابعة.</p>
        </section>
      )}
    </>
  )
}
