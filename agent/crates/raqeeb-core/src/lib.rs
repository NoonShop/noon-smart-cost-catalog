//! «رقيب» agent core: everything that does not touch Windows, so it is unit-tested on any machine.
//!
//! * [`protocol`] — the wire format and the Ed25519 request signature shared with `supabase/functions/agent`.
//! * [`api`]      — a small blocking HTTPS client for the agent routes (keeps the server's clock offset).
//! * [`presence`] — breaks and «كنت فين؟» (time away from the PC, in the employee's own words).
//! * [`policy`]   — the settings the server sends, work hours and the random screenshot plan.
//! * [`minute`]   — turns second-by-second samples and input counts into one row per minute.
//! * [`outbox`]   — the SQLite queue both agent processes share (minutes, events, screenshots, state, control).
//! * [`update`]   — version order, release verification, and the guard's rollback decision.
//! * [`health`]   — what the agent costs the PC (memory, CPU), and log tails for the dashboard.
//! * [`imaging`]  — downscale / blur / perceptual hash / black-frame check for screenshots.

pub mod api;
pub mod health;
pub mod imaging;
pub mod minute;
pub mod outbox;
pub mod policy;
pub mod presence;
pub mod protocol;
pub mod update;

/// The agent's own version (the MSI version is the same number).
pub const VERSION: &str = env!("CARGO_PKG_VERSION");

/// Default API address; the installer can override it (registry `ServerUrl`).
pub const DEFAULT_SERVER_URL: &str = "https://system.usamaselim.com/functions/v1/agent";

pub fn now_ms() -> i64 {
    chrono::Utc::now().timestamp_millis()
}
