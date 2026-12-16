//! Blocking HTTPS client for the agent routes. One request at a time, short timeouts: the PCs are slow and
//! the network may be down for hours — the outbox keeps everything until the server confirms it.

use crate::protocol::{signed_text, DeviceKey, EnrollReply, HeartbeatBody, HeartbeatReply, ReleaseOffer};
use serde::de::DeserializeOwned;
use serde_json::Value;
use std::io::Read;
use std::sync::atomic::{AtomicI64, Ordering};
use std::time::Duration;

#[derive(Debug)]
pub enum ApiError {
    /// The server answered with an error. 4xx = do not resend the same thing; 5xx = try later.
    Http { status: u16, message: String },
    /// No answer (offline, DNS, TLS, timeout).
    Network(String),
    /// The answer was not what we expected.
    Decode(String),
}

impl ApiError {
    pub fn is_permanent(&self) -> bool {
        matches!(self, ApiError::Http { status, .. } if (400..500).contains(status) && *status != 408 && *status != 429)
    }
    pub fn status(&self) -> Option<u16> {
        match self {
            ApiError::Http { status, .. } => Some(*status),
            _ => None,
        }
    }
}

impl std::fmt::Display for ApiError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            ApiError::Http { status, message } => write!(f, "HTTP {status}: {message}"),
            ApiError::Network(m) => write!(f, "network: {m}"),
            ApiError::Decode(m) => write!(f, "decode: {m}"),
        }
    }
}
impl std::error::Error for ApiError {}

pub struct Api {
    base: String,
    agent: ureq::Agent,
    /// server clock − PC clock, so a wrong PC clock does not break the signature time check
    offset_ms: AtomicI64,
}

#[derive(serde::Deserialize)]
struct Wrapped<T> {
    data: T,
}

impl Api {
    pub fn new(base: &str) -> Self {
        let agent = ureq::AgentBuilder::new()
            .timeout_connect(Duration::from_secs(15))
            .timeout(Duration::from_secs(120))
            .user_agent(&format!("raqeeb-agent/{}", crate::VERSION))
            .build();
        Self { base: base.trim_end_matches('/').to_string(), agent, offset_ms: AtomicI64::new(0) }
    }

    pub fn server_now_ms(&self) -> i64 {
        crate::now_ms() + self.offset_ms.load(Ordering::Relaxed)
    }
    pub fn offset_ms(&self) -> i64 {
        self.offset_ms.load(Ordering::Relaxed)
    }
    pub fn learn_server_time(&self, server_ms: i64) {
        self.offset_ms.store(server_ms - crate::now_ms(), Ordering::Relaxed);
    }

    fn learn_from_date(&self, resp: &ureq::Response) {
        if let Some(d) = resp.header("date").and_then(|d| chrono::DateTime::parse_from_rfc2822(d).ok()) {
            let off = d.timestamp_millis() - crate::now_ms();
            // a Date header has 1 s resolution: only correct big drifts with it
            if (off - self.offset_ms()).abs() > 5_000 {
                self.offset_ms.store(off, Ordering::Relaxed);
            }
        }
    }

    fn send(
        &self,
        route: &str,
        device: Option<&str>,
        key: &DeviceKey,
        body: &[u8],
        meta: Option<&str>,
        content_type: &str,
    ) -> Result<ureq::Response, ApiError> {
        let time = self.server_now_ms();
        let nonce = uuid::Uuid::new_v4().to_string();
        let sig = key.sign_b64(&signed_text(route, time, &nonce, body, meta.unwrap_or("")));
        let mut req = self
            .agent
            .post(&format!("{}/{route}", self.base))
            .set("Content-Type", content_type)
            .set("X-Raqeeb-Time", &time.to_string())
            .set("X-Raqeeb-Nonce", &nonce)
            .set("X-Raqeeb-Signature", &sig);
        if let Some(d) = device {
            req = req.set("X-Raqeeb-Device", d);
        }
        if let Some(m) = meta {
            req = req.set("X-Raqeeb-Meta", m);
        }
        match req.send_bytes(body) {
            Ok(r) => {
                self.learn_from_date(&r);
                Ok(r)
            }
            Err(ureq::Error::Status(status, r)) => {
                self.learn_from_date(&r);
                let message = r
                    .into_json::<Value>()
                    .ok()
                    .and_then(|v| v.get("message").and_then(|m| m.as_str()).map(str::to_string))
                    .unwrap_or_default();
                Err(ApiError::Http { status, message })
            }
            Err(e) => Err(ApiError::Network(e.to_string())),
        }
    }

    fn call<T: DeserializeOwned>(&self, route: &str, device: &str, key: &DeviceKey, body: &Value) -> Result<T, ApiError> {
        let bytes = serde_json::to_vec(body).map_err(|e| ApiError::Decode(e.to_string()))?;
        let r = self.send(route, Some(device), key, &bytes, None, "application/json")?;
        r.into_json::<Wrapped<T>>().map(|w| w.data).map_err(|e| ApiError::Decode(e.to_string()))
    }

    pub fn enroll(&self, code: &str, key: &DeviceKey, info: Value) -> Result<EnrollReply, ApiError> {
        let body = serde_json::json!({ "code": code, "public_key": key.public_b64(), "info": info });
        let bytes = serde_json::to_vec(&body).map_err(|e| ApiError::Decode(e.to_string()))?;
        let r = self.send("enroll", None, key, &bytes, None, "application/json")?;
        r.into_json::<EnrollReply>().map_err(|e| ApiError::Decode(e.to_string()))
    }

    pub fn heartbeat(&self, device: &str, key: &DeviceKey, body: &HeartbeatBody) -> Result<HeartbeatReply, ApiError> {
        let v = serde_json::to_value(body).map_err(|e| ApiError::Decode(e.to_string()))?;
        let reply: HeartbeatReply = self.call("heartbeat", device, key, &v)?;
        self.learn_server_time(reply.server_time);
        Ok(reply)
    }

    pub fn config(&self, device: &str, key: &DeviceKey) -> Result<crate::protocol::ConfigEnvelope, ApiError> {
        self.call("config", device, key, &serde_json::json!({}))
    }

    pub fn ingest(&self, device: &str, key: &DeviceKey, batch_id: &str, minutes: &[Value], events: &[Value]) -> Result<Value, ApiError> {
        self.call("ingest", device, key, &serde_json::json!({ "batch_id": batch_id, "minutes": minutes, "events": events }))
    }

    pub fn screenshot(&self, device: &str, key: &DeviceKey, meta_json: &str, webp: &[u8]) -> Result<Value, ApiError> {
        let r = self.send("screenshot", Some(device), key, webp, Some(meta_json), "image/webp")?;
        r.into_json::<Wrapped<Value>>().map(|w| w.data).map_err(|e| ApiError::Decode(e.to_string()))
    }

    pub fn update_offer(&self, device: &str, key: &DeviceKey) -> Result<Option<ReleaseOffer>, ApiError> {
        self.call("update", device, key, &serde_json::json!({}))
    }

    /// Downloads the release the server offers this device, at most `max` bytes.
    pub fn download(&self, device: &str, key: &DeviceKey, max: u64) -> Result<Vec<u8>, ApiError> {
        let r = self.send("download", Some(device), key, b"", None, "application/octet-stream")?;
        let mut buf = Vec::new();
        r.into_reader().take(max + 1).read_to_end(&mut buf).map_err(|e| ApiError::Network(e.to_string()))?;
        if buf.len() as u64 > max {
            return Err(ApiError::Decode("release bigger than announced".into()));
        }
        Ok(buf)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn permanent_errors() {
        assert!(ApiError::Http { status: 400, message: String::new() }.is_permanent());
        assert!(ApiError::Http { status: 409, message: String::new() }.is_permanent());
        assert!(!ApiError::Http { status: 429, message: String::new() }.is_permanent());
        assert!(!ApiError::Http { status: 503, message: String::new() }.is_permanent());
        assert!(!ApiError::Network("x".into()).is_permanent());
    }

    #[test]
    fn server_clock_offset() {
        let api = Api::new("https://example.test/agent/");
        api.learn_server_time(crate::now_ms() + 300_000);
        assert!((api.server_now_ms() - crate::now_ms() - 300_000).abs() < 1_000);
        assert_eq!(api.base, "https://example.test/agent");
    }
}
