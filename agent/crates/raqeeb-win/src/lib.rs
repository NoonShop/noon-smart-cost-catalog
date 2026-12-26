//! Windows plumbing shared by the service, the collector and the guard.
#![cfg(windows)]

pub mod logger;
pub mod process;
pub mod system;
pub mod usage;

use std::path::PathBuf;

pub const SERVICE_NAME: &str = "Raqeeb";
pub const GUARD_TASK: &str = "Raqeeb Guard";
pub const REG_KEY: &str = r"SOFTWARE\Raqeeb";

/// `C:\ProgramData\Raqeeb` — data, queue, key, logs. Readable by SYSTEM and Administrators only.
pub fn data_dir() -> PathBuf {
    let base = std::env::var_os("ProgramData").map(PathBuf::from).unwrap_or_else(|| PathBuf::from(r"C:\ProgramData"));
    base.join("Raqeeb")
}
pub fn db_path() -> PathBuf {
    data_dir().join("raqeeb.db")
}
pub fn key_path() -> PathBuf {
    data_dir().join("device.key")
}
pub fn updates_dir() -> PathBuf {
    data_dir().join("updates")
}
pub fn logs_dir() -> PathBuf {
    data_dir().join("logs")
}
/// The folder the running exe is in (Program Files\Raqeeb).
pub fn install_dir() -> PathBuf {
    std::env::current_exe().ok().and_then(|p| p.parent().map(PathBuf::from)).unwrap_or_default()
}

/// Creates the data folders and locks them to SYSTEM + Administrators (no inheritance from ProgramData,
/// where every user may read).
pub fn prepare_data_dir() -> std::io::Result<()> {
    for d in [data_dir(), updates_dir(), logs_dir()] {
        std::fs::create_dir_all(&d)?;
    }
    lock_dir(&data_dir())
}

/// Locks a folder to SYSTEM + Administrators (well-known SIDs, so it works on Arabic / any-language Windows), and
/// sets everything inside it back to inheriting from it.
///
/// Not `icacls <dir> /grant (OI)(CI)… /inheritance:r /T`: on the files inside, that drops the inherited rights and
/// the inheritance-only grant does not apply to a file, so a file that already existed was left with no rights at
/// all, not even for SYSTEM. 1.0.0–1.0.3 did that at every service start, and the first restart after an update
/// left the service unable to open its own queue and logs. The `/reset` also repairs a PC that was hit.
pub fn lock_dir(dir: &std::path::Path) -> std::io::Result<()> {
    let d = dir.to_string_lossy();
    let status = process::run_hidden(
        "icacls.exe",
        &[&d, "/inheritance:r", "/grant:r", "*S-1-5-18:(OI)(CI)F", "/grant:r", "*S-1-5-32-544:(OI)(CI)F", "/Q"],
    )?;
    if status != 0 {
        log::warn!("icacls on {d} returned {status}");
    }
    if std::fs::read_dir(dir)?.next().is_some() {
        let inside = dir.join("*");
        let status = process::run_hidden("icacls.exe", &[&inside.to_string_lossy(), "/reset", "/T", "/C", "/Q"])?;
        if status != 0 {
            log::warn!("icacls /reset inside {d} returned {status}");
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    /// The service locks its folder at every start. A second start, with the queue and the logs already in it,
    /// must leave them readable (it once took every right off the files and the service could not open its queue).
    #[test]
    fn files_stay_readable_after_a_second_lock() {
        let dir = std::env::temp_dir().join(format!("raqeeb-acl-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(dir.join("logs")).unwrap();
        super::lock_dir(&dir).unwrap();
        std::fs::write(dir.join("raqeeb.db"), b"queue").unwrap();
        std::fs::write(dir.join("logs").join("service.log"), b"log").unwrap();
        super::lock_dir(&dir).unwrap();
        let out = std::process::Command::new("icacls.exe").arg(dir.join("raqeeb.db")).output().unwrap();
        println!("{}", String::from_utf8_lossy(&out.stdout));
        assert_eq!(std::fs::read(dir.join("raqeeb.db")).unwrap(), b"queue");
        assert_eq!(std::fs::read(dir.join("logs").join("service.log")).unwrap(), b"log");
        std::fs::OpenOptions::new().append(true).open(dir.join("raqeeb.db")).unwrap();
        super::lock_dir(&dir).unwrap();
        assert_eq!(std::fs::read(dir.join("raqeeb.db")).unwrap(), b"queue");
        let _ = std::fs::remove_dir_all(&dir);
    }

    /// A PC hit by the old lock (files with no rights at all) gets its files back at the next start.
    #[test]
    fn repairs_files_left_without_rights() {
        let dir = std::env::temp_dir().join(format!("raqeeb-acl2-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(dir.join("logs")).unwrap();
        std::fs::write(dir.join("raqeeb.db"), b"queue").unwrap();
        std::fs::write(dir.join("logs").join("service.log"), b"log").unwrap();
        let d = dir.to_string_lossy();
        let old = ["/inheritance:r", "/grant:r", "*S-1-5-18:(OI)(CI)F", "/grant:r", "*S-1-5-32-544:(OI)(CI)F", "/T", "/Q"];
        std::process::Command::new("icacls.exe").arg(&*d).args(old).status().unwrap();
        std::process::Command::new("icacls.exe").arg(&*d).args(old).status().unwrap();
        assert!(std::fs::read(dir.join("raqeeb.db")).is_err(), "the old lock no longer breaks files: this test proves nothing");
        super::lock_dir(&dir).unwrap();
        assert_eq!(std::fs::read(dir.join("raqeeb.db")).unwrap(), b"queue");
        assert_eq!(std::fs::read(dir.join("logs").join("service.log")).unwrap(), b"log");
        let _ = std::fs::remove_dir_all(&dir);
    }
}
