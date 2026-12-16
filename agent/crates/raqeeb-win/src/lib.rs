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
    // well-known SIDs, so it works on Arabic / any-language Windows
    let status = process::run_hidden(
        "icacls.exe",
        &[
            &data_dir().to_string_lossy(),
            "/inheritance:r",
            "/grant:r",
            "*S-1-5-18:(OI)(CI)F",
            "/grant:r",
            "*S-1-5-32-544:(OI)(CI)F",
            "/T",
            "/Q",
        ],
    )?;
    if status != 0 {
        log::warn!("icacls on the data folder returned {status}");
    }
    Ok(())
}
