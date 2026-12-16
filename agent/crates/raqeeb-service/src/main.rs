//! Raqeeb service (LocalSystem, automatic start, restarts itself on failure).
//!
//!   raqeeb-service.exe            — started by Windows as the «Raqeeb» service
//!   raqeeb-service.exe --console  — the same work in a console window, for an administrator to see what happens
//!   raqeeb-service.exe --version
#![cfg_attr(not(windows), allow(dead_code))]

#[cfg(windows)]
mod collector;
#[cfg(windows)]
mod service;
#[cfg(windows)]
mod updater;
#[cfg(windows)]
mod worker;

#[cfg(windows)]
fn main() {
    let arg = std::env::args().nth(1).unwrap_or_default();
    match arg.as_str() {
        "--version" => println!("{}", raqeeb_core::VERSION),
        "--console" => {
            raqeeb_win::logger::init("service-console");
            let (tx, rx) = std::sync::mpsc::channel();
            std::thread::spawn(move || {
                let mut line = String::new();
                let _ = std::io::stdin().read_line(&mut line);
                let _ = tx.send(worker::Signal::Stop);
            });
            println!("Raqeeb {} — press Enter to stop", raqeeb_core::VERSION);
            worker::Worker::new().run(rx);
        }
        _ => {
            raqeeb_win::logger::init("service");
            if let Err(e) = service::start() {
                log::error!("not started by the service manager: {e}");
                eprintln!("This is a Windows service. To test it by hand: raqeeb-service.exe --console");
            }
        }
    }
}

#[cfg(not(windows))]
fn main() {
    eprintln!("raqeeb-service runs on Windows only");
}
