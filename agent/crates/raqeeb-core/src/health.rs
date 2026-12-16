//! What the agent itself costs the PC, sent with every heartbeat so the pilot week can measure it
//! (the promise was «very light on old PCs»: this is how we check it, per device, every minute).

use serde::Serialize;

/// CPU time of one process turned into a percentage of the whole PC between two readings.
#[derive(Debug, Default)]
pub struct CpuMeter {
    last: Option<(i64, u64)>, // (wall ms, process cpu ms)
}

impl CpuMeter {
    /// `cpu_ms`: the process's kernel + user time so far. Returns the share of all cores since the last call
    /// (one decimal), or `None` on the first call, after a restart of the process (cpu went down) or a clock jump.
    pub fn sample(&mut self, wall_ms: i64, cpu_ms: u64, cores: u32) -> Option<f64> {
        let prev = self.last.replace((wall_ms, cpu_ms));
        let (w0, c0) = prev?;
        let dw = wall_ms - w0;
        if dw <= 0 || cpu_ms < c0 || cores == 0 {
            return None;
        }
        let pct = (cpu_ms - c0) as f64 * 100.0 / (dw as f64 * cores as f64);
        Some((pct.min(100.0) * 10.0).round() / 10.0)
    }
    pub fn reset(&mut self) {
        self.last = None;
    }
}

/// The `health` object of the heartbeat. Short keys; every field may be missing on a PC that refuses the call.
#[derive(Debug, Clone, Serialize, Default, PartialEq)]
pub struct Health {
    /// service memory (working set), MB
    #[serde(skip_serializing_if = "Option::is_none")]
    pub svc_mb: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub svc_cpu: Option<f64>,
    /// collector memory, MB (none while nobody is signed in)
    #[serde(skip_serializing_if = "Option::is_none")]
    pub col_mb: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub col_cpu: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub ram_mb: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub ram_free_mb: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub disk_free_mb: Option<u64>,
    /// the local queue file (minutes, events, screenshots not sent yet), MB
    #[serde(skip_serializing_if = "Option::is_none")]
    pub queue_mb: Option<f64>,
    pub cores: u32,
}

pub fn mb(bytes: u64) -> f64 {
    ((bytes as f64 / 1_048_576.0) * 10.0).round() / 10.0
}

/// The newest `max` bytes of a log file, starting at a whole line, as text (lossy: a log is not worth failing on).
pub fn tail(bytes: &[u8], max: usize) -> String {
    if bytes.len() <= max {
        return String::from_utf8_lossy(bytes).into_owned();
    }
    let cut = &bytes[bytes.len() - max..];
    let start = cut.iter().position(|b| *b == b'\n').map(|i| i + 1).unwrap_or(0);
    String::from_utf8_lossy(&cut[start..]).into_owned()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cpu_share_of_all_cores() {
        let mut m = CpuMeter::default();
        assert_eq!(m.sample(0, 1_000, 4), None);
        // 600 ms of CPU in 60 s on 4 cores = 0.25 %
        assert_eq!(m.sample(60_000, 1_600, 4), Some(0.3));
        assert_eq!(m.sample(120_000, 1_600, 4), Some(0.0));
        // restarted process: its counter went down
        assert_eq!(m.sample(180_000, 10, 4), None);
        assert_eq!(m.sample(240_000, 60_010, 1), Some(100.0));
        // the clock went back
        assert_eq!(m.sample(200_000, 60_020, 1), None);
    }

    #[test]
    fn health_is_compact() {
        let h = Health { svc_mb: Some(mb(9_437_184)), cores: 2, ..Default::default() };
        assert_eq!(serde_json::to_string(&h).unwrap(), r#"{"svc_mb":9.0,"cores":2}"#);
    }

    #[test]
    fn tail_starts_on_a_line() {
        let log = b"first line\nsecond line\nthird\n";
        assert_eq!(tail(log, 100), "first line\nsecond line\nthird\n");
        assert_eq!(tail(log, 15), "third\n");
        assert_eq!(tail(b"no newline at all", 5), "t all");
    }
}
