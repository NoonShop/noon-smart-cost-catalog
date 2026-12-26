//! A tiny file logger: `C:\ProgramData\Raqeeb\logs\<name>.log`, rolled to `.old.log` at 1 MB (2 MB per process at most).

use std::fs::{File, OpenOptions};
use std::io::Write;
use std::path::PathBuf;
use std::sync::Mutex;

const MAX: u64 = 1_000_000;

struct FileLogger {
    path: PathBuf,
    file: Mutex<Option<File>>,
}

impl FileLogger {
    fn open(&self) -> Option<File> {
        let open = |p: &std::path::Path| OpenOptions::new().create(true).append(true).open(p).ok();
        // the log folder cannot be written (no rights, see crate::lock_dir): Windows\Temp, so there is still a trace
        open(&self.path).or_else(|| open(&std::env::temp_dir().join(format!("raqeeb-{}", self.path.file_name()?.to_string_lossy()))))
    }
}

impl log::Log for FileLogger {
    fn enabled(&self, m: &log::Metadata) -> bool {
        m.level() <= log::Level::Info || m.target().starts_with("raqeeb")
    }
    fn log(&self, r: &log::Record) {
        if !self.enabled(r.metadata()) {
            return;
        }
        let Ok(mut guard) = self.file.lock() else { return };
        if guard.as_ref().and_then(|f| f.metadata().ok()).is_some_and(|m| m.len() > MAX) {
            *guard = None;
            let _ = std::fs::rename(&self.path, self.path.with_extension("old.log"));
        }
        if guard.is_none() {
            *guard = self.open();
        }
        if let Some(f) = guard.as_mut() {
            let _ = writeln!(f, "{} {:5} {}", chrono::Local::now().format("%Y-%m-%d %H:%M:%S"), r.level(), r.args());
        }
    }
    fn flush(&self) {
        if let Ok(mut g) = self.file.lock() {
            if let Some(f) = g.as_mut() {
                let _ = f.flush();
            }
        }
    }
}

pub fn init(name: &str) {
    let _ = std::fs::create_dir_all(crate::logs_dir());
    let logger = FileLogger { path: crate::logs_dir().join(format!("{name}.log")), file: Mutex::new(None) };
    if log::set_boxed_logger(Box::new(logger)).is_ok() {
        log::set_max_level(log::LevelFilter::Debug);
    }
    std::panic::set_hook(Box::new(|p| log::error!("panic: {p}")));
}
