//! End-to-end check against a running agent API (local Deno + Postgres, see agent/tests/e2e.sh):
//!   cargo run -p raqeeb-core --example e2e -- <base url> <enroll code>
use raqeeb_core::api::Api;
use raqeeb_core::protocol::{DeviceKey, HeartbeatBody, MinuteRow};

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let (url, code) = (&args[1], &args[2]);
    let api = Api::new(url);
    let key = DeviceKey::generate();
    let r =
        api.enroll(code, &key, serde_json::json!({ "hostname": "E2E-PC", "os": "Windows 10", "agent_version": "1.0.0" })).expect("enroll");
    println!("enrolled {} config {}", r.device_id, r.config.version);
    let d = r.device_id;

    let hb = api
        .heartbeat(
            &d,
            &key,
            &HeartbeatBody {
                agent_version: "1.0.0".into(),
                hostname: "E2E-PC".into(),
                local_time: raqeeb_core::now_ms(),
                health: Some(raqeeb_core::health::Health { svc_mb: Some(6.2), col_mb: Some(10.4), cores: 2, ..Default::default() }),
                ..Default::default()
            },
        )
        .expect("heartbeat");
    assert_eq!(hb.config_version, r.config.version);
    println!("heartbeat ok, {} command(s), update {:?}", hb.commands.len(), hb.update.as_ref().map(|u| &u.version));

    let now = chrono::Utc::now().timestamp().div_euclid(60) * 60;
    let minute = |i: i64| {
        serde_json::to_value(MinuteRow {
            t: raqeeb_core::minute::minute_iso(now / 60 - i),
            sid: Some("S-1-5-21-9".into()),
            user: Some("E2E\\u".into()),
            m: 10,
            k: 20,
            a: 30,
            app: Some("excel.exe".into()),
            ..Default::default()
        })
        .unwrap()
    };
    let batch = uuid::Uuid::new_v4().to_string();
    let minutes = vec![minute(3), minute(2)];
    let events = vec![serde_json::json!({ "t": chrono::Utc::now().to_rfc3339(), "kind": "logon", "data": {} })];
    let first = api.ingest(&d, &key, &batch, &minutes, &events).expect("ingest");
    let again = api.ingest(&d, &key, &batch, &minutes, &events).expect("ingest again");
    println!("ingest {first} / resend {again}");
    assert_eq!(first["minutes"], 2);
    assert_eq!(again["duplicate"], true);

    let mut webp = b"RIFF\x10\x00\x00\x00WEBPVP8 ".to_vec();
    webp.extend_from_slice(&[0u8; 64]);
    let meta = serde_json::json!({ "id": uuid::Uuid::new_v4().to_string(), "taken_at": chrono::Utc::now().to_rfc3339(), "width": 1280, "height": 720, "phash": "-5", "is_black": false }).to_string();
    println!("screenshot {}", api.screenshot(&d, &key, &meta, &webp).expect("screenshot"));
    println!("config {:?}", api.config(&d, &key).expect("config").version);
    println!("update offer {:?}", api.update_offer(&d, &key).expect("update").map(|u| u.version));

    // a wrong key is refused
    let other = DeviceKey::generate();
    let e = api.heartbeat(&d, &other, &HeartbeatBody::default()).unwrap_err();
    assert_eq!(e.status(), Some(401));
    // the PC clock 20 minutes off does not matter: the client signs with the server's time
    println!("clock offset learned: {} ms", api.offset_ms());
    println!("E2E OK");
}
