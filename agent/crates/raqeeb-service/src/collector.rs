//! Keeps exactly one collector running in the session at the physical console while someone is signed in there;
//! restarts it when it exits or stops reporting (hung), with a back-off so a broken collector does not spin.

use raqeeb_core::outbox::Outbox;
use raqeeb_win::process::{kill_by_name, launch_in_session, SessionProcess};
use raqeeb_win::system::{active_console_session, session_user};

pub const EXE: &str = "raqeeb-collector.exe";
const HUNG_MS: i64 = 120_000;

pub struct CollectorWatch {
    proc: Option<SessionProcess>,
    started_ms: i64,
    recent_starts: Vec<i64>,
    next_try_ms: i64,
}

impl CollectorWatch {
    pub fn new() -> Self {
        // a collector left behind by a service that crashed
        let n = kill_by_name(EXE);
        if n > 0 {
            log::warn!("ended {n} orphan collector(s)");
        }
        Self { proc: None, started_ms: 0, recent_starts: vec![], next_try_ms: 0 }
    }

    pub fn state(&self) -> &'static str {
        match &self.proc {
            Some(p) if p.is_running() => "running",
            Some(_) => "exited",
            None => "none",
        }
    }

    /// The running collector's memory and CPU time (none while nobody is signed in).
    pub fn usage(&self) -> Option<raqeeb_win::usage::ProcUsage> {
        self.proc.as_ref().filter(|p| p.is_running()).and_then(|p| p.usage())
    }

    pub fn pid(&self) -> Option<u32> {
        self.proc.as_ref().map(|p| p.pid)
    }

    pub fn stop(&mut self, why: &str) {
        if let Some(p) = self.proc.take() {
            log::info!("stopping collector (pid {}): {why}", p.pid);
            p.kill();
        }
    }

    pub fn restart(&mut self, db: &Outbox, why: &str) {
        self.stop(why);
        self.next_try_ms = 0;
        self.ensure(db);
    }

    /// Called every few seconds and on every session change.
    pub fn ensure(&mut self, db: &Outbox) {
        let now = raqeeb_core::now_ms();
        let target = active_console_session().filter(|s| *s != 0 && session_user(*s).is_some());
        let Some(session) = target else {
            self.stop("nobody signed in at the console");
            return;
        };
        if let Some(p) = &self.proc {
            if p.session != session {
                self.stop("console session changed");
            } else if !p.is_running() {
                let code = p.exit_code();
                log::warn!("collector exited ({code:?})");
                let _ = db.push_event("collector_exit", serde_json::json!({ "code": code }));
                self.proc = None;
            } else {
                let alive = db.get("collector_alive").ok().flatten().and_then(|v| v.parse::<i64>().ok()).unwrap_or(0);
                if now - self.started_ms > HUNG_MS && now - alive > HUNG_MS {
                    let _ = db.push_event("collector_hung", serde_json::json!({ "last_alive_ms": alive }));
                    self.stop("no sign of life for 2 minutes");
                } else {
                    return; // all good
                }
            }
        }
        if now < self.next_try_ms {
            return;
        }
        self.recent_starts.retain(|t| now - t < 600_000);
        if self.recent_starts.len() >= 5 {
            self.next_try_ms = now + 120_000; // five starts in ten minutes: slow down
            log::error!("collector keeps failing; next try in 2 minutes");
        }
        let exe = raqeeb_win::install_dir().join(EXE);
        match launch_in_session(&exe.to_string_lossy(), "", session) {
            Ok(p) => {
                log::info!("collector started in session {session} (pid {})", p.pid);
                self.started_ms = now;
                self.recent_starts.push(now);
                self.proc = Some(p);
            }
            Err(e) => {
                log::error!("could not start the collector in session {session}: {e}");
                self.next_try_ms = now + 30_000;
            }
        }
    }
}
