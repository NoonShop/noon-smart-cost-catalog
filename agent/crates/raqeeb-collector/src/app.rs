//! The collector's main thread: a hidden window (tray icon, one-second timer) and the per-second sampling.

use crate::{capture, hooks, tray, winfo};
use chrono::{Local, Timelike, Utc};
use raqeeb_core::minute::{MinuteAccumulator, Sample};
use raqeeb_core::outbox::Outbox;
use raqeeb_core::policy::{os_random, screenshot_plan, Settings};
use raqeeb_core::presence::{label, AwayQuestion, AwayTracker, Break, AWAY_REASONS, BREAK_REASONS};
use raqeeb_core::protocol::ScreenshotMeta;
use std::cell::RefCell;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use windows::core::{w, HSTRING};
use windows::Win32::Foundation::HANDLE;
use windows::Win32::Foundation::{GetLastError, ERROR_ALREADY_EXISTS, HWND, LPARAM, LRESULT, WPARAM};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::Power::{RegisterPowerSettingNotification, POWERBROADCAST_SETTING};
use windows::Win32::System::RemoteDesktop::ProcessIdToSessionId;
use windows::Win32::System::SystemServices::GUID_CONSOLE_DISPLAY_STATE;
use windows::Win32::System::Threading::{CreateMutexW, GetCurrentProcessId};
use windows::Win32::UI::HiDpi::{SetProcessDpiAwarenessContext, DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2};
use windows::Win32::UI::WindowsAndMessaging::{
    CreateWindowExW, DefWindowProcW, DispatchMessageW, GetMessageW, PostQuitMessage, RegisterClassW, SetTimer, TranslateMessage, HICON,
    MSG, WINDOW_EX_STYLE, WM_CLOSE, WM_DESTROY, WM_ENDSESSION, WM_LBUTTONUP, WM_QUERYENDSESSION, WM_RBUTTONUP, WM_TIMER, WNDCLASSW,
    WS_OVERLAPPED,
};
use windows::Win32::UI::WindowsAndMessaging::{DEVICE_NOTIFY_WINDOW_HANDLE, PBT_POWERSETTINGCHANGE, WM_POWERBROADCAST};

const TIMER_ID: usize = 1;

struct App {
    db: Outbox,
    settings: Settings,
    acc: MinuteAccumulator,
    session: u32,
    user: Option<raqeeb_win::system::SessionUser>,
    locked: bool,
    /// the monitor is off (Windows turned it off after the idle timeout, or modern standby): no screenshots
    display_off: bool,
    /// the last scheduled screenshot's picture hash: an identical one while nobody touches the PC is not kept
    last_phash: Arc<Mutex<Option<u64>>>,
    tick: u64,
    plan_hour: i64,
    plan: Vec<u32>,
    shooting: Arc<AtomicBool>,
    icon: Option<HICON>,
    tray_shown: bool,
    hookless_seconds: u32,
    on_break: Option<Break>,
    away: AwayTracker,
    question: Option<AwayQuestion>,
}

// menu ids
const M_EXPLAIN: u32 = 1;
const M_BREAK: u32 = 10; // + index in BREAK_REASONS
const M_BACK: u32 = 20;
const M_AWAY: u32 = 30; // + index in AWAY_REASONS
const M_FORGET: u32 = 40;

fn hm(ms: i64) -> String {
    chrono::DateTime::from_timestamp_millis(ms).map(|t| t.with_timezone(&Local).format("%H:%M").to_string()).unwrap_or_default()
}
fn iso(ms: i64) -> String {
    chrono::DateTime::from_timestamp_millis(ms).map(|t| t.to_rfc3339_opts(chrono::SecondsFormat::Secs, true)).unwrap_or_default()
}
fn local_of(ms: i64) -> chrono::NaiveDateTime {
    chrono::DateTime::from_timestamp_millis(ms).map(|t| t.with_timezone(&Local).naive_local()).unwrap_or_default()
}

thread_local! {
    static APP: RefCell<Option<App>> = const { RefCell::new(None) };
}

fn settings_from(db: &Outbox) -> Settings {
    db.get("config")
        .ok()
        .flatten()
        .and_then(|s| serde_json::from_str::<serde_json::Value>(&s).ok())
        .map(|v| Settings::from_json(&v))
        .unwrap_or_default()
}

impl App {
    fn event(&self, kind: &str, data: serde_json::Value) {
        if let Err(e) = self.db.push_event(kind, data) {
            log::warn!("event {kind}: {e}");
        }
    }

    fn refresh_user(&mut self) {
        let u = raqeeb_win::system::session_user(self.session);
        if u.as_ref().map(|u| &u.sid) != self.user.as_ref().map(|u| &u.sid) {
            log::info!("session {} user: {:?}", self.session, u.as_ref().map(|u| &u.name));
        }
        self.user = u;
    }

    fn sync_tray(&mut self, hwnd: HWND) {
        match (self.settings.tray_icon, self.tray_shown, self.icon) {
            (true, false, Some(icon)) => {
                self.tray_shown = tray::add(hwnd, icon);
                if let (true, Some(b)) = (self.tray_shown, &self.on_break) {
                    tray::set_tip(hwnd, Some(&format!("في {} من {}", label(&b.reason), hm(b.since_ms))));
                }
            }
            (false, true, _) => {
                tray::remove(hwnd);
                self.tray_shown = false;
            }
            _ => {}
        }
    }

    /// Once a second.
    fn on_tick(&mut self, hwnd: HWND) {
        self.tick += 1;
        let now = Utc::now();
        let counts = hooks::take();
        // the Windows 10/11 lock screen (LockApp) runs on the normal desktop: the input-desktop check alone misses it
        let locked = winfo::is_locked() || winfo::lock_screen_up();
        if locked != self.locked {
            self.locked = locked;
            self.event(if locked { "lock" } else { "unlock" }, serde_json::json!({ "session": self.session }));
        }

        // Windows silently drops a slow low-level hook: input arrives (GetLastInputInfo) but we count nothing.
        if !locked && winfo::idle_seconds() <= 1 && !counts.any() && raqeeb_core::now_ms() - hooks::last_event_ms() > 5_000 {
            self.hookless_seconds += 1;
            if self.hookless_seconds >= 10 {
                self.hookless_seconds = 0;
                self.event("hook_reset", serde_json::json!({}));
                hooks::reinstall();
            }
        } else if counts.any() {
            self.hookless_seconds = 0;
        }

        let (app, title) = if locked { (None, None) } else { winfo::foreground() };
        let sample = Sample {
            counts,
            app,
            title,
            locked,
            sid: self.user.as_ref().map(|u| u.sid.clone()),
            user: self.user.as_ref().map(|u| u.name.clone()),
        };
        if let Some(row) = self.acc.sample(now, sample, self.settings.track_titles) {
            if let Err(e) = self.db.push_minute(&row) {
                log::error!("minute not saved: {e}");
            }
        }

        if self.tick.is_multiple_of(10) {
            let _ = self.db.set("collector_alive", &raqeeb_core::now_ms().to_string());
            let _ = self.db.set("idle_seconds", &winfo::idle_seconds().to_string());
        }
        if self.tick.is_multiple_of(5) {
            for (kind, _payload) in self.db.pop_control().unwrap_or_default() {
                match kind.as_str() {
                    "screenshot_now" => self.screenshot(true),
                    "reload_config" => self.reload(hwnd),
                    other => log::warn!("unknown control {other}"),
                }
            }
        }
        if self.tick.is_multiple_of(30) {
            self.reload(hwnd);
        }
        if self.tick.is_multiple_of(60) {
            self.refresh_user();
        }
        self.screenshot_schedule();
        self.presence(hwnd, winfo::idle_seconds());
    }

    fn reload(&mut self, hwnd: HWND) {
        let s = settings_from(&self.db);
        if s != self.settings {
            log::info!("settings changed");
            if s.screenshots_per_hour != self.settings.screenshots_per_hour {
                self.plan_hour = -1; // new plan
            }
            self.settings = s;
            self.sync_tray(hwnd);
        }
    }

    fn screenshot_schedule(&mut self) {
        let local = Local::now();
        let hour = local.timestamp().div_euclid(3600);
        if hour != self.plan_hour {
            self.plan_hour = hour;
            let in_hour = local.minute() * 60 + local.second();
            // a new hour gets its full plan; starting (or re-planning) in the middle of one keeps only what is ahead
            self.plan = screenshot_plan(self.settings.screenshots_per_hour, os_random).into_iter().filter(|s| *s >= in_hour).collect();
        }
        let in_hour = local.minute() * 60 + local.second();
        if self.plan.first().is_some_and(|s| *s <= in_hour) {
            self.plan.remove(0);
            if self.settings.screenshots_now(local.naive_local()) {
                self.screenshot(false);
            }
        }
    }

    /// In a worker thread: capture + WebP take a few hundred ms on an old PC and must not stall the timer.
    fn screenshot(&self, asked: bool) {
        if self.locked || winfo::lock_screen_up() {
            self.event("screenshot_skipped", serde_json::json!({ "reason": "locked", "asked": asked }));
            return;
        }
        if self.display_off {
            self.event("screenshot_skipped", serde_json::json!({ "reason": "display_off", "asked": asked }));
            return;
        }
        // nobody has touched the PC for a while: the same picture again says nothing new (a video still changes it)
        let idle = !asked && winfo::idle_seconds() >= self.settings.idle_after_seconds;
        let last_phash = self.last_phash.clone();
        if self.shooting.swap(true, Ordering::SeqCst) {
            return;
        }
        let settings = self.settings.clone();
        let busy = self.shooting.clone();
        let sid = self.user.as_ref().map(|u| u.sid.clone());
        std::thread::spawn(move || {
            let taken_at = Utc::now();
            let result = capture::take(&settings);
            if let Ok(db) = Outbox::open(&raqeeb_win::db_path()) {
                match result {
                    Some(shot) if idle && *last_phash.lock().unwrap_or_else(|e| e.into_inner()) == Some(shot.phash) => {
                        let _ = db.push_event("screenshot_skipped", serde_json::json!({ "reason": "unchanged", "asked": false }));
                    }
                    Some(shot) => {
                        if !asked {
                            *last_phash.lock().unwrap_or_else(|e| e.into_inner()) = Some(shot.phash);
                        }
                        let meta = ScreenshotMeta {
                            id: uuid::Uuid::new_v4().to_string(),
                            taken_at: taken_at.to_rfc3339_opts(chrono::SecondsFormat::Millis, true),
                            sid,
                            width: shot.width,
                            height: shot.height,
                            phash: (shot.phash as i64).to_string(),
                            is_black: shot.is_black,
                        };
                        let json = serde_json::to_string(&meta).expect("serializable");
                        if let Err(e) = db.push_shot(&meta.id, &json, &shot.webp) {
                            log::error!("screenshot not queued: {e}");
                        }
                        if asked {
                            let _ = db.push_event("screenshot_asked", serde_json::json!({ "id": meta.id }));
                        }
                        log::debug!("screenshot {} bytes, {} monitor(s)", shot.webp.len(), shot.monitors);
                    }
                    None => {
                        let _ = db.push_event("capture_failed", serde_json::json!({}));
                    }
                }
            }
            busy.store(false, Ordering::SeqCst);
        });
    }

    fn sid(&self) -> Option<String> {
        self.user.as_ref().map(|u| u.sid.clone())
    }

    fn save_break(&self) {
        let _ = match &self.on_break {
            Some(b) => self.db.set("break", &serde_json::to_string(b).unwrap_or_default()),
            None => self.db.delete("break"),
        };
    }

    fn start_break(&mut self, hwnd: HWND, reason: &str) {
        if self.on_break.is_some() {
            return;
        }
        let now = raqeeb_core::now_ms();
        self.event("break_start", serde_json::json!({ "reason": reason, "sid": self.sid() }));
        self.on_break = Some(Break { since_ms: now, reason: reason.into() });
        self.question = None; // the break explains what comes next
        self.save_break();
        if self.tray_shown {
            tray::set_tip(hwnd, Some(&format!("في {} من {}", label(reason), hm(now))));
            tray::balloon(hwnd, "بدأت الاستراحة", "لما ترجع دوس على النقطة الحمرا واختار «رجعت».");
        }
    }

    /// `auto`: the policy's maximum ran out (nobody pressed «رجعت»)
    fn end_break(&mut self, hwnd: HWND, auto: bool) {
        let Some(b) = self.on_break.take() else { return };
        let now = raqeeb_core::now_ms();
        let end = b.end_ms(now, &self.settings);
        self.event(
            "break_end",
            serde_json::json!({ "reason": b.reason, "from": iso(b.since_ms), "to": iso(end), "auto": auto, "sid": self.sid() }),
        );
        self.save_break();
        if self.tray_shown {
            tray::set_tip(hwnd, None);
        }
    }

    fn answer(&mut self, reason: &str) {
        let Some(q) = self.question.take() else { return };
        self.event(
            "away_explained",
            serde_json::json!({ "from": iso(q.from_ms), "to": iso(q.to_ms), "reason": reason, "sid": self.sid() }),
        );
    }

    /// Once a second: a forgotten break ends by itself; a return after a long gap gets its question.
    fn presence(&mut self, hwnd: HWND, idle_seconds: u32) {
        let now = raqeeb_core::now_ms();
        if self.on_break.as_ref().is_some_and(|b| b.expired(now, &self.settings))
            || (self.on_break.is_some() && !self.settings.break_button)
        {
            self.end_break(hwnd, true);
        }
        if self.question.as_ref().is_some_and(|q| now - q.to_ms > 8 * 3_600_000) {
            self.question = None; // not answered the same day: the gap stays «خامل»
        }
        let q = self.away.observe(now, idle_seconds as i64 * 1000, self.locked, self.on_break.is_some(), &self.settings, local_of);
        if let Some(q) = q {
            if !self.tray_shown {
                return; // no red dot, nowhere to answer
            }
            self.event("away_asked", serde_json::json!({ "from": iso(q.from_ms), "to": iso(q.to_ms), "sid": self.sid() }));
            tray::balloon(
                hwnd,
                &format!("كنت فين من {} لـ {}؟", hm(q.from_ms), hm(q.to_ms)),
                "دوس هنا أو على النقطة الحمرا جنب الساعة واختار: اجتماع، مكالمة شغل، شغل بعيد عن الجهاز…",
            );
            self.question = Some(q);
        }
    }

    /// The red dot's menu, built fresh each time.
    fn menu(&self) -> Vec<tray::Entry> {
        use tray::Entry::*;
        let mut m = vec![Title("رقيب — الجهاز ده عليه متابعة من الشركة".into()), Item(M_EXPLAIN, "إيه اللي بيتسجل؟".into())];
        if let Some(q) = &self.question {
            m.push(Line);
            let mut items: Vec<tray::Entry> =
                AWAY_REASONS.iter().enumerate().map(|(i, (_, l))| Item(M_AWAY + i as u32, (*l).into())).collect();
            items.push(Line);
            items.push(Item(M_FORGET, "مش عايز أقول".into()));
            m.push(Sub(format!("كنت فين من {} لـ {}؟", hm(q.from_ms), hm(q.to_ms)), items));
        }
        if self.settings.break_button {
            m.push(Line);
            match &self.on_break {
                Some(b) => m.push(Item(M_BACK, format!("رجعت (في {} من {})", label(&b.reason), hm(b.since_ms)))),
                None => m.push(Sub(
                    "ابدأ استراحة".into(),
                    BREAK_REASONS.iter().enumerate().map(|(i, (_, l))| Item(M_BREAK + i as u32, (*l).into())).collect(),
                )),
            }
        }
        m
    }

    fn on_menu(&mut self, hwnd: HWND, id: u32) {
        match id {
            M_EXPLAIN => tray::explain(hwnd),
            M_BACK => self.end_break(hwnd, false),
            M_FORGET => self.question = None,
            i if (M_BREAK..M_BREAK + BREAK_REASONS.len() as u32).contains(&i) => {
                self.start_break(hwnd, BREAK_REASONS[(i - M_BREAK) as usize].0)
            }
            i if (M_AWAY..M_AWAY + AWAY_REASONS.len() as u32).contains(&i) => self.answer(AWAY_REASONS[(i - M_AWAY) as usize].0),
            _ => {}
        }
    }

    fn finish(&mut self) {
        if let Some(row) = self.acc.flush() {
            let _ = self.db.push_minute(&row);
        }
    }
}

unsafe extern "system" fn wndproc(hwnd: HWND, msg: u32, w: WPARAM, l: LPARAM) -> LRESULT {
    let with = |f: &mut dyn FnMut(&mut App)| {
        APP.with(|a| {
            if let Ok(mut a) = a.try_borrow_mut() {
                if let Some(app) = a.as_mut() {
                    f(app)
                }
            }
        })
    };
    match msg {
        WM_TIMER if w.0 == TIMER_ID => {
            with(&mut |app| app.on_tick(hwnd));
            LRESULT(0)
        }
        tray::WM_TRAY => {
            let ev = (l.0 & 0xFFFF) as u32;
            if ev == WM_LBUTTONUP || ev == WM_RBUTTONUP || ev == tray::NIN_BALLOONUSERCLICK {
                // build the menu, then let go of the app while it is open (the menu runs its own message loop and the
                // one-second timer must keep counting), then act on the choice
                let mut entries = vec![];
                with(&mut |app| entries = app.menu());
                if !entries.is_empty() {
                    let id = tray::menu(hwnd, &entries);
                    if id != 0 {
                        with(&mut |app| app.on_menu(hwnd, id));
                    }
                }
            }
            LRESULT(0)
        }
        WM_POWERBROADCAST if w.0 == PBT_POWERSETTINGCHANGE as usize && l.0 != 0 => {
            let p = &*(l.0 as *const POWERBROADCAST_SETTING);
            if p.PowerSetting == GUID_CONSOLE_DISPLAY_STATE && p.DataLength >= 1 {
                let off = p.Data[0] == 0; // 0 off, 1 on, 2 dimmed
                with(&mut |app| {
                    if app.display_off != off {
                        app.display_off = off;
                        log::info!("display {}", if off { "off" } else { "on" });
                    }
                });
            }
            LRESULT(1)
        }
        WM_QUERYENDSESSION => LRESULT(1),
        WM_ENDSESSION => {
            with(&mut |app| app.finish());
            LRESULT(0)
        }
        WM_CLOSE => LRESULT(0), // nobody closes us but the service
        WM_DESTROY => {
            PostQuitMessage(0);
            LRESULT(0)
        }
        m if m == tray::taskbar_created() => {
            // explorer restarted: the icon is gone, add it again
            with(&mut |app| {
                app.tray_shown = false;
                app.sync_tray(hwnd);
            });
            LRESULT(0)
        }
        _ => DefWindowProcW(hwnd, msg, w, l),
    }
}

pub fn run() -> Result<(), String> {
    unsafe {
        let _ = SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        let mut session = 0u32;
        let _ = ProcessIdToSessionId(GetCurrentProcessId(), &mut session);

        // one collector per session
        let name = HSTRING::from(format!("Global\\RaqeebCollector-{session}"));
        let _mutex = CreateMutexW(None, true, &name).map_err(|e| e.to_string())?;
        if GetLastError() == ERROR_ALREADY_EXISTS {
            return Err(format!("another collector already runs in session {session}"));
        }

        let db = Outbox::open(&raqeeb_win::db_path()).map_err(|e| format!("queue: {e}"))?;
        let settings = settings_from(&db);
        log::info!("collector {} started in session {session}", raqeeb_core::VERSION);

        hooks::start();

        let module = GetModuleHandleW(None).map_err(|e| e.to_string())?;
        let class =
            WNDCLASSW { lpfnWndProc: Some(wndproc), hInstance: module.into(), lpszClassName: w!("RaqeebCollector"), ..Default::default() };
        RegisterClassW(&class);
        // a real (hidden) top-level window: message-only windows do not get explorer's TaskbarCreated broadcast
        let hwnd =
            CreateWindowExW(WINDOW_EX_STYLE(0), w!("RaqeebCollector"), w!("Raqeeb"), WS_OVERLAPPED, 0, 0, 0, 0, None, None, module, None)
                .map_err(|e| e.to_string())?;
        tray::allow_messages(hwnd);
        // tells us when the monitor turns off / on (WM_POWERBROADCAST)
        if let Err(e) = RegisterPowerSettingNotification(HANDLE(hwnd.0), &GUID_CONSOLE_DISPLAY_STATE, DEVICE_NOTIFY_WINDOW_HANDLE) {
            log::warn!("display state notifications: {e}");
        }

        let mut app = App {
            db,
            settings,
            acc: MinuteAccumulator::new(),
            session,
            user: None,
            locked: false,
            display_off: false,
            last_phash: Arc::new(Mutex::new(None)),
            tick: 0,
            plan_hour: -2,
            plan: vec![],
            shooting: Arc::new(AtomicBool::new(false)),
            icon: tray::red_dot(32),
            tray_shown: false,
            hookless_seconds: 0,
            on_break: None,
            away: AwayTracker::new(),
            question: None,
        };
        // a break survives a restart of the collector (sign-out, update); one that ran out ends now
        app.on_break = app.db.get("break").ok().flatten().and_then(|s| serde_json::from_str(&s).ok());
        if app.on_break.as_ref().is_some_and(|b| b.expired(raqeeb_core::now_ms(), &app.settings)) {
            app.end_break(hwnd, true);
        }
        app.refresh_user();
        app.event(
            "collector_start",
            serde_json::json!({ "session": session, "version": raqeeb_core::VERSION, "user": app.user.as_ref().map(|u| &u.name) }),
        );
        app.sync_tray(hwnd);
        APP.with(|a| *a.borrow_mut() = Some(app));

        SetTimer(hwnd, TIMER_ID, 1000, None);
        let mut msg = MSG::default();
        while GetMessageW(&mut msg, None, 0, 0).as_bool() {
            let _ = TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
        APP.with(|a| {
            if let Some(app) = a.borrow_mut().as_mut() {
                app.finish();
            }
        });
        Ok(())
    }
}
