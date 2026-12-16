//! The collector's main thread: a hidden window (tray icon, one-second timer) and the per-second sampling.

use crate::{capture, hooks, tray, winfo};
use chrono::{Local, Timelike, Utc};
use raqeeb_core::minute::{MinuteAccumulator, Sample};
use raqeeb_core::outbox::Outbox;
use raqeeb_core::policy::{os_random, screenshot_plan, Settings};
use raqeeb_core::protocol::ScreenshotMeta;
use std::cell::RefCell;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use windows::core::{w, HSTRING};
use windows::Win32::Foundation::{GetLastError, ERROR_ALREADY_EXISTS, HWND, LPARAM, LRESULT, WPARAM};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::RemoteDesktop::ProcessIdToSessionId;
use windows::Win32::System::Threading::{CreateMutexW, GetCurrentProcessId};
use windows::Win32::UI::HiDpi::{SetProcessDpiAwarenessContext, DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2};
use windows::Win32::UI::WindowsAndMessaging::{
    CreateWindowExW, DefWindowProcW, DispatchMessageW, GetMessageW, PostQuitMessage, RegisterClassW, SetTimer, TranslateMessage, HICON,
    MSG, WINDOW_EX_STYLE, WM_CLOSE, WM_DESTROY, WM_ENDSESSION, WM_LBUTTONUP, WM_QUERYENDSESSION, WM_RBUTTONUP, WM_TIMER, WNDCLASSW,
    WS_OVERLAPPED,
};

const TIMER_ID: usize = 1;

struct App {
    db: Outbox,
    settings: Settings,
    acc: MinuteAccumulator,
    session: u32,
    user: Option<raqeeb_win::system::SessionUser>,
    locked: bool,
    tick: u64,
    plan_hour: i64,
    plan: Vec<u32>,
    shooting: Arc<AtomicBool>,
    icon: Option<HICON>,
    tray_shown: bool,
    hookless_seconds: u32,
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
            (true, false, Some(icon)) => self.tray_shown = tray::add(hwnd, icon),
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
        let locked = winfo::is_locked();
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
        if self.locked {
            self.event("screenshot_skipped", serde_json::json!({ "reason": "locked", "asked": asked }));
            return;
        }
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
                    Some(shot) => {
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
            if ev == WM_LBUTTONUP || ev == WM_RBUTTONUP {
                tray::explain(hwnd);
            }
            LRESULT(0)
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

        let mut app = App {
            db,
            settings,
            acc: MinuteAccumulator::new(),
            session,
            user: None,
            locked: false,
            tick: 0,
            plan_hour: -2,
            plan: vec![],
            shooting: Arc::new(AtomicBool::new(false)),
            icon: tray::red_dot(32),
            tray_shown: false,
            hookless_seconds: 0,
        };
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
