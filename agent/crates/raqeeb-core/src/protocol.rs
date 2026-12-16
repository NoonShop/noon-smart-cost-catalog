//! Wire format of the agent API and the request signature.
//!
//! Every request carries `X-Raqeeb-Device`, `X-Raqeeb-Time` (unix ms), `X-Raqeeb-Nonce` (uuid) and
//! `X-Raqeeb-Signature`: base64 Ed25519 over
//! `"RAQEEB1\n<route>\n<time>\n<nonce>\n<sha256 hex of body>\n<X-Raqeeb-Meta or empty>"`.
//! Must stay byte-for-byte identical to `signedText` in `supabase/functions/agent/handler.ts`.

use base64::engine::general_purpose::STANDARD as B64;
use base64::Engine;
use ed25519_dalek::{Signer, SigningKey, Verifier, VerifyingKey};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

pub const SIGN_PREFIX: &str = "RAQEEB1";

pub fn sha256_hex(bytes: &[u8]) -> String {
    let d = Sha256::digest(bytes);
    let mut s = String::with_capacity(64);
    for b in d {
        s.push_str(&format!("{b:02x}"));
    }
    s
}

pub fn signed_text(route: &str, time_ms: i64, nonce: &str, body: &[u8], meta: &str) -> Vec<u8> {
    format!("{SIGN_PREFIX}\n{route}\n{time_ms}\n{nonce}\n{}\n{meta}", sha256_hex(body)).into_bytes()
}

/// The device's private key. Made once on the PC at enrollment; only the public half ever leaves it.
pub struct DeviceKey(SigningKey);

impl DeviceKey {
    pub fn generate() -> Self {
        let mut seed = [0u8; 32];
        getrandom::getrandom(&mut seed).expect("OS random generator");
        Self(SigningKey::from_bytes(&seed))
    }
    pub fn from_seed(seed: &[u8]) -> Option<Self> {
        let s: [u8; 32] = seed.try_into().ok()?;
        Some(Self(SigningKey::from_bytes(&s)))
    }
    pub fn seed(&self) -> [u8; 32] {
        self.0.to_bytes()
    }
    pub fn public_b64(&self) -> String {
        B64.encode(self.0.verifying_key().to_bytes())
    }
    pub fn sign_b64(&self, data: &[u8]) -> String {
        B64.encode(self.0.sign(data).to_bytes())
    }
}

/// Checks an Ed25519 signature (base64) with a base64 public key.
pub fn verify_b64(public_b64: &str, data: &[u8], signature_b64: &str) -> bool {
    let (Ok(pk), Ok(sig)) = (B64.decode(public_b64.trim()), B64.decode(signature_b64.trim())) else { return false };
    let (Ok(pk), Ok(sig)) = (<[u8; 32]>::try_from(pk.as_slice()), <[u8; 64]>::try_from(sig.as_slice())) else { return false };
    let Ok(vk) = VerifyingKey::from_bytes(&pk) else { return false };
    vk.verify(data, &ed25519_dalek::Signature::from_bytes(&sig)).is_ok()
}

// ---------- bodies ----------

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct ConfigEnvelope {
    pub version: String,
    pub settings: serde_json::Value,
}

#[derive(Debug, Clone, Deserialize)]
pub struct EnrollReply {
    pub device_id: String,
    pub config: ConfigEnvelope,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Command {
    pub id: i64,
    pub kind: String,
    #[serde(default)]
    pub payload: serde_json::Value,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct ReleaseOffer {
    pub version: String,
    pub url: String,
    pub sha256: String,
    pub size: u64,
    pub signature: String,
    pub ring: String,
}

#[derive(Debug, Clone, Deserialize)]
pub struct HeartbeatReply {
    pub server_time: i64,
    pub config_version: String,
    #[serde(default)]
    pub commands: Vec<Command>,
    #[serde(default)]
    pub update: Option<ReleaseOffer>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct CommandResult {
    pub id: i64,
    pub ok: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub result: Option<String>,
}

#[derive(Debug, Clone, Serialize, Default)]
pub struct HeartbeatBody {
    pub agent_version: String,
    pub hostname: String,
    pub os: String,
    pub local_time: i64,
    pub boot_time: Option<i64>,
    pub config_version: Option<String>,
    pub collector: String,
    pub queue_minutes: i64,
    pub queue_shots: i64,
    pub session: Option<serde_json::Value>,
    pub done_commands: Vec<CommandResult>,
    /// what the agent costs this PC (see [`crate::health`])
    #[serde(skip_serializing_if = "Option::is_none")]
    pub health: Option<crate::health::Health>,
    /// answer to an `upload_logs` command: `{ "command": id, "files": { "service.log": "…tail…" } }`
    #[serde(skip_serializing_if = "Option::is_none")]
    pub logs: Option<serde_json::Value>,
}

/// One finished minute (field names short: a day is up to 1440 of them).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Default)]
pub struct MinuteRow {
    /// RFC 3339, UTC, on the minute
    pub t: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub sid: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub user: Option<String>,
    pub m: u32,
    pub k: u32,
    pub mi: u32,
    pub ki: u32,
    /// seconds with any input
    pub a: u32,
    pub l: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub app: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub title: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct EventRow {
    pub t: String,
    pub kind: String,
    #[serde(default)]
    pub data: serde_json::Value,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct ScreenshotMeta {
    pub id: String,
    pub taken_at: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub sid: Option<String>,
    pub width: u32,
    pub height: u32,
    /// i64 as a string (JSON numbers lose precision past 2^53)
    pub phash: String,
    pub is_black: bool,
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The same vector is checked by the Edge Function's tests (handler_test.ts → "Rust signature vector").
    #[test]
    fn signature_vector_matches_the_server() {
        let key = DeviceKey::from_seed(&[7u8; 32]).unwrap();
        let text = signed_text("heartbeat", 1_765_000_000_000, "11111111-2222-4333-8444-555555555555", b"{}", "");
        assert_eq!(
            String::from_utf8(text.clone()).unwrap(),
            "RAQEEB1\nheartbeat\n1765000000000\n11111111-2222-4333-8444-555555555555\n\
             44136fa355b3678a1146ad16f7e8649e94fb4fc21fe77e8310c060f61caaff8a\n"
        );
        let sig = key.sign_b64(&text);
        assert!(verify_b64(&key.public_b64(), &text, &sig));
        assert!(!verify_b64(&key.public_b64(), b"other", &sig));
        println!("public={} signature={}", key.public_b64(), sig);
    }

    #[test]
    fn key_roundtrip() {
        let k = DeviceKey::generate();
        let k2 = DeviceKey::from_seed(&k.seed()).unwrap();
        assert_eq!(k.public_b64(), k2.public_b64());
        assert!(DeviceKey::from_seed(&[1, 2, 3]).is_none());
    }

    #[test]
    fn minute_row_is_compact() {
        let r = MinuteRow { t: "2026-12-16T09:00:00Z".into(), m: 3, ..Default::default() };
        assert_eq!(serde_json::to_string(&r).unwrap(), r#"{"t":"2026-12-16T09:00:00Z","m":3,"k":0,"mi":0,"ki":0,"a":0,"l":false}"#);
    }
}
