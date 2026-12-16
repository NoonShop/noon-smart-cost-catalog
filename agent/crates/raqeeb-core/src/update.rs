//! Self-update: which release is newer, is the downloaded file the one we published, and — for the guard task —
//! whether an update went wrong and the last good version must come back.
//!
//! A release is trusted only if (1) its SHA-256 is the one the server announced and (2) that SHA-256 is signed by the
//! release key, whose public half is built into the agent (`RAQEEB_RELEASE_PUBKEY` at build time). The private half
//! lives only in GitHub Secrets. So neither the server nor the network can push a file we did not build.
//! An agent built without the key refuses every update.

use crate::protocol::{sha256_hex, verify_b64, ReleaseOffer};
use serde::{Deserialize, Serialize};

pub const RELEASE_PUBLIC_KEY: Option<&str> = option_env!("RAQEEB_RELEASE_PUBKEY");

/// The text the release key signs.
pub fn release_signed_text(version: &str, sha256: &str) -> Vec<u8> {
    format!("RAQEEB-RELEASE1\n{version}\n{}", sha256.to_ascii_lowercase()).into_bytes()
}

pub fn parse_version(v: &str) -> Option<(u32, u32, u32)> {
    let mut it = v.trim().splitn(3, '.');
    let a = it.next()?.parse().ok()?;
    let b = it.next()?.parse().ok()?;
    let c = it.next()?.split(|ch: char| !ch.is_ascii_digit()).next()?.parse().ok()?;
    Some((a, b, c))
}

pub fn is_newer(candidate: &str, current: &str) -> bool {
    match (parse_version(candidate), parse_version(current)) {
        (Some(a), Some(b)) => a > b,
        (Some(_), None) => true,
        _ => false,
    }
}

#[derive(Debug, PartialEq, Eq)]
pub enum VerifyError {
    NoReleaseKey,
    WrongSize,
    WrongHash,
    BadSignature,
}

pub fn verify_release(bytes: &[u8], offer: &ReleaseOffer, release_public_key: Option<&str>) -> Result<(), VerifyError> {
    let key = release_public_key.ok_or(VerifyError::NoReleaseKey)?;
    if bytes.len() as u64 != offer.size {
        return Err(VerifyError::WrongSize);
    }
    if sha256_hex(bytes) != offer.sha256.to_ascii_lowercase() {
        return Err(VerifyError::WrongHash);
    }
    if !verify_b64(key, &release_signed_text(&offer.version, &offer.sha256), &offer.signature) {
        return Err(VerifyError::BadSignature);
    }
    Ok(())
}

/// Written by the service just before it starts the installer; cleared by the new version once it is healthy.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct PendingUpdate {
    pub target: String,
    pub previous: String,
    pub started_ms: i64,
    /// the verified installer of the version we are leaving, kept for a rollback (if we have it)
    pub previous_msi: Option<String>,
}

#[derive(Debug, PartialEq, Eq)]
pub enum GuardAction {
    Nothing,
    /// the service is stopped / disabled: set it to automatic and start it
    StartService,
    /// the new version never became healthy: reinstall the previous one
    Rollback,
    /// the new version is healthy (or the old one came back by itself): forget the pending update
    ClearPending,
}

pub struct GuardInput<'a> {
    pub now_ms: i64,
    pub service_running: bool,
    /// the last time the service reached the server (ms), if ever
    pub last_ok_ms: Option<i64>,
    pub installed_version: &'a str,
    pub pending: Option<&'a PendingUpdate>,
}

/// How long a fresh update gets to reach the server before the guard rolls it back.
pub const UPDATE_GRACE_MS: i64 = 10 * 60_000;

pub fn guard_decision(g: &GuardInput) -> GuardAction {
    if let Some(p) = g.pending {
        let healthy_since_update = g.service_running && g.last_ok_ms.is_some_and(|t| t > p.started_ms);
        if healthy_since_update {
            return GuardAction::ClearPending;
        }
        if g.now_ms - p.started_ms > UPDATE_GRACE_MS {
            return if p.previous_msi.is_some() && g.installed_version != p.previous {
                GuardAction::Rollback
            } else if !g.service_running {
                GuardAction::StartService
            } else {
                GuardAction::ClearPending
            };
        }
        return GuardAction::Nothing; // still inside the grace period: msiexec may be running
    }
    if !g.service_running {
        GuardAction::StartService
    } else {
        GuardAction::Nothing
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::protocol::DeviceKey;

    #[test]
    fn versions() {
        assert!(is_newer("1.10.0", "1.9.9"));
        assert!(is_newer("2.0.0", "1.99.99"));
        assert!(!is_newer("1.0.0", "1.0.0"));
        assert!(!is_newer("1.0.0", "1.0.1"));
        assert!(is_newer("1.0.1", "garbage"));
        assert!(!is_newer("garbage", "1.0.0"));
        assert_eq!(parse_version("1.2.3-beta"), Some((1, 2, 3)));
    }

    fn offer(bytes: &[u8], key: &DeviceKey) -> ReleaseOffer {
        let sha = sha256_hex(bytes);
        ReleaseOffer {
            version: "1.1.0".into(),
            url: "https://x".into(),
            signature: key.sign_b64(&release_signed_text("1.1.0", &sha)),
            sha256: sha,
            size: bytes.len() as u64,
            ring: "stable".into(),
        }
    }

    #[test]
    fn release_verification() {
        let key = DeviceKey::generate();
        let pk = key.public_b64();
        let file = b"MSI bytes".to_vec();
        let o = offer(&file, &key);
        assert_eq!(verify_release(&file, &o, Some(&pk)), Ok(()));
        assert_eq!(verify_release(&file, &o, None), Err(VerifyError::NoReleaseKey));
        assert_eq!(verify_release(b"MSI bytez", &o, Some(&pk)), Err(VerifyError::WrongHash));
        assert_eq!(verify_release(b"short", &o, Some(&pk)), Err(VerifyError::WrongSize));
        // signed by someone else
        let other = DeviceKey::generate();
        assert_eq!(verify_release(&file, &offer(&file, &other), Some(&pk)), Err(VerifyError::BadSignature));
        // the signature covers the version: an old file can't be offered as a new version
        let mut renamed = o.clone();
        renamed.version = "9.9.9".into();
        assert_eq!(verify_release(&file, &renamed, Some(&pk)), Err(VerifyError::BadSignature));
    }

    #[test]
    fn guard() {
        let p =
            PendingUpdate { target: "1.1.0".into(), previous: "1.0.0".into(), started_ms: 1_000_000, previous_msi: Some("x.msi".into()) };
        let base = |now, running, last_ok: Option<i64>, installed, pending| GuardInput {
            now_ms: now,
            service_running: running,
            last_ok_ms: last_ok,
            installed_version: installed,
            pending,
        };
        assert_eq!(guard_decision(&base(0, true, Some(0), "1.0.0", None)), GuardAction::Nothing);
        assert_eq!(guard_decision(&base(0, false, Some(0), "1.0.0", None)), GuardAction::StartService);
        // during the update
        assert_eq!(guard_decision(&base(1_060_000, false, Some(900_000), "1.1.0", Some(&p))), GuardAction::Nothing);
        // healthy after it
        assert_eq!(guard_decision(&base(1_200_000, true, Some(1_100_000), "1.1.0", Some(&p))), GuardAction::ClearPending);
        // never came back → roll back
        assert_eq!(guard_decision(&base(1_000_000 + UPDATE_GRACE_MS + 1, true, Some(900_000), "1.1.0", Some(&p))), GuardAction::Rollback);
        // no old installer kept → at least make sure it runs
        let p2 = PendingUpdate { previous_msi: None, ..p.clone() };
        assert_eq!(guard_decision(&base(1_000_000 + UPDATE_GRACE_MS + 1, false, None, "1.1.0", Some(&p2))), GuardAction::StartService);
    }
}
