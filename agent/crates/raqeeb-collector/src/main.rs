//! Raqeeb collector — started by the Raqeeb service inside the signed-in user's session, as SYSTEM.
//!
//! * low-level mouse / keyboard hooks on their own thread: COUNTS only (never which key), plus how many of them
//!   Windows marks as injected by software (mouse-jiggler programs, SendInput).
//! * once a second: foreground app + window title, locked or not → one row per minute in the shared queue.
//! * a few screenshots an hour at random moments (policy), downscaled, WebP, queued for the service to send.
//! * the red tray icon that tells the employee the PC is monitored.
//!
//! The employee is not an administrator: they can neither end this process nor read its files.
#![cfg_attr(windows, windows_subsystem = "windows")]

#[cfg(windows)]
mod app;
#[cfg(windows)]
mod capture;
#[cfg(windows)]
mod hooks;
#[cfg(windows)]
mod tray;
#[cfg(windows)]
mod winfo;

#[cfg(windows)]
fn main() {
    raqeeb_win::logger::init("collector");
    if let Err(e) = app::run() {
        log::error!("collector stopped: {e}");
        std::process::exit(1);
    }
}

#[cfg(not(windows))]
fn main() {
    eprintln!("raqeeb-collector runs on Windows only");
}
