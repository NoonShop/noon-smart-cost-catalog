//! Release tool, used by the CI workflow only.
//!
//!   raqeeb-release keygen
//!       prints a new release key pair: the private seed goes to the GitHub secret RAQEEB_RELEASE_SIGNING_KEY,
//!       the public key to the GitHub variable RAQEEB_RELEASE_PUBKEY (it is built into every agent).
//!   raqeeb-release sign <installer.msi> <version>
//!       reads the private seed from the RAQEEB_RELEASE_SIGNING_KEY environment variable and prints
//!       {"version", "sha256", "size", "signature"} — what monitor_release_publish needs.

use base64::engine::general_purpose::STANDARD as B64;
use base64::Engine;
use raqeeb_core::protocol::{sha256_hex, verify_b64, DeviceKey};
use raqeeb_core::update::{parse_version, release_signed_text};
use std::process::ExitCode;

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().collect();
    match args.get(1).map(String::as_str) {
        Some("keygen") => {
            let k = DeviceKey::generate();
            println!("RAQEEB_RELEASE_SIGNING_KEY (secret) = {}", B64.encode(k.seed()));
            println!("RAQEEB_RELEASE_PUBKEY (variable)    = {}", k.public_b64());
            ExitCode::SUCCESS
        }
        Some("sign") if args.len() == 4 => {
            let (path, version) = (&args[2], &args[3]);
            if parse_version(version).is_none() {
                eprintln!("version must look like 1.2.3");
                return ExitCode::FAILURE;
            }
            let Some(key) = std::env::var("RAQEEB_RELEASE_SIGNING_KEY")
                .ok()
                .and_then(|s| B64.decode(s.trim()).ok())
                .and_then(|seed| DeviceKey::from_seed(&seed))
            else {
                eprintln!("RAQEEB_RELEASE_SIGNING_KEY is missing or not a 32-byte base64 seed");
                return ExitCode::FAILURE;
            };
            let bytes = match std::fs::read(path) {
                Ok(b) => b,
                Err(e) => {
                    eprintln!("{path}: {e}");
                    return ExitCode::FAILURE;
                }
            };
            let sha = sha256_hex(&bytes);
            let text = release_signed_text(version, &sha);
            let signature = key.sign_b64(&text);
            assert!(verify_b64(&key.public_b64(), &text, &signature));
            if let Ok(expected) = std::env::var("RAQEEB_RELEASE_PUBKEY") {
                if !expected.trim().is_empty() && expected.trim() != key.public_b64() {
                    eprintln!("the signing key does not match RAQEEB_RELEASE_PUBKEY: agents would refuse this release");
                    return ExitCode::FAILURE;
                }
            }
            println!(
                "{}",
                serde_json::json!({ "version": version, "sha256": sha, "size": bytes.len(), "signature": signature, "public_key": key.public_b64() })
            );
            ExitCode::SUCCESS
        }
        _ => {
            eprintln!("usage: raqeeb-release keygen | raqeeb-release sign <file> <version>");
            ExitCode::FAILURE
        }
    }
}
