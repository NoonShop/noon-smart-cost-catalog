import React, { useEffect, useState } from 'react';
import { isStandalone, isIOS, canPromptInstall, promptInstall, onAppChange, pushSupported, pushState, enablePush, disablePush } from '../../lib/app.js';
import { toast } from './ui.jsx';

// ثبّت التطبيق وشغّل الإشعارات: أندرويد والكمبيوتر بزرار، والآيفون بالخطوات (مشاركة ← إضافة إلى الشاشة الرئيسية)
export default function AppSetup({ compact = false }) {
  const [, force] = useState(0);
  const [push, setPush] = useState('...');
  const [busy, setBusy] = useState(false);
  const [hidden, setHidden] = useState(() => { try { return localStorage.getItem('app-setup-hidden') === '1'; } catch { return false; } });
  useEffect(() => onAppChange(() => force((x) => x + 1)), []);
  useEffect(() => { pushState().then(setPush).catch(() => setPush('unsupported')); }, []);
  const installed = isStandalone();
  const ios = isIOS();
  if (compact && hidden) return null;
  if (compact && installed && push === 'on') return null;

  async function onPush() {
    setBusy(true);
    try {
      if (push === 'on') { await disablePush(); setPush('off'); toast('الإشعارات اتقفلت على الجهاز ده'); }
      else { await enablePush(); setPush('on'); toast('الإشعارات اشتغلت على الجهاز ده'); }
    } catch (e) { toast(e.message); } finally { setBusy(false); }
  }
  return (
    <div className="card" style={{ borderInlineStart: '4px solid #0B3D2E' }}>
      <div className="between">
        <h3>التطبيق على موبايلك</h3>
        {compact && <button className="btn sm" onClick={() => { try { localStorage.setItem('app-setup-hidden', '1'); } catch { /* */ } setHidden(true); }} aria-label="اخفي">✕</button>}
      </div>
      {!installed && (ios ? (
        <div className="stack" style={{ gap: 4 }}>
          <div><b>1.</b> افتح الموقع ده من <b>Safari</b>.</div>
          <div><b>2.</b> دوس زرار <b>المشاركة</b> (المربع اللي طالع منه سهم) تحت.</div>
          <div><b>3.</b> اختار <b>«إضافة إلى الشاشة الرئيسية»</b> ← إضافة.</div>
          <div><b>4.</b> افتح التطبيق من الأيقونة اللي ظهرت، وشغّل الإشعارات من هنا.</div>
        </div>
      ) : canPromptInstall() ? (
        <button className="btn primary" style={{ alignSelf: 'flex-start' }} onClick={() => promptInstall()}>ثبّت التطبيق</button>
      ) : (
        <div className="muted small">من قايمة المتصفح (⋮) اختار <b>«تثبيت التطبيق»</b> أو <b>«إضافة إلى الشاشة الرئيسية»</b>.</div>
      ))}
      {installed && <div className="green small">✓ التطبيق متثبت، وأي تحديث بيوصله لوحده.</div>}
      {pushSupported() || !ios ? (
        <div className="between" style={{ flexWrap: 'wrap', gap: 8 }}>
          <span className="small">{push === 'on' ? '🔔 الإشعارات شغالة على الجهاز ده' : push === 'denied' ? 'الإشعارات مقفولة من المتصفح: افتحها من إعدادات الموقع' : 'الإشعارات: الرد على طلباتك، والطلبات الجديدة لو انت مدير، واعتماد المرتب'}</span>
          {push !== 'denied' && push !== 'unsupported' && <button className={`btn sm ${push === 'on' ? '' : 'primary'}`} disabled={busy} onClick={onPush}>{push === 'on' ? 'اقفل الإشعارات' : 'شغّل الإشعارات'}</button>}
        </div>
      ) : <div className="muted small">الإشعارات على الآيفون بتشتغل من التطبيق بعد ما تثبّته (iOS 16.4 أو أحدث).</div>}
    </div>
  );
}
