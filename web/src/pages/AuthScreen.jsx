import { useState } from 'react'
import { auth } from '@api'
import { ErrorBox, Notice } from '../ui.jsx'
import { isApp } from '../lib/app.js'
import './AuthScreen.css'

// The sign-in screens: a yellow page with the form inside a price tag hanging on a string.
function TagPage({ sub, children, onSubmit }) {
  return (
    <div className={`tag-page${isApp() ? ' in-app' : ''}`}>
      {!isApp() && <span className="tag-mark" aria-hidden="true">نون</span>}
      <div className="tag-wrap">
      <span className="tag-string" aria-hidden="true" />
      <form className="tag-card" onSubmit={onSubmit}>
        <span className="tag-hole" aria-hidden="true" />
        <div className="tag-head">
          {isApp() ? <img src="/icon-192.png" alt="" width="40" height="40" style={{ borderRadius: 10 }} /> : <span className="brand-mark">N</span>}
          <div><div className="tag-name">{isApp() ? 'BeCare' : 'كتالوج تكاليف نون'}</div></div>
        </div>
        {sub && <p className="tag-sub">{sub}</p>}
        {children}
      </form>
      </div>
    </div>
  )
}

function PasswordInput(props) {
  const [show, setShow] = useState(false)
  return (
    <span className="tag-pw">
      <input {...props} type={show ? 'text' : 'password'} dir="ltr" />
      <button type="button" className="tag-eye" onClick={() => setShow(!show)} aria-label={show ? 'إخفاء كلمة المرور' : 'إظهار كلمة المرور'}>
        {show ? 'إخفاء' : 'إظهار'}
      </button>
    </span>
  )
}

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
  const subs = { login: 'سجّل دخولك عشان تكمل شغلك', signup: 'حساب جديد، والمدير بيفعّله بعد ما تأكد بريدك', reset: 'اكتب بريدك وهيوصلك رابط لكلمة مرور جديدة' }
  return (
    <TagPage sub={subs[mode]} onSubmit={submit}>
      <h1 className="sr-only">{titles[mode]}</h1>
      <ErrorBox error={error} />
      {done && <Notice>{done}</Notice>}
      {mode === 'signup' && (
        <label className="field">الاسم
          <input value={form.name} onChange={set('name')} required autoComplete="name" />
        </label>
      )}
      <label className="field">{mode === 'login' ? 'البريد الإلكتروني أو كود الموظف أو الموبايل' : 'البريد الإلكتروني'}
        <input type={mode === 'login' ? 'text' : 'email'} dir="ltr" value={form.email} onChange={set('email')} required autoComplete={mode === 'login' ? 'username' : 'email'} placeholder="name@company.com" />
      </label>
      {mode !== 'reset' && (
        <label className="field">كلمة المرور
          <PasswordInput value={form.password} onChange={set('password')} required minLength={mode === 'login' ? 6 : 8}
            autoComplete={mode === 'login' ? 'current-password' : 'new-password'} />
        </label>
      )}
      <button className="btn btn-primary btn-block tag-go" disabled={busy}>{busy ? '…' : titles[mode]}</button>
      <div className="tag-links">
        {mode === 'login' && <button type="button" className="btn btn-link" onClick={() => setMode('reset')}>نسيت كلمة المرور</button>}
        {mode !== 'signup' && <button type="button" className="btn btn-link" onClick={() => setMode('signup')}>إنشاء حساب جديد</button>}
        {mode !== 'login' && <button type="button" className="btn btn-link" onClick={() => setMode('login')}>عندي حساب، رجوع لتسجيل الدخول</button>}
      </div>
    </TagPage>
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
    <TagPage onSubmit={submit}>
      <h1 className="tag-title">{title}</h1>
      {intro && <p className="tag-sub">{intro}</p>}
      <ErrorBox error={error} />
      <label className="field">كلمة المرور الجديدة
        <PasswordInput value={password} onChange={(e) => setPassword(e.target.value)} required minLength={8} autoComplete="new-password" />
      </label>
      <button className="btn btn-primary btn-block tag-go" disabled={busy}>حفظ</button>
    </TagPage>
  )
}
