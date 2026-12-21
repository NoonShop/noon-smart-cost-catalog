//! The settings the server sends (company → group → employee, merged there), work hours,
//! and the random screenshot plan.

use chrono::{Datelike, NaiveDateTime, Timelike};
use serde::{Deserialize, Serialize};

/// Same keys and defaults as the company policy in db/migrations/0075_monitor_core.sql.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(default)]
pub struct Settings {
    pub screenshots_per_hour: u32,
    pub screenshot_max_width: u32,
    pub screenshot_quality: u32,
    pub screenshot_blur: bool,
    pub screenshots_outside_hours: bool,
    pub idle_after_seconds: u32,
    pub track_titles: bool,
    pub heartbeat_seconds: u32,
    pub upload_seconds: u32,
    /// 0 = Sunday … 6 = Saturday
    pub work_days: Vec<u32>,
    pub work_start: String,
    pub work_end: String,
    pub timezone: String,
    pub tray_icon: bool,
    /// «ابدأ استراحة» in the red dot's menu
    pub break_button: bool,
    /// a break nobody ended stops by itself after this long (0 = never)
    pub break_max_minutes: u32,
    /// ask «كنت فين؟» after this much work time without input
    pub ask_away: bool,
    pub ask_away_minutes: u32,
    /// «YYYY-MM-DD» days that are not work days for this PC's person: official holidays and approved leaves
    /// (server 0098). A shift is off when the day it started on is here.
    pub off_days: Vec<String>,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            screenshots_per_hour: 6,
            screenshot_max_width: 1280,
            screenshot_quality: 60,
            screenshot_blur: false,
            screenshots_outside_hours: false,
            idle_after_seconds: 180,
            track_titles: true,
            heartbeat_seconds: 60,
            upload_seconds: 300,
            work_days: vec![0, 1, 2, 3, 4, 6],
            work_start: "09:00".into(),
            work_end: "17:00".into(),
            timezone: "Africa/Cairo".into(),
            tray_icon: true,
            break_button: true,
            break_max_minutes: 60,
            ask_away: true,
            ask_away_minutes: 10,
            off_days: Vec::new(),
        }
    }
}

fn hhmm(s: &str) -> Option<u32> {
    let (h, m) = s.split_once(':')?;
    let (h, m): (u32, u32) = (h.parse().ok()?, m.parse().ok()?);
    (h < 24 && m < 60).then_some(h * 60 + m)
}

impl Settings {
    /// Unknown keys are ignored and missing ones take the defaults, so an older agent survives a newer server.
    pub fn from_json(v: &serde_json::Value) -> Self {
        let mut s: Settings = serde_json::from_value(v.clone()).unwrap_or_default();
        s.screenshots_per_hour = s.screenshots_per_hour.min(30);
        s.screenshot_max_width = s.screenshot_max_width.clamp(640, 3840);
        s.screenshot_quality = s.screenshot_quality.clamp(20, 95);
        s.idle_after_seconds = s.idle_after_seconds.clamp(30, 3600);
        s.heartbeat_seconds = s.heartbeat_seconds.clamp(30, 300);
        s.upload_seconds = s.upload_seconds.clamp(30, 3600);
        s.break_max_minutes = s.break_max_minutes.min(240);
        s.ask_away_minutes = s.ask_away_minutes.clamp(5, 240);
        s
    }

    /// Inside the work shift, by the PC's local time. A shift may cross midnight (e.g. 22:00 → 06:00):
    /// then the part after midnight belongs to the day the shift started.
    pub fn is_work_time(&self, local: NaiveDateTime) -> bool {
        let (Some(start), Some(end)) = (hhmm(&self.work_start), hhmm(&self.work_end)) else { return true };
        let minute = local.hour() * 60 + local.minute();
        let today = local.weekday().num_days_from_sunday();
        let yesterday = (today + 6) % 7;
        let on =
            |days_back: i64, dow: u32| self.work_days.contains(&dow) && !self.is_off_day(local.date() - chrono::Duration::days(days_back));
        if start == end {
            return on(0, today);
        }
        if start < end {
            on(0, today) && minute >= start && minute < end
        } else {
            (minute >= start && on(0, today)) || (minute < end && on(1, yesterday))
        }
    }

    fn is_off_day(&self, day: chrono::NaiveDate) -> bool {
        if self.off_days.is_empty() {
            return false;
        }
        let key = day.format("%Y-%m-%d").to_string();
        self.off_days.contains(&key)
    }

    pub fn screenshots_now(&self, local: NaiveDateTime) -> bool {
        self.screenshots_per_hour > 0 && (self.screenshots_outside_hours || self.is_work_time(local))
    }
}

/// The seconds within an hour (0..3600) at which to take screenshots: the hour is cut into `n` equal slots and one
/// random moment is picked in each, so they are unpredictable but never all bunched together.
/// The first and last 20 s of every slot are skipped so two shots are never seconds apart.
pub fn screenshot_plan(n: u32, mut rand: impl FnMut() -> u32) -> Vec<u32> {
    if n == 0 {
        return vec![];
    }
    let slot = 3600 / n;
    let margin = if slot > 60 { 20 } else { 0 };
    (0..n)
        .map(|i| {
            let span = slot - 2 * margin;
            i * slot + margin + if span > 0 { rand() % span } else { 0 }
        })
        .collect()
}

/// A random u32 from the OS (used for the plan; no seedable generator needed).
pub fn os_random() -> u32 {
    let mut b = [0u8; 4];
    getrandom::getrandom(&mut b).expect("OS random generator");
    u32::from_le_bytes(b)
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::NaiveDate;

    fn at(y: i32, mo: u32, d: u32, h: u32, mi: u32) -> NaiveDateTime {
        NaiveDate::from_ymd_opt(y, mo, d).unwrap().and_hms_opt(h, mi, 0).unwrap()
    }

    #[test]
    fn work_hours_day_shift() {
        let s = Settings::default(); // 09:00–17:00, Friday off
        assert!(s.is_work_time(at(2026, 12, 16, 9, 0))); // Wednesday
        assert!(s.is_work_time(at(2026, 12, 16, 16, 59)));
        assert!(!s.is_work_time(at(2026, 12, 16, 17, 0)));
        assert!(!s.is_work_time(at(2026, 12, 16, 8, 59)));
        assert!(!s.is_work_time(at(2026, 12, 18, 11, 0))); // Friday
        assert!(s.is_work_time(at(2026, 12, 19, 11, 0))); // Saturday
    }

    #[test]
    fn work_hours_night_shift() {
        let s = Settings { work_start: "22:00".into(), work_end: "06:00".into(), work_days: vec![4], ..Default::default() };
        assert!(s.is_work_time(at(2026, 12, 17, 23, 0))); // Thursday night
        assert!(s.is_work_time(at(2026, 12, 18, 5, 0))); // … into Friday morning
        assert!(!s.is_work_time(at(2026, 12, 18, 23, 0))); // Friday night: not a work day
    }

    #[test]
    fn holidays_and_leaves_are_off() {
        let s = Settings { off_days: vec!["2026-12-16".into()], ..Default::default() };
        assert!(!s.is_work_time(at(2026, 12, 16, 11, 0))); // a Wednesday, but a holiday
        assert!(s.is_work_time(at(2026, 12, 17, 11, 0)));
        // a night shift that started on the day off is off after midnight too
        let n = Settings {
            work_start: "22:00".into(),
            work_end: "06:00".into(),
            work_days: vec![3, 4],
            off_days: vec!["2026-12-16".into()],
            ..Default::default()
        };
        assert!(!n.is_work_time(at(2026, 12, 16, 23, 0)));
        assert!(!n.is_work_time(at(2026, 12, 17, 5, 0)));
        assert!(n.is_work_time(at(2026, 12, 17, 23, 0)));
        // an older server sends no off_days
        let old = Settings::from_json(&serde_json::json!({ "work_days": [3] }));
        assert!(old.off_days.is_empty() && old.is_work_time(at(2026, 12, 16, 11, 0)));
    }

    #[test]
    fn settings_from_json_tolerates_unknown_and_out_of_range() {
        let s = Settings::from_json(&serde_json::json!({ "screenshots_per_hour": 500, "new_key": 1, "track_titles": false }));
        assert_eq!(s.screenshots_per_hour, 30);
        assert!(!s.track_titles);
        assert_eq!(s.idle_after_seconds, 180);
        assert_eq!(Settings::from_json(&serde_json::json!("garbage")), Settings::default());
    }

    #[test]
    fn plan_is_spread_over_the_hour() {
        let mut x = 12345u32;
        let p = screenshot_plan(6, || {
            x = x.wrapping_mul(1103515245).wrapping_add(12345);
            x >> 8
        });
        assert_eq!(p.len(), 6);
        for (i, s) in p.iter().enumerate() {
            let slot = i as u32 * 600;
            assert!(*s >= slot + 20 && *s < slot + 580, "{s} not inside slot {i}");
        }
        assert!(screenshot_plan(0, || 0).is_empty());
        assert_eq!(screenshot_plan(30, || 0), (0..30).map(|i| i * 120 + 20).collect::<Vec<_>>());
    }
}
