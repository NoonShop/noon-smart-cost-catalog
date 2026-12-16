//! Self-update. The server offers a release (heartbeat), we download it through the agent API, check its SHA-256 and
//! the release signature, keep it in ProgramData\Raqeeb\updates and hand it to msiexec, which stops this service,
//! replaces the files and starts the new version. The new version confirms itself once it reaches the server; if it
//! never does, the guard task reinstalls the previous installer (see raqeeb-core::update::guard_decision).

use raqeeb_core::api::Api;
use raqeeb_core::outbox::Outbox;
use raqeeb_core::policy::Settings;
use raqeeb_core::protocol::{DeviceKey, ReleaseOffer};
use raqeeb_core::update::{is_newer, verify_release, PendingUpdate, RELEASE_PUBLIC_KEY};
use raqeeb_core::VERSION;

const MAX_SIZE: u64 = 60_000_000;

pub fn msi_path(version: &str) -> std::path::PathBuf {
    raqeeb_win::updates_dir().join(format!("raqeeb-{version}.msi"))
}

fn failures(db: &Outbox, version: &str) -> u32 {
    db.get(&format!("update_failed:{version}")).ok().flatten().and_then(|v| v.parse().ok()).unwrap_or(0)
}

fn pending(db: &Outbox) -> Option<PendingUpdate> {
    db.get("pending_update").ok().flatten().and_then(|s| serde_json::from_str(&s).ok())
}

/// After a start: did an update just finish (this is the new version) or fail (we are still the old one)?
/// `reached_server` = this process has had a good heartbeat.
pub fn after_start(db: &Outbox, reached_server: bool) {
    let Some(p) = pending(db) else { return };
    if p.target == VERSION {
        if reached_server {
            log::info!("update to {VERSION} confirmed");
            let _ = db.push_event("update_ok", serde_json::json!({ "from": p.previous, "to": VERSION }));
            let good = msi_path(VERSION);
            if good.exists() {
                let _ = db.set("good_msi", &good.to_string_lossy());
            }
            let _ = db.delete("pending_update");
            cleanup(&[good, p.previous_msi.map(Into::into).unwrap_or_default()]);
        }
    } else if raqeeb_core::now_ms() - p.started_ms > 15 * 60_000 {
        let n = failures(db, &p.target) + 1;
        log::error!("update to {} did not happen (attempt {n}); still on {VERSION}", p.target);
        let _ = db.push_event("update_failed", serde_json::json!({ "to": p.target, "attempt": n, "running": VERSION }));
        let _ = db.set(&format!("update_failed:{}", p.target), &n.to_string());
        let _ = db.delete("pending_update");
    }
}

/// Keeps the current and previous installers, deletes older ones.
fn cleanup(keep: &[std::path::PathBuf]) {
    if let Ok(rd) = std::fs::read_dir(raqeeb_win::updates_dir()) {
        for e in rd.flatten() {
            let p = e.path();
            if p.extension().is_some_and(|x| x.eq_ignore_ascii_case("msi")) && !keep.contains(&p) {
                let _ = std::fs::remove_file(p);
            }
        }
    }
}

/// A good moment: the employee is away for 5 minutes, or it is outside work hours, or the manager asked for it now.
fn good_moment(db: &Outbox, settings: &Settings, forced: bool) -> bool {
    if forced {
        return true;
    }
    let idle: u32 = db.get("idle_seconds").ok().flatten().and_then(|v| v.parse().ok()).unwrap_or(u32::MAX);
    idle >= 300 || !settings.is_work_time(chrono::Local::now().naive_local())
}

pub enum Outcome {
    NotNow,
    Started(String),
    Failed(String),
}

pub fn consider(api: &Api, device: &str, key: &DeviceKey, db: &Outbox, settings: &Settings, offer: &ReleaseOffer, forced: bool) -> Outcome {
    if !is_newer(&offer.version, VERSION) || pending(db).is_some() {
        return Outcome::NotNow;
    }
    if RELEASE_PUBLIC_KEY.is_none() {
        return Outcome::Failed("this build has no release key: updates are off".into());
    }
    if failures(db, &offer.version) >= 3 && !forced {
        return Outcome::NotNow; // failed three times: only when the manager asks again
    }
    if offer.size > MAX_SIZE || !good_moment(db, settings, forced) {
        return Outcome::NotNow;
    }
    let bytes = match api.download(device, key, offer.size) {
        Ok(b) => b,
        Err(e) => return Outcome::Failed(format!("download: {e}")),
    };
    if let Err(e) = verify_release(&bytes, offer, RELEASE_PUBLIC_KEY) {
        let _ = db.push_event("update_rejected", serde_json::json!({ "version": offer.version, "why": format!("{e:?}") }));
        return Outcome::Failed(format!("release check failed: {e:?}"));
    }
    let path = msi_path(&offer.version);
    if let Err(e) = std::fs::write(&path, &bytes) {
        return Outcome::Failed(format!("save installer: {e}"));
    }
    let previous_msi = db.get("good_msi").ok().flatten().filter(|p| std::path::Path::new(p).exists());
    let p = PendingUpdate { target: offer.version.clone(), previous: VERSION.into(), started_ms: raqeeb_core::now_ms(), previous_msi };
    let _ = db.set("pending_update", &serde_json::to_string(&p).expect("serializable"));
    let _ = db.push_event("update_started", serde_json::json!({ "from": VERSION, "to": offer.version }));
    let log = raqeeb_win::logs_dir().join(format!("msi-{}.log", offer.version));
    let path_s = path.to_string_lossy().to_string();
    let log_s = log.to_string_lossy().to_string();
    match raqeeb_win::process::spawn_detached("msiexec.exe", &["/i", &path_s, "/qn", "/norestart", "/l*v", &log_s, "RAQEEB_UPDATE=1"]) {
        Ok(pid) => {
            log::info!("installing {} (msiexec pid {pid})", offer.version);
            Outcome::Started(offer.version.clone())
        }
        Err(e) => {
            let _ = db.delete("pending_update");
            Outcome::Failed(format!("msiexec: {e}"))
        }
    }
}
