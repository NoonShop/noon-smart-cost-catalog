//! Breaks and «كنت فين؟» — the employee's own word for time away from the PC.
//!
//! * A **break** starts from the red dot's menu (استراحة / صلاة / غدا) and ends with «رجعت» — or by itself after the
//!   policy's `break_max_minutes`, so a forgotten break does not eat the rest of the day.
//! * **«كنت فين؟»**: when input comes back after at least `ask_away_minutes` of work time with none (idle, locked, asleep),
//!   the collector asks once, from the red dot: meeting, work call, work away from the PC, break, personal.
//!   Only the work-time part of the gap is asked about; nothing is asked outside work hours or during a break.
//!
//! The answers go to the server as events (`break_start`, `break_end`, `away_explained`); the server turns them into
//! periods and labels those minutes «استراحة» or «شغل بعيد عن الجهاز» instead of «خامل».

use crate::policy::Settings;
use chrono::NaiveDateTime;
use serde::{Deserialize, Serialize};

/// (code, Arabic label)
pub const BREAK_REASONS: [(&str, &str); 3] = [("break", "استراحة"), ("prayer", "صلاة"), ("lunch", "غدا")];
pub const AWAY_REASONS: [(&str, &str); 5] =
    [("meeting", "اجتماع"), ("phone", "مكالمة شغل"), ("offsite", "شغل بعيد عن الجهاز"), ("break", "استراحة"), ("personal", "ظرف شخصي")];

pub fn label(code: &str) -> &'static str {
    BREAK_REASONS.iter().chain(AWAY_REASONS.iter()).find(|(c, _)| *c == code).map(|(_, l)| *l).unwrap_or("—")
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Break {
    pub since_ms: i64,
    pub reason: String,
}

impl Break {
    /// Ended by itself (the employee forgot «رجعت»)?
    pub fn expired(&self, now_ms: i64, s: &Settings) -> bool {
        s.break_max_minutes > 0 && now_ms - self.since_ms >= s.break_max_minutes as i64 * 60_000
    }
    pub fn end_ms(&self, now_ms: i64, s: &Settings) -> i64 {
        if self.expired(now_ms, s) {
            self.since_ms + s.break_max_minutes as i64 * 60_000
        } else {
            now_ms
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct AwayQuestion {
    pub from_ms: i64,
    pub to_ms: i64,
}

impl AwayQuestion {
    pub fn minutes(&self) -> i64 {
        (self.to_ms - self.from_ms) / 60_000
    }
}

/// Watches input once a second and finds the gaps to ask about.
#[derive(Debug, Default)]
pub struct AwayTracker {
    /// the last moment we know the employee was at the PC
    last_input_ms: Option<i64>,
}

const MINUTE: i64 = 60_000;
/// longest gap worth asking about (a whole night is not «where were you»)
const MAX_GAP: i64 = 12 * 60 * MINUTE;

impl AwayTracker {
    pub fn new() -> Self {
        Self::default()
    }

    /// `idle_ms`: time since the last input (Windows' GetLastInputInfo), `locked`: the session is locked.
    /// `local`: unix ms → the PC's local time (for the work hours). Returns a new question when the employee is back.
    pub fn observe(
        &mut self,
        now_ms: i64,
        idle_ms: i64,
        locked: bool,
        on_break: bool,
        s: &Settings,
        local: impl Fn(i64) -> NaiveDateTime,
    ) -> Option<AwayQuestion> {
        if locked {
            return None;
        }
        let input_at = now_ms - idle_ms.max(0);
        let prev = self.last_input_ms;
        if prev.is_none_or(|p| input_at > p) {
            self.last_input_ms = Some(input_at);
        }
        // back = input in the last 2 seconds, after a gap
        let prev = prev?;
        if idle_ms > 2_000 || on_break || !s.ask_away || s.ask_away_minutes == 0 {
            return None;
        }
        let gap_end = input_at;
        if gap_end - prev < s.ask_away_minutes as i64 * MINUTE || gap_end - prev > MAX_GAP {
            return None;
        }
        // keep only the work-time part, minute by minute (at most 720 steps, once per return)
        let mut first = None;
        let mut last = None;
        let mut work = 0i64;
        let mut t = prev - prev.rem_euclid(MINUTE) + MINUTE; // the first whole minute after the last input
        while t + MINUTE <= gap_end {
            if s.is_work_time(local(t)) {
                first.get_or_insert(t);
                last = Some(t + MINUTE);
                work += 1;
            }
            t += MINUTE;
        }
        let (Some(from_ms), Some(to_ms)) = (first, last) else { return None };
        (work >= s.ask_away_minutes as i64).then_some(AwayQuestion { from_ms, to_ms })
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::{DateTime, NaiveDate};

    /// Wednesday 16 Dec 2026, local = UTC in these tests
    fn at(h: u32, m: u32) -> i64 {
        NaiveDate::from_ymd_opt(2026, 12, 16).unwrap().and_hms_opt(h, m, 0).unwrap().and_utc().timestamp_millis()
    }
    fn local(ms: i64) -> NaiveDateTime {
        DateTime::from_timestamp_millis(ms).unwrap().naive_utc()
    }

    #[test]
    fn asks_after_a_long_gap_in_work_hours() {
        let s = Settings::default(); // 09:00–17:00, ask after 10 minutes
        let mut t = AwayTracker::new();
        assert_eq!(t.observe(at(10, 0), 0, false, false, &s, local), None);
        // locked for half an hour: nothing while locked
        assert_eq!(t.observe(at(10, 20), 20 * MINUTE, true, false, &s, local), None);
        // back at 10:31
        let q = t.observe(at(10, 31), 0, false, false, &s, local).unwrap();
        assert_eq!((q.from_ms, q.to_ms), (at(10, 1), at(10, 31)));
        assert_eq!(q.minutes(), 30);
        // asked once
        assert_eq!(t.observe(at(10, 31) + 1_000, 0, false, false, &s, local), None);
    }

    #[test]
    fn short_gaps_reading_and_breaks_are_not_asked() {
        let s = Settings::default();
        let mut t = AwayTracker::new();
        t.observe(at(11, 0), 0, false, false, &s, local);
        assert_eq!(t.observe(at(11, 8), 0, false, false, &s, local), None, "8 minutes: too short");
        // reading: idle grows but no return yet
        assert_eq!(t.observe(at(11, 30), 22 * MINUTE, false, false, &s, local), None);
        // back, but it was a break
        assert_eq!(t.observe(at(11, 40), 0, false, true, &s, local), None);
        let off = Settings { ask_away: false, ..Settings::default() };
        let mut t = AwayTracker::new();
        t.observe(at(12, 0), 0, false, false, &off, local);
        assert_eq!(t.observe(at(12, 40), 0, false, false, &off, local), None, "switched off by the policy");
    }

    #[test]
    fn only_the_work_time_part() {
        let s = Settings::default();
        // last input at 08:40 (before the shift), back 09:25 → asked about 09:00–09:25
        let mut t2 = AwayTracker::new();
        t2.observe(at(8, 40), 0, false, false, &s, local);
        let q = t2.observe(at(9, 25), 0, false, false, &s, local).unwrap();
        assert_eq!((q.from_ms, q.to_ms), (at(9, 0), at(9, 25)));
        // back at 09:05 after an early start: only 5 work minutes → not asked
        let mut t3 = AwayTracker::new();
        t3.observe(at(8, 30), 0, false, false, &s, local);
        assert_eq!(t3.observe(at(9, 5), 0, false, false, &s, local), None);
        // a whole night is not asked about
        let mut t4 = AwayTracker::new();
        t4.observe(at(16, 59) - 24 * 60 * MINUTE, 0, false, false, &s, local);
        assert_eq!(t4.observe(at(9, 30), 0, false, false, &s, local), None);
    }

    #[test]
    fn a_forgotten_break_ends_by_itself() {
        let s = Settings::default(); // 60 minutes
        let b = Break { since_ms: at(13, 0), reason: "lunch".into() };
        assert!(!b.expired(at(13, 59), &s));
        assert_eq!(b.end_ms(at(13, 30), &s), at(13, 30));
        assert!(b.expired(at(14, 0), &s));
        assert_eq!(b.end_ms(at(15, 10), &s), at(14, 0));
        assert_eq!(label("offsite"), "شغل بعيد عن الجهاز");
        assert_eq!(label("lunch"), "غدا");
    }
}
