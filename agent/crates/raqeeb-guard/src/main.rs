//! Raqeeb guard — the scheduled task «Raqeeb Guard» runs it as SYSTEM every 10 minutes (and at start-up).
//!
//! * the service is stopped or set to disabled → set it back to automatic and start it (and log it: on a PC where
//!   the employee is not an administrator this should never happen, so it is worth an alert);
//! * an update started more than 10 minutes ago and the new version never reached the server → reinstall the
//!   previous installer (kept in ProgramData\Raqeeb\updates).
//!
//! It does as little as possible and exits; it is not replaced by updates often.
#![cfg_attr(windows, windows_subsystem = "windows")]

#[cfg(windows)]
fn main() {
    use raqeeb_core::outbox::Outbox;
    use raqeeb_core::update::{guard_decision, GuardAction, GuardInput, PendingUpdate};
    use windows_service::service::{ServiceAccess, ServiceStartType, ServiceState};
    use windows_service::service_manager::{ServiceManager, ServiceManagerAccess};

    raqeeb_win::logger::init("guard");
    let Ok(manager) = ServiceManager::local_computer(None::<&str>, ServiceManagerAccess::CONNECT) else {
        log::error!("no access to the service manager");
        return;
    };
    let access = ServiceAccess::QUERY_STATUS | ServiceAccess::START | ServiceAccess::CHANGE_CONFIG | ServiceAccess::QUERY_CONFIG;
    let service = match manager.open_service(raqeeb_win::SERVICE_NAME, access) {
        Ok(s) => Some(s),
        Err(e) => {
            log::error!("service missing: {e}");
            None
        }
    };
    let running = service
        .as_ref()
        .and_then(|s| s.query_status().ok())
        .is_some_and(|st| matches!(st.current_state, ServiceState::Running | ServiceState::StartPending));

    let db = Outbox::open(&raqeeb_win::db_path()).ok();
    let get = |k: &str| db.as_ref().and_then(|d| d.get(k).ok().flatten());
    let pending: Option<PendingUpdate> = get("pending_update").and_then(|s| serde_json::from_str(&s).ok());
    let installed =
        raqeeb_win::system::reg_get_string(raqeeb_win::REG_KEY, "Version").or_else(|| get("installed_version")).unwrap_or_default();
    let input = GuardInput {
        now_ms: raqeeb_core::now_ms(),
        service_running: running,
        last_ok_ms: get("last_ok_ms").and_then(|v| v.parse().ok()),
        installed_version: &installed,
        pending: pending.as_ref(),
    };
    let event = |kind: &str, data: serde_json::Value| {
        if let Some(d) = &db {
            let _ = d.push_event(kind, data);
        }
    };

    match guard_decision(&input) {
        GuardAction::Nothing => {}
        GuardAction::ClearPending => {
            if let Some(d) = &db {
                let _ = d.delete("pending_update");
            }
        }
        GuardAction::StartService => {
            let Some(s) = service else { return };
            if let Ok(cfg) = s.query_config() {
                if cfg.start_type != ServiceStartType::AutoStart {
                    log::warn!("service start type was {:?}: set back to automatic", cfg.start_type);
                    let _ = raqeeb_win::process::run_hidden("sc.exe", &["config", raqeeb_win::SERVICE_NAME, "start=", "auto"]);
                    event("service_reenabled", serde_json::json!({ "was": format!("{:?}", cfg.start_type) }));
                }
            }
            match s.start::<&str>(&[]) {
                Ok(()) => {
                    log::warn!("service was not running: started");
                    event("guard_started_service", serde_json::json!({}));
                }
                Err(e) => log::error!("could not start the service: {e}"),
            }
        }
        GuardAction::Rollback => {
            let Some(p) = pending else { return };
            let Some(msi) = p.previous_msi.clone() else { return };
            log::error!("update to {} failed: reinstalling {} from {msi}", p.target, p.previous);
            event("update_rollback", serde_json::json!({ "from": p.target, "to": p.previous }));
            if let Some(d) = &db {
                let failed = d.get(&format!("update_failed:{}", p.target)).ok().flatten().and_then(|v| v.parse::<u32>().ok()).unwrap_or(0);
                let _ = d.set(&format!("update_failed:{}", p.target), &(failed + 1).to_string());
                let _ = d.delete("pending_update");
            }
            let log_path = raqeeb_win::logs_dir().join(format!("msi-rollback-{}.log", p.previous));
            let _ = raqeeb_win::process::spawn_detached(
                "msiexec.exe",
                &["/i", &msi, "/qn", "/norestart", "/l*v", &log_path.to_string_lossy(), "RAQEEB_UPDATE=1"],
            );
        }
    }
}

#[cfg(not(windows))]
fn main() {
    eprintln!("raqeeb-guard runs on Windows only");
}
