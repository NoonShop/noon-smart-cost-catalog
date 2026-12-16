//! Memory and CPU time of a process, the PC's memory and free disk — for the heartbeat's `health`.

use windows::core::HSTRING;
use windows::Win32::Foundation::{FILETIME, HANDLE};
use windows::Win32::Storage::FileSystem::GetDiskFreeSpaceExW;
use windows::Win32::System::ProcessStatus::{K32GetProcessMemoryInfo, PROCESS_MEMORY_COUNTERS};
use windows::Win32::System::SystemInformation::{GlobalMemoryStatusEx, MEMORYSTATUSEX};
use windows::Win32::System::Threading::{GetCurrentProcess, GetProcessTimes};

pub struct ProcUsage {
    pub memory_bytes: u64,
    /// kernel + user time so far
    pub cpu_ms: u64,
}

fn ft_ms(f: FILETIME) -> u64 {
    ((f.dwHighDateTime as u64) << 32 | f.dwLowDateTime as u64) / 10_000
}

pub fn of(handle: HANDLE) -> Option<ProcUsage> {
    unsafe {
        let mut pmc = PROCESS_MEMORY_COUNTERS { cb: std::mem::size_of::<PROCESS_MEMORY_COUNTERS>() as u32, ..Default::default() };
        if !K32GetProcessMemoryInfo(handle, &mut pmc, pmc.cb).as_bool() {
            return None;
        }
        let (mut c, mut e, mut k, mut u) = (FILETIME::default(), FILETIME::default(), FILETIME::default(), FILETIME::default());
        GetProcessTimes(handle, &mut c, &mut e, &mut k, &mut u).ok()?;
        Some(ProcUsage { memory_bytes: pmc.WorkingSetSize as u64, cpu_ms: ft_ms(k) + ft_ms(u) })
    }
}

pub fn this_process() -> Option<ProcUsage> {
    of(unsafe { GetCurrentProcess() })
}

/// (total, available) physical memory in bytes
pub fn memory() -> Option<(u64, u64)> {
    let mut m = MEMORYSTATUSEX { dwLength: std::mem::size_of::<MEMORYSTATUSEX>() as u32, ..Default::default() };
    unsafe { GlobalMemoryStatusEx(&mut m).ok()? };
    Some((m.ullTotalPhys, m.ullAvailPhys))
}

/// Free bytes on the disk that holds `path`.
pub fn disk_free(path: &std::path::Path) -> Option<u64> {
    let p = HSTRING::from(path.as_os_str());
    let mut free = 0u64;
    unsafe { GetDiskFreeSpaceExW(crate::system::pcwstr(&p), Some(&mut free), None, None).ok()? };
    Some(free)
}
