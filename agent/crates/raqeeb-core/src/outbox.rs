//! The local SQLite file both agent processes share (`C:\ProgramData\Raqeeb\raqeeb.db`, SYSTEM + Administrators only).
//!
//! * the collector writes finished minutes, events and screenshots; the service sends them and deletes what the
//!   server confirmed. Nothing is lost while the PC is offline (a week of minutes is ~10 000 rows).
//! * a batch keeps its id until the server confirms it, so a resend after a lost answer is stored once.
//! * `kv` holds small state (device id, config, pending update …); `control` carries orders from the service
//!   to the collector (take a screenshot now, reload config).
//!
//! WAL mode + busy timeout: the two processes never block each other for long.

use rusqlite::{params, Connection, OptionalExtension};
use serde_json::Value;
use std::path::Path;
use std::time::Duration;

pub struct Outbox {
    db: Connection,
}

pub struct Batch {
    pub id: String,
    pub minutes: Vec<Value>,
    pub events: Vec<Value>,
}

pub struct Shot {
    pub id: String,
    pub meta: String,
    pub data: Vec<u8>,
    pub attempts: i64,
}

type R<T> = rusqlite::Result<T>;

impl Outbox {
    pub fn open(path: &Path) -> R<Self> {
        let db = Connection::open(path)?;
        db.busy_timeout(Duration::from_secs(10))?;
        db.execute_batch(
            "pragma journal_mode = wal;
             pragma synchronous = normal;
             create table if not exists minutes (minute text primary key, row text not null, batch text);
             create table if not exists events   (id integer primary key, row text not null, batch text);
             create table if not exists shots    (id text primary key, meta text not null, data blob not null,
                                                  created integer not null, attempts integer not null default 0);
             create table if not exists kv       (key text primary key, value text not null);
             create table if not exists control  (id integer primary key, kind text not null, payload text not null default '{}');
             create index if not exists minutes_batch on minutes (batch);
             create index if not exists events_batch on events (batch);",
        )?;
        Ok(Self { db })
    }

    pub fn open_memory() -> R<Self> {
        Self::open(Path::new(":memory:"))
    }

    // ---------- collector side ----------

    /// A later row for the same minute replaces the earlier one (collector restarted inside a minute) unless the
    /// earlier one is already in a batch being sent.
    pub fn push_minute(&self, row: &crate::protocol::MinuteRow) -> R<()> {
        let json = serde_json::to_string(row).expect("serializable");
        self.db.execute(
            "insert into minutes (minute, row) values (?1, ?2)
             on conflict (minute) do update set row = excluded.row where minutes.batch is null",
            params![row.t, json],
        )?;
        Ok(())
    }

    pub fn push_event(&self, kind: &str, data: Value) -> R<()> {
        let row =
            serde_json::json!({ "t": chrono::Utc::now().to_rfc3339_opts(chrono::SecondsFormat::Millis, true), "kind": kind, "data": data });
        self.db.execute("insert into events (row) values (?1)", params![row.to_string()])?;
        Ok(())
    }

    pub fn push_shot(&self, id: &str, meta: &str, data: &[u8]) -> R<()> {
        self.db.execute(
            "insert or ignore into shots (id, meta, data, created) values (?1, ?2, ?3, ?4)",
            params![id, meta, data, crate::now_ms()],
        )?;
        Ok(())
    }

    // ---------- service side ----------

    /// The batch to send: the one already being sent (same id), or a new one of up to `max` rows.
    pub fn next_batch(&self, max: usize) -> R<Option<Batch>> {
        let pending: Option<String> = self
            .db
            .query_row(
                "select batch from minutes where batch is not null union all select batch from events where batch is not null limit 1",
                [],
                |r| r.get(0),
            )
            .optional()?;
        let id = match pending {
            Some(id) => id,
            None => {
                let id = uuid::Uuid::new_v4().to_string();
                let tx = self.db.unchecked_transaction()?;
                let m = tx.execute(
                    "update minutes set batch = ?1 where minute in (select minute from minutes where batch is null order by minute limit ?2)",
                    params![id, max as i64],
                )?;
                let e = tx.execute(
                    "update events set batch = ?1 where id in (select id from events where batch is null order by id limit ?2)",
                    params![id, max as i64],
                )?;
                tx.commit()?;
                if m + e == 0 {
                    return Ok(None);
                }
                id
            }
        };
        let rows = |sql: &str| -> R<Vec<Value>> {
            let mut st = self.db.prepare(sql)?;
            let v = st
                .query_map(params![id], |r| r.get::<_, String>(0))?
                .filter_map(|s| s.ok().and_then(|s| serde_json::from_str(&s).ok()))
                .collect();
            Ok(v)
        };
        let minutes = rows("select row from minutes where batch = ?1 order by minute")?;
        let events = rows("select row from events where batch = ?1 order by id")?;
        Ok(Some(Batch { id, minutes, events }))
    }

    /// The server stored the batch (or refused it for good): forget it.
    pub fn ack_batch(&self, id: &str) -> R<()> {
        self.db.execute("delete from minutes where batch = ?1", params![id])?;
        self.db.execute("delete from events where batch = ?1", params![id])?;
        Ok(())
    }

    pub fn next_shot(&self) -> R<Option<Shot>> {
        self.db
            .query_row("select id, meta, data, attempts from shots order by created limit 1", [], |r| {
                Ok(Shot { id: r.get(0)?, meta: r.get(1)?, data: r.get(2)?, attempts: r.get(3)? })
            })
            .optional()
    }

    pub fn shot_failed(&self, id: &str) -> R<()> {
        // to the back of the queue, so one file the server keeps refusing does not block the others
        self.db.execute(
            "update shots set attempts = attempts + 1, created = max(?2, (select max(created) from shots) + 1) where id = ?1",
            params![id, crate::now_ms()],
        )?;
        Ok(())
    }

    pub fn delete_shot(&self, id: &str) -> R<()> {
        self.db.execute("delete from shots where id = ?1", params![id])?;
        Ok(())
    }

    /// Keeps the queued screenshots under `max_bytes` (oldest go first) when the PC is offline for days.
    pub fn trim_shots(&self, max_bytes: i64) -> R<usize> {
        let mut dropped = 0;
        loop {
            let total: i64 = self.db.query_row("select coalesce(sum(length(data)), 0) from shots", [], |r| r.get(0))?;
            if total <= max_bytes {
                return Ok(dropped);
            }
            let n = self.db.execute("delete from shots where id = (select id from shots order by created limit 1)", [])?;
            if n == 0 {
                return Ok(dropped);
            }
            dropped += n;
        }
    }

    /// A break started or ended, or «كنت فين؟» was answered, and the server has not got it yet: the dashboard
    /// shows these live, so the service sends them right away instead of waiting for the next upload.
    pub fn has_urgent_events(&self) -> R<bool> {
        let n: i64 = self.db.query_row(
            r#"select count(*) from events
                where batch is null and (row like '%"kind":"break^_%' escape '^' or row like '%"kind":"away^_explained"%' escape '^')"#,
            [],
            |r| r.get(0),
        )?;
        Ok(n > 0)
    }

    pub fn counts(&self) -> R<(i64, i64)> {
        let m: i64 = self.db.query_row("select count(*) from minutes", [], |r| r.get(0))?;
        let s: i64 = self.db.query_row("select count(*) from shots", [], |r| r.get(0))?;
        Ok((m, s))
    }

    // ---------- state ----------

    pub fn get(&self, key: &str) -> R<Option<String>> {
        self.db.query_row("select value from kv where key = ?1", params![key], |r| r.get(0)).optional()
    }

    pub fn set(&self, key: &str, value: &str) -> R<()> {
        self.db.execute(
            "insert into kv (key, value) values (?1, ?2) on conflict (key) do update set value = excluded.value",
            params![key, value],
        )?;
        Ok(())
    }

    pub fn delete(&self, key: &str) -> R<()> {
        self.db.execute("delete from kv where key = ?1", params![key])?;
        Ok(())
    }

    // ---------- service → collector ----------

    pub fn push_control(&self, kind: &str, payload: &Value) -> R<()> {
        self.db.execute("insert into control (kind, payload) values (?1, ?2)", params![kind, payload.to_string()])?;
        Ok(())
    }

    pub fn pop_control(&self) -> R<Vec<(String, Value)>> {
        let tx = self.db.unchecked_transaction()?;
        let rows: Vec<(String, Value)> = {
            let mut st = tx.prepare("select kind, payload from control order by id")?;
            let v = st
                .query_map([], |r| Ok((r.get::<_, String>(0)?, r.get::<_, String>(1)?)))?
                .filter_map(|x| x.ok())
                .map(|(k, p)| (k, serde_json::from_str(&p).unwrap_or(Value::Null)))
                .collect();
            v
        };
        tx.execute("delete from control", [])?;
        tx.commit()?;
        Ok(rows)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::protocol::MinuteRow;

    fn minute(t: &str, m: u32) -> MinuteRow {
        MinuteRow { t: t.into(), m, ..Default::default() }
    }

    #[test]
    fn breaks_are_urgent() {
        let o = Outbox::open_memory().unwrap();
        o.push_event("logon", serde_json::json!({})).unwrap();
        o.push_event("breakfast", serde_json::json!({})).unwrap();
        assert!(!o.has_urgent_events().unwrap());
        o.push_event("break_end", serde_json::json!({ "reason": "lunch" })).unwrap();
        assert!(o.has_urgent_events().unwrap());
        // once it is in a batch being sent, it is the upload's job
        let b = o.next_batch(10).unwrap().unwrap();
        assert!(!o.has_urgent_events().unwrap());
        o.ack_batch(&b.id).unwrap();
        o.push_event("away_explained", serde_json::json!({})).unwrap();
        assert!(o.has_urgent_events().unwrap());
    }

    #[test]
    fn batch_keeps_its_id_until_acked() {
        let o = Outbox::open_memory().unwrap();
        assert!(o.next_batch(10).unwrap().is_none());
        o.push_minute(&minute("2026-12-16T09:00:00Z", 1)).unwrap();
        o.push_minute(&minute("2026-12-16T09:01:00Z", 2)).unwrap();
        o.push_event("logon", serde_json::json!({})).unwrap();
        let b = o.next_batch(10).unwrap().unwrap();
        assert_eq!((b.minutes.len(), b.events.len()), (2, 1));
        // more rows arrive while sending; a resend is the same batch
        o.push_minute(&minute("2026-12-16T09:02:00Z", 3)).unwrap();
        let again = o.next_batch(10).unwrap().unwrap();
        assert_eq!(again.id, b.id);
        assert_eq!(again.minutes.len(), 2);
        o.ack_batch(&b.id).unwrap();
        let next = o.next_batch(10).unwrap().unwrap();
        assert_ne!(next.id, b.id);
        assert_eq!(next.minutes[0]["m"], 3);
    }

    #[test]
    fn batch_size_limit_and_minute_replace() {
        let o = Outbox::open_memory().unwrap();
        for i in 0..5 {
            o.push_minute(&minute(&format!("2026-12-16T09:0{i}:00Z"), i)).unwrap();
        }
        o.push_minute(&minute("2026-12-16T09:00:00Z", 99)).unwrap(); // replaces: not sent yet
        let b = o.next_batch(2).unwrap().unwrap();
        assert_eq!(b.minutes.len(), 2);
        assert_eq!(b.minutes[0]["m"], 99);
        o.push_minute(&minute("2026-12-16T09:00:00Z", 7)).unwrap(); // in a batch: kept as sent
        assert_eq!(o.next_batch(2).unwrap().unwrap().minutes[0]["m"], 99);
    }

    #[test]
    fn shots_queue_and_trim() {
        let o = Outbox::open_memory().unwrap();
        o.push_shot("a", "{}", &[0u8; 100]).unwrap();
        std::thread::sleep(Duration::from_millis(2));
        o.push_shot("b", "{}", &[0u8; 100]).unwrap();
        o.push_shot("b", "{}", &[0u8; 100]).unwrap(); // same id once
        assert_eq!(o.counts().unwrap().1, 2);
        assert_eq!(o.next_shot().unwrap().unwrap().id, "a");
        o.shot_failed("a").unwrap(); // goes to the back of the queue
        assert_eq!(o.next_shot().unwrap().unwrap().id, "b");
        assert_eq!(o.trim_shots(150).unwrap(), 1);
        assert_eq!(o.counts().unwrap().1, 1);
    }

    #[test]
    fn kv_and_control() {
        let o = Outbox::open_memory().unwrap();
        o.set("device_id", "x").unwrap();
        o.set("device_id", "y").unwrap();
        assert_eq!(o.get("device_id").unwrap().as_deref(), Some("y"));
        o.delete("device_id").unwrap();
        assert_eq!(o.get("device_id").unwrap(), None);
        o.push_control("screenshot_now", &serde_json::json!({})).unwrap();
        assert_eq!(o.pop_control().unwrap().len(), 1);
        assert!(o.pop_control().unwrap().is_empty());
    }

    #[test]
    fn two_connections_share_the_file() {
        let dir = tempfile::tempdir().unwrap();
        let p = dir.path().join("raqeeb.db");
        let a = Outbox::open(&p).unwrap();
        let b = Outbox::open(&p).unwrap();
        a.push_minute(&minute("2026-12-16T09:00:00Z", 1)).unwrap();
        assert_eq!(b.next_batch(10).unwrap().unwrap().minutes.len(), 1);
    }
}
