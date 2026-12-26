//! The service's work loop: enrollment, heartbeat, upload, commands, collector watchdog, updates.
//! One thread, one request at a time — light on old PCs and nothing to synchronise.

use crate::collector::CollectorWatch;
use crate::updater::{self, Outcome};
use raqeeb_core::api::{Api, ApiError};
use raqeeb_core::health::{mb, tail, CpuMeter, Health};
use raqeeb_core::outbox::Outbox;
use raqeeb_core::policy::Settings;
use raqeeb_core::protocol::{CommandResult, DeviceKey, HeartbeatBody};
use raqeeb_core::{now_ms, VERSION};
use raqeeb_win::system;
use std::sync::mpsc::{Receiver, RecvTimeoutError};
use std::time::Duration;

pub enum Signal {
    Stop,
    Shutdown,
    Session(&'static str, u32),
    Power(&'static str),
}

const MAX_QUEUED_SHOTS: i64 = 300_000_000; // ~3 000 screenshots: about a week offline

struct Identity {
    device: String,
    key: DeviceKey,
}

pub struct Worker {
    db: Outbox,
    api: Api,
    id: Option<Identity>,
    settings: Settings,
    collector: CollectorWatch,
    done: Vec<CommandResult>,
    next_enroll_ms: i64,
    next_heartbeat_ms: i64,
    next_upload_ms: i64,
    /// last time a break / «كنت فين؟» answer was sent on its own (at most one such send every 10 s)
    last_urgent_ms: i64,
    reached_server: bool,
    force_update: bool,
    failures: u32,
    svc_cpu: CpuMeter,
    col_cpu: CpuMeter,
    col_pid: Option<u32>,
    logs: Option<serde_json::Value>,
}

const LOG_TAIL: usize = 64 * 1024;

/// The newest log files (service, collector, guard, the last update's msiexec log), each cut to its last 64 KB.
fn read_logs() -> serde_json::Map<String, serde_json::Value> {
    let mut files: Vec<(std::time::SystemTime, std::path::PathBuf)> = std::fs::read_dir(raqeeb_win::logs_dir())
        .into_iter()
        .flatten()
        .flatten()
        .filter(|e| e.path().extension().is_some_and(|x| x == "log"))
        .filter_map(|e| Some((e.metadata().ok()?.modified().ok()?, e.path())))
        .collect();
    files.sort_by_key(|f| std::cmp::Reverse(f.0));
    let mut out = serde_json::Map::new();
    for (_, path) in files.into_iter().take(6) {
        if let Ok(bytes) = std::fs::read(&path) {
            let name = path.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or_default();
            out.insert(name, serde_json::Value::String(tail(&bytes, LOG_TAIL)));
        }
    }
    out
}

fn open_db() -> Outbox {
    let path = raqeeb_win::db_path();
    for attempt in 0..30 {
        match Outbox::open(&path) {
            Ok(db) => return db,
            Err(e) => {
                log::error!("open {} (attempt {attempt}): {e}", path.display());
                if attempt == 2 {
                    // no rights on the file (see raqeeb_win::lock_dir): put them back
                    let _ = raqeeb_win::lock_dir(&raqeeb_win::data_dir());
                }
                std::thread::sleep(Duration::from_secs(2));
            }
        }
    }
    // a damaged file must not stop the monitoring for good: keep it aside and start a new one
    let _ = std::fs::rename(&path, path.with_extension(format!("broken-{}.db", now_ms())));
    match Outbox::open(&path) {
        Ok(db) => db,
        Err(e) => {
            // never crash here: Windows would restart us every two minutes and the server would hear nothing.
            // Without the file we cannot keep the identity, but the server at least sees a new device trying.
            log::error!("no queue file ({e}): running from memory");
            let db = Outbox::open_memory().expect("an in-memory queue");
            let _ = db.push_event("queue_error", serde_json::json!({ "why": e.to_string() }));
            db
        }
    }
}

fn load_identity(db: &Outbox) -> Option<Identity> {
    let device = db.get("device_id").ok().flatten()?;
    let sealed = std::fs::read(raqeeb_win::key_path()).ok()?;
    let seed = system::unprotect(&sealed)?;
    Some(Identity { device, key: DeviceKey::from_seed(&seed)? })
}

impl Worker {
    pub fn new() -> Self {
        if let Err(e) = raqeeb_win::prepare_data_dir() {
            log::error!("data folder: {e}");
        }
        let db = open_db();
        let url = system::reg_get_string(raqeeb_win::REG_KEY, "ServerUrl").unwrap_or_else(|| raqeeb_core::DEFAULT_SERVER_URL.into());
        let settings = db
            .get("config")
            .ok()
            .flatten()
            .and_then(|s| serde_json::from_str::<serde_json::Value>(&s).ok())
            .map(|v| Settings::from_json(&v))
            .unwrap_or_default();
        let id = load_identity(&db);
        log::info!("service {VERSION} starting; server {url}; enrolled: {}", id.is_some());
        let done = db.get("done_commands").ok().flatten().and_then(|s| serde_json::from_str(&s).ok()).unwrap_or_default();
        Self {
            api: Api::new(&url),
            collector: CollectorWatch::new(),
            id,
            settings,
            done,
            db,
            next_enroll_ms: 0,
            next_heartbeat_ms: 0,
            next_upload_ms: now_ms() + 20_000,
            last_urgent_ms: 0,
            reached_server: false,
            force_update: false,
            failures: 0,
            svc_cpu: CpuMeter::default(),
            col_cpu: CpuMeter::default(),
            col_pid: None,
            logs: None,
        }
    }

    fn event(&self, kind: &str, data: serde_json::Value) {
        if let Err(e) = self.db.push_event(kind, data) {
            log::warn!("event {kind}: {e}");
        }
    }

    pub fn run(mut self, rx: Receiver<Signal>) {
        let safe_mode =
            unsafe { windows::Win32::UI::WindowsAndMessaging::GetSystemMetrics(windows::Win32::UI::WindowsAndMessaging::SM_CLEANBOOT) };
        self.event(
            "service_start",
            serde_json::json!({ "version": VERSION, "boot_ms": system::boot_time_ms(), "safe_mode": safe_mode != 0 }),
        );
        let _ = self.db.set("installed_version", VERSION);
        let mut tick: u64 = 0;
        loop {
            match rx.recv_timeout(Duration::from_secs(1)) {
                Ok(Signal::Stop) => {
                    self.stopping("service_stop");
                    return;
                }
                Ok(Signal::Shutdown) => {
                    self.stopping("shutdown");
                    return;
                }
                Ok(Signal::Session(what, session)) => {
                    let user = system::session_user(session).map(|u| u.name);
                    self.event(what, serde_json::json!({ "session": session, "user": user }));
                    self.collector.ensure(&self.db);
                }
                Ok(Signal::Power(what)) => {
                    self.event(what, serde_json::json!({}));
                    if what == "resume" {
                        self.next_heartbeat_ms = 0; // tell the server right away
                    }
                }
                Err(RecvTimeoutError::Timeout) => {}
                Err(RecvTimeoutError::Disconnected) => return,
            }
            tick += 1;
            if tick % 5 == 1 {
                self.collector.ensure(&self.db);
            }
            self.periodic();
        }
    }

    fn stopping(&mut self, why: &str) {
        log::info!("stopping: {why}");
        self.event(why, serde_json::json!({ "version": VERSION }));
        self.collector.stop(why);
        // one last quick heartbeat so the server knows this was a clean stop, not a pulled cable
        if self.id.is_some() {
            let body = self.heartbeat_body();
            if let Some(id) = &self.id {
                let _ = self.api.heartbeat(&id.device, &id.key, &body);
            }
        }
    }

    fn periodic(&mut self) {
        let now = now_ms();
        if self.id.is_none() {
            if now >= self.next_enroll_ms {
                self.try_enroll();
            }
            return;
        }
        if now >= self.next_heartbeat_ms {
            let ok = self.heartbeat();
            // offline: back off up to 5 minutes, so a PC without network does not keep the CPU busy
            self.failures = if ok { 0 } else { (self.failures + 1).min(5) };
            let base = self.settings.heartbeat_seconds as i64 * 1000;
            self.next_heartbeat_ms = now + if ok { base } else { (base * (1 << self.failures)).min(300_000) };
            updater::after_start(&self.db, self.reached_server);
        }
        if now >= self.next_upload_ms {
            self.upload();
            self.next_upload_ms = now + self.settings.upload_seconds as i64 * 1000;
        }
        // a break started or ended: the dashboard shows it live, so it goes now, not with the next upload
        // (not while the server cannot be reached: then the normal upload retries it)
        if self.failures == 0 && now - self.last_urgent_ms >= 10_000 && self.db.has_urgent_events().unwrap_or(false) {
            self.last_urgent_ms = now;
            self.upload_batches();
        }
    }

    fn try_enroll(&mut self) {
        self.next_enroll_ms = now_ms() + 120_000;
        let Some(code) = system::reg_get_string(raqeeb_win::REG_KEY, "EnrollCode") else {
            log::warn!("not enrolled and no enrollment code (install again with ENROLL_CODE=XXXXX-XXXXX)");
            self.next_enroll_ms = now_ms() + 600_000;
            return;
        };
        let key = DeviceKey::generate();
        let info = serde_json::json!({
            "hostname": system::hostname(),
            "os": system::os_description(),
            "agent_version": VERSION,
            "cpu": system::reg_get_string(r"HARDWARE\DESCRIPTION\System\CentralProcessor\0", "ProcessorNameString"),
            "cores": std::thread::available_parallelism().map(|n| n.get()).unwrap_or(0),
        });
        match self.api.enroll(&code, &key, info) {
            Ok(reply) => {
                let Some(sealed) = system::protect(&key.seed()) else {
                    log::error!("could not protect the device key");
                    return;
                };
                if let Err(e) = std::fs::write(raqeeb_win::key_path(), sealed) {
                    log::error!("could not save the device key: {e}");
                    return;
                }
                let _ = self.db.set("device_id", &reply.device_id);
                self.save_config(&reply.config.version, &reply.config.settings);
                system::reg_delete(raqeeb_win::REG_KEY, "EnrollCode");
                log::info!("enrolled as {}", reply.device_id);
                self.event("enrolled", serde_json::json!({ "device_id": reply.device_id }));
                self.id = Some(Identity { device: reply.device_id, key });
                self.next_heartbeat_ms = 0;
            }
            Err(e) => {
                log::error!("enrollment failed: {e}");
                if e.is_permanent() {
                    // wrong / used / expired code: wait for a new install, check now and then
                    self.next_enroll_ms = now_ms() + 600_000;
                }
            }
        }
    }

    fn save_config(&mut self, version: &str, settings: &serde_json::Value) {
        let _ = self.db.set("config", &settings.to_string());
        let _ = self.db.set("config_version", version);
        self.settings = Settings::from_json(settings);
        let _ = self.db.push_control("reload_config", &serde_json::json!({}));
    }

    fn health(&mut self) -> Health {
        let now = now_ms();
        let cores = std::thread::available_parallelism().map(|n| n.get() as u32).unwrap_or(1);
        let mut h = Health { cores, ..Default::default() };
        if let Some(u) = raqeeb_win::usage::this_process() {
            h.svc_mb = Some(mb(u.memory_bytes));
            h.svc_cpu = self.svc_cpu.sample(now, u.cpu_ms, cores);
        }
        if self.collector.pid() != self.col_pid {
            self.col_pid = self.collector.pid();
            self.col_cpu.reset(); // a new collector process: its CPU counter starts again
        }
        if let Some(u) = self.collector.usage() {
            h.col_mb = Some(mb(u.memory_bytes));
            h.col_cpu = self.col_cpu.sample(now, u.cpu_ms, cores);
        }
        if let Some((total, free)) = raqeeb_win::usage::memory() {
            h.ram_mb = Some((total / 1_048_576) as u32);
            h.ram_free_mb = Some((free / 1_048_576) as u32);
        }
        h.disk_free_mb = raqeeb_win::usage::disk_free(&raqeeb_win::data_dir()).map(|b| b / 1_048_576);
        let db = raqeeb_win::db_path();
        let queue: u64 = [db.clone(), db.with_extension("db-wal")].iter().filter_map(|p| std::fs::metadata(p).ok()).map(|m| m.len()).sum();
        h.queue_mb = Some(mb(queue));
        h
    }

    fn heartbeat_body(&mut self) -> HeartbeatBody {
        let health = Some(self.health());
        let (queue_minutes, queue_shots) = self.db.counts().unwrap_or((0, 0));
        let session = system::active_console_session()
            .and_then(|s| system::session_user(s).map(|u| serde_json::json!({ "id": s, "sid": u.sid, "user": u.name })));
        HeartbeatBody {
            agent_version: VERSION.into(),
            hostname: system::hostname(),
            os: system::os_description(),
            local_time: now_ms(),
            boot_time: Some(system::boot_time_ms()),
            config_version: self.db.get("config_version").ok().flatten(),
            collector: self.collector.state().into(),
            queue_minutes,
            queue_shots,
            session,
            done_commands: self.done.clone(),
            health,
            logs: self.logs.clone(),
        }
    }

    fn heartbeat(&mut self) -> bool {
        if self.id.is_none() {
            return false;
        }
        let body = self.heartbeat_body();
        let Some(id) = &self.id else { return false };
        let reply = match self.api.heartbeat(&id.device, &id.key, &body) {
            Ok(r) => r,
            Err(e) => {
                log::warn!("heartbeat: {e}");
                return false;
            }
        };
        self.reached_server = true;
        let _ = self.db.set("last_ok_ms", &now_ms().to_string());
        // the server has the results (and the logs) now
        self.done.clear();
        self.logs = None;
        let _ = self.db.delete("done_commands");

        if self.db.get("config_version").ok().flatten().as_deref() != Some(reply.config_version.as_str()) {
            let (device, key) = (id.device.clone(), DeviceKey::from_seed(&id.key.seed()).expect("seed"));
            match self.api.config(&device, &key) {
                Ok(c) => {
                    log::info!("new settings {}", c.version);
                    self.save_config(&c.version, &c.settings);
                }
                Err(e) => log::warn!("config: {e}"),
            }
        }
        for c in reply.commands {
            let result = self.command(c.id, &c.kind);
            log::info!("command {} {}: {:?}", c.id, c.kind, result);
            self.done.push(CommandResult { id: c.id, ok: result.is_ok(), result: Some(result.unwrap_or_else(|e| e)) });
            if c.kind == "uninstall" {
                // tell the server now: after msiexec there is no next heartbeat
                let body = self.heartbeat_body();
                if let Some(id) = &self.id {
                    let _ = self.api.heartbeat(&id.device, &id.key, &body);
                }
                break;
            }
        }
        if !self.done.is_empty() {
            let _ = self.db.set("done_commands", &serde_json::to_string(&self.done).unwrap_or_default());
        }
        if let Some(offer) = reply.update {
            self.offer(&offer);
        }
        true
    }

    fn offer(&mut self, offer: &raqeeb_core::protocol::ReleaseOffer) {
        let Some(id) = &self.id else { return };
        let forced = std::mem::take(&mut self.force_update);
        match updater::consider(&self.api, &id.device, &id.key, &self.db, &self.settings, offer, forced) {
            Outcome::NotNow => {}
            Outcome::Started(v) => log::info!("update to {v} started"),
            Outcome::Failed(e) => {
                log::error!("update {}: {e}", offer.version);
                self.event("update_failed", serde_json::json!({ "to": offer.version, "why": e }));
            }
        }
    }

    fn command(&mut self, id: i64, kind: &str) -> Result<String, String> {
        match kind {
            "upload_logs" => {
                let files = read_logs();
                let n = files.len();
                self.logs = Some(serde_json::json!({ "command": id, "files": files }));
                self.next_heartbeat_ms = now_ms() + 2_000; // goes with the next heartbeat, in a moment
                Ok(format!("{n} file(s)"))
            }
            "screenshot_now" => {
                self.db.push_control("screenshot_now", &serde_json::json!({})).map_err(|e| e.to_string())?;
                self.next_upload_ms = now_ms() + 15_000;
                Ok("queued".into())
            }
            "restart_collector" => {
                self.collector.restart(&self.db, "asked by the dashboard");
                Ok(self.collector.state().into())
            }
            "resend_config" => {
                let _ = self.db.delete("config_version");
                self.next_heartbeat_ms = now_ms() + 2_000;
                Ok("will reload".into())
            }
            "update_now" => {
                self.force_update = true;
                let Some(id) = &self.id else { return Err("not enrolled".into()) };
                match self.api.update_offer(&id.device, &id.key) {
                    Ok(Some(offer)) => {
                        self.offer(&offer);
                        Ok(format!("offered {}", offer.version))
                    }
                    Ok(None) => {
                        self.force_update = false;
                        Ok("already up to date".into())
                    }
                    Err(e) => Err(e.to_string()),
                }
            }
            "uninstall" => {
                let code = system::reg_get_string(raqeeb_win::REG_KEY, "ProductCode").ok_or("product code unknown")?;
                // report first: after this the service is gone
                self.event("uninstall", serde_json::json!({}));
                self.upload();
                raqeeb_win::process::spawn_detached("msiexec.exe", &["/x", &code, "/qn", "/norestart"]).map_err(|e| e.to_string())?;
                Ok("uninstalling".into())
            }
            other => Err(format!("not supported in {VERSION}: {other}")),
        }
    }

    /// Sends what is queued: minute/event batches first (small, important), then screenshots.
    /// Minutes and events (not screenshots). false = the server could not be reached: try again later.
    fn upload_batches(&mut self) -> bool {
        let Some(id) = &self.id else { return false };
        for _ in 0..20 {
            let batch = match self.db.next_batch(500) {
                Ok(Some(b)) => b,
                Ok(None) => break,
                Err(e) => {
                    log::error!("queue: {e}");
                    break;
                }
            };
            match self.api.ingest(&id.device, &id.key, &batch.id, &batch.minutes, &batch.events) {
                Ok(r) => {
                    log::debug!("batch {} → {r}", batch.id);
                    let _ = self.db.ack_batch(&batch.id);
                }
                Err(e) if dropped(&e) => {
                    log::error!("batch {} refused for good, dropped: {e}", batch.id);
                    let _ = self.db.ack_batch(&batch.id);
                }
                Err(e) => {
                    log::warn!("batch {}: {e}", batch.id);
                    return false;
                }
            }
        }
        true
    }

    fn upload(&mut self) {
        if !self.upload_batches() {
            return;
        }
        let Some(id) = &self.id else { return };
        match self.db.trim_shots(MAX_QUEUED_SHOTS) {
            Ok(n) if n > 0 => self.event("screenshots_dropped", serde_json::json!({ "count": n, "why": "queue full" })),
            _ => {}
        }
        for _ in 0..30 {
            let shot = match self.db.next_shot() {
                Ok(Some(s)) => s,
                _ => break,
            };
            if shot.attempts > 50 {
                let _ = self.db.delete_shot(&shot.id);
                continue;
            }
            match self.api.screenshot(&id.device, &id.key, &shot.meta, &shot.data) {
                Ok(_) => {
                    let _ = self.db.delete_shot(&shot.id);
                }
                Err(e) if dropped(&e) => {
                    log::error!("screenshot {} refused for good, dropped: {e}", shot.id);
                    let _ = self.db.delete_shot(&shot.id);
                }
                Err(e) => {
                    log::warn!("screenshot {}: {e}", shot.id);
                    let _ = self.db.shot_failed(&shot.id);
                    return;
                }
            }
        }
    }
}

/// The server will never take it (bad data, too big, the id belongs to someone else): resending would block the queue.
/// 401 is NOT here: it may be a clock or a revoked device, and the data must wait.
fn dropped(e: &ApiError) -> bool {
    matches!(e.status(), Some(400 | 409 | 413))
}
