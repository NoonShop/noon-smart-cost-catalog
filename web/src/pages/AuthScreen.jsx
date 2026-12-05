import { useState } from 'react'
import { auth } from '@api'
import { ErrorBox, Notice } from '../ui.jsx'

export default function AuthScreen() {
  const [mode, setMode] = useState('login')   // login | signup | reset
  const [form, setForm] = useState({ name: '', email: '', password: '' })
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState(null)
  const [done, setDone] = useState('')
  const set = (k) => (e) => setForm({ ...form, [k]: e.target.value })

  async function submit(e) {
    e.preventDefault()
    setBusy(true); setError(null); setDone('')
    try {
      if (mode === 'login') await auth.signIn(form.email.trim(), form.password)
      if (mode === 'signup') {
        await auth.signUp(form.email.trim(), form.password, form.name.trim())
        setDone('تم إنشاء الحساب. افتح الرسالة اللي وصلت على بريدك لتأكيده، وبعدها المدير هيفعّل حسابك.')
      }
      if (mode === 'reset') {
        await auth.resetPassword(form.email.trim())
        setDone('لو البريد مسجل، هتوصلك رسالة فيها رابط لتغيير كلمة المرور.')
      }
    } catch (err) {
      setError(err)
    } finally {
      setBusy(false)
    }
  }

  const titles = { login: 'تسجيل الدخول', signup: 'إنشاء حساب', reset: 'استعادة كلمة المرور' }
  return (
    <div className="center-page">
      <form className="card auth-card" onSubmit={submit}>
        <div className="brand brand-center">
          <span className="brand-mark">N</span>
          <div className="brand-name">Noon Smart Cost Catalog</div>
        </div>
        <h1>{titles[mode]}</h1>
        <ErrorBox error={error} />
        {done && <Notice>{done}</Notice>}
        {mode === 'signup' && (
          <label className="field">الاسم
            <input value={form.name} onChange={set('name')} required autoComplete="name" />
          </label>
        )}
        <label className="field">البريد الإلكتروني
          <input type="email" dir="ltr" value={form.email} onChange={set('email')} required autoComplete="email" />
        </label>
        {mode !== 'reset' && (
          <label className="field">كلمة المرور
            <input type="password" dir="ltr" value={form.password} onChange={set('password')} required minLength={8}
              autoComplete={mode === 'login' ? 'current-password' : 'new-password'} />
          </label>
        )}
        <button className="btn btn-primary btn-block" disabled={busy}>{busy ? '…' : titles[mode]}</button>
        <div className="auth-links">
          {mode !== 'login' && <button type="button" className="btn btn-link" onClick={() => setMode('login')}>عندي حساب — تسجيل الدخول</button>}
          {mode !== 'signup' && <button type="button" className="btn btn-link" onClick={() => setMode('signup')}>إنشاء حساب جديد</button>}
          {mode === 'login' && <button type="button" className="btn btn-link" onClick={() => setMode('reset')}>نسيت كلمة المرور</button>}
        </div>
      </form>
    </div>
  )
}

export function SetPassword({ onDone, title = 'كلمة مرور جديدة', intro = null }) {
  const [password, setPassword] = useState('')
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState(null)
  async function submit(e) {
    e.preventDefault()
    setBusy(true); setError(null)
    try { await auth.updatePassword(password); onDone() } catch (err) { setError(err) } finally { setBusy(false) }
  }
  return (
    <div className="center-page">
      <form className="card auth-card" onSubmit={submit}>
        <h1>{title}</h1>
        {intro && <p className="muted">{intro}</p>}
        <ErrorBox error={error} />
        <label className="field">كلمة المرور الجديدة
          <input type="password" dir="ltr" value={password} onChange={(e) => setPassword(e.target.value)} required minLength={8} autoComplete="new-password" />
        </label>
        <button className="btn btn-primary btn-block" disabled={busy}>حفظ</button>
      </form>
    </div>
  )
}
