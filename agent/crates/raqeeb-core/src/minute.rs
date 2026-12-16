//! Second-by-second samples → one row per minute.
//!
//! The collector calls [`MinuteAccumulator::sample`] about once a second with the input counted since the last call
//! (from the low-level hooks), the foreground app / title and whether the session is locked. When the clock passes
//! into a new minute the finished minute comes back as a [`MinuteRow`]. Nothing about WHAT was typed is ever kept.

use crate::protocol::MinuteRow;
use chrono::{DateTime, SecondsFormat, TimeZone, Utc};
use std::collections::HashMap;

#[derive(Debug, Default, Clone, Copy, PartialEq, Eq)]
pub struct InputCounts {
    pub mouse: u32,
    pub keys: u32,
    /// made by software (SendInput / mouse-jiggler programs), not by a hand
    pub mouse_injected: u32,
    pub keys_injected: u32,
}

impl InputCounts {
    pub fn any(&self) -> bool {
        self.mouse + self.keys + self.mouse_injected + self.keys_injected > 0
    }
    pub fn any_real(&self) -> bool {
        self.mouse + self.keys > 0
    }
}

#[derive(Debug, Clone, Default)]
pub struct Sample {
    pub counts: InputCounts,
    pub app: Option<String>,
    pub title: Option<String>,
    pub locked: bool,
    pub sid: Option<String>,
    pub user: Option<String>,
}

#[derive(Debug, Default)]
pub struct MinuteAccumulator {
    minute: Option<i64>,
    counts: InputCounts,
    active_seconds: u32,
    locked_seconds: u32,
    seen_seconds: u32,
    last_second: Option<i64>,
    focus: HashMap<(Option<String>, Option<String>), u32>,
    sid: Option<String>,
    user: Option<String>,
}

pub fn minute_iso(minute: i64) -> String {
    Utc.timestamp_opt(minute * 60, 0).single().unwrap_or_default().to_rfc3339_opts(SecondsFormat::Secs, true)
}

impl MinuteAccumulator {
    pub fn new() -> Self {
        Self::default()
    }

    /// Adds one sample taken at `now`. Returns the previous minute when `now` is in a later one.
    /// Only real (not injected) input counts as an active second; a minute with no samples at all is not produced.
    pub fn sample(&mut self, now: DateTime<Utc>, s: Sample, track_titles: bool) -> Option<MinuteRow> {
        let minute = now.timestamp().div_euclid(60);
        let second = now.timestamp();
        let finished = match self.minute {
            Some(m) if m != minute => self.take(),
            _ => None,
        };
        self.minute = Some(minute);

        self.counts.mouse += s.counts.mouse;
        self.counts.keys += s.counts.keys;
        self.counts.mouse_injected += s.counts.mouse_injected;
        self.counts.keys_injected += s.counts.keys_injected;
        // two samples in the same second (a slow tick catching up) count that second once
        if self.last_second != Some(second) {
            self.seen_seconds += 1;
            if s.counts.any_real() {
                self.active_seconds += 1;
            }
            if s.locked {
                self.locked_seconds += 1;
            }
            if !s.locked {
                let title = if track_titles { s.title.clone() } else { None };
                *self.focus.entry((s.app.clone(), title)).or_default() += 1;
            }
        } else if s.counts.any_real() && self.active_seconds < self.seen_seconds {
            // the input arrived in a second already counted as idle
            self.active_seconds += 1;
        }
        self.last_second = Some(second);
        if s.sid.is_some() {
            self.sid = s.sid;
            self.user = s.user;
        }
        finished
    }

    /// The minute in progress, finished now (service stop, logoff, sleep).
    pub fn flush(&mut self) -> Option<MinuteRow> {
        self.take()
    }

    fn take(&mut self) -> Option<MinuteRow> {
        let minute = self.minute.take()?;
        if self.seen_seconds == 0 {
            return None;
        }
        let ((app, title), _) = self
            .focus
            .drain()
            .max_by(|a, b| a.1.cmp(&b.1).then_with(|| b.0.cmp(&a.0)))
            .unwrap_or(((None, None), 0));
        let row = MinuteRow {
            t: minute_iso(minute),
            sid: self.sid.clone(),
            user: self.user.clone(),
            m: self.counts.mouse.min(32_000),
            k: self.counts.keys.min(32_000),
            mi: self.counts.mouse_injected.min(32_000),
            ki: self.counts.keys_injected.min(32_000),
            a: self.active_seconds.min(60),
            l: self.locked_seconds * 2 > self.seen_seconds,
            app: app.map(|a| truncate(&a, 120)),
            title: title.map(|t| truncate(&t, 300)),
        };
        self.counts = InputCounts::default();
        self.active_seconds = 0;
        self.locked_seconds = 0;
        self.seen_seconds = 0;
        self.last_second = None;
        Some(row)
    }
}

pub fn truncate(s: &str, max_chars: usize) -> String {
    s.chars().take(max_chars).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn t(sec: i64) -> DateTime<Utc> {
        Utc.timestamp_opt(1_765_875_600 + sec, 0).unwrap() // 2025-12-16T09:00:00Z
    }
    fn s(mouse: u32, mi: u32, app: &str, locked: bool) -> Sample {
        Sample {
            counts: InputCounts { mouse, keys: 0, mouse_injected: mi, keys_injected: 0 },
            app: Some(app.into()),
            title: Some(format!("{app} window")),
            locked,
            sid: Some("S-1".into()),
            user: Some("PC\\u".into()),
        }
    }

    #[test]
    fn one_row_per_minute_with_dominant_app() {
        let mut acc = MinuteAccumulator::new();
        for sec in 0..60 {
            let app = if sec < 40 { "chrome.exe" } else { "excel.exe" };
            assert!(acc.sample(t(sec), s(if sec % 2 == 0 { 3 } else { 0 }, 0, app, false), true).is_none());
        }
        let row = acc.sample(t(60), s(0, 0, "chrome.exe", false), true).expect("minute finished");
        assert_eq!(row.t, "2025-12-16T09:00:00Z");
        assert_eq!(row.m, 90);
        assert_eq!(row.a, 30);
        assert_eq!(row.app.as_deref(), Some("chrome.exe"));
        assert_eq!(row.title.as_deref(), Some("chrome.exe window"));
        assert!(!row.l);
        assert_eq!(row.sid.as_deref(), Some("S-1"));
    }

    #[test]
    fn injected_input_is_counted_but_is_not_activity() {
        let mut acc = MinuteAccumulator::new();
        for sec in 0..60 {
            acc.sample(t(sec), s(0, 50, "notepad.exe", false), true);
        }
        let row = acc.flush().unwrap();
        assert_eq!((row.m, row.mi, row.a), (0, 3000, 0));
    }

    #[test]
    fn locked_minute_and_no_titles() {
        let mut acc = MinuteAccumulator::new();
        for sec in 0..60 {
            acc.sample(t(sec), s(0, 0, "x.exe", sec >= 10), false);
        }
        let row = acc.flush().unwrap();
        assert!(row.l);
        assert_eq!(row.title, None);
        assert_eq!(row.app.as_deref(), Some("x.exe"));
    }

    #[test]
    fn gap_and_repeated_second() {
        let mut acc = MinuteAccumulator::new();
        acc.sample(t(5), s(0, 0, "a.exe", false), true);
        acc.sample(t(5), s(2, 0, "a.exe", false), true); // same second, input → active once
        let row = acc.sample(t(600), s(0, 0, "a.exe", false), true).unwrap(); // 10 minutes later (sleep)
        assert_eq!((row.a, row.m), (1, 2));
        assert_eq!(row.t, "2025-12-16T09:00:00Z");
        let next = acc.flush().unwrap();
        assert_eq!(next.t, "2025-12-16T09:10:00Z");
        assert!(acc.flush().is_none());
    }
}
