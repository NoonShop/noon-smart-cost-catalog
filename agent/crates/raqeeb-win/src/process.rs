//! Starting processes: hidden helpers (icacls, msiexec, schtasks) and the collector inside the user's session.

use std::os::windows::process::CommandExt;
use std::process::Command;
use windows::core::{HSTRING, PCWSTR, PWSTR};
use windows::Win32::Foundation::{CloseHandle, HANDLE, WAIT_TIMEOUT};
use windows::Win32::Security::{
    DuplicateTokenEx, SecurityImpersonation, SetTokenInformation, TokenPrimary, TokenSessionId, TOKEN_ACCESS_MASK, TOKEN_ADJUST_DEFAULT,
    TOKEN_ADJUST_SESSIONID, TOKEN_ALL_ACCESS, TOKEN_ASSIGN_PRIMARY, TOKEN_DUPLICATE, TOKEN_QUERY,
};
use windows::Win32::System::Diagnostics::ToolHelp::{
    CreateToolhelp32Snapshot, Process32FirstW, Process32NextW, PROCESSENTRY32W, TH32CS_SNAPPROCESS,
};
use windows::Win32::System::Threading::{
    CreateProcessAsUserW, GetCurrentProcess, GetExitCodeProcess, OpenProcess, OpenProcessToken, TerminateProcess, WaitForSingleObject,
    CREATE_NO_WINDOW, CREATE_UNICODE_ENVIRONMENT, PROCESS_INFORMATION, PROCESS_TERMINATE, STARTUPINFOW,
};

const NO_WINDOW: u32 = 0x0800_0000;
const DETACHED: u32 = 0x0000_0008 | 0x0100_0000 | 0x0000_0200; // DETACHED_PROCESS | BREAKAWAY_FROM_JOB | NEW_PROCESS_GROUP

/// Runs a console tool without a window and waits for it.
pub fn run_hidden(exe: &str, args: &[&str]) -> std::io::Result<i32> {
    let status = Command::new(exe).args(args).creation_flags(NO_WINDOW).status()?;
    Ok(status.code().unwrap_or(-1))
}

/// Starts a process that must outlive us (msiexec stops our service while it updates it).
pub fn spawn_detached(exe: &str, args: &[&str]) -> std::io::Result<u32> {
    let child = Command::new(exe).args(args).creation_flags(DETACHED | NO_WINDOW).spawn()?;
    Ok(child.id())
}

/// A process we started in a user session.
pub struct SessionProcess {
    handle: HANDLE,
    pub pid: u32,
    pub session: u32,
}

unsafe impl Send for SessionProcess {}

impl SessionProcess {
    pub fn is_running(&self) -> bool {
        unsafe { WaitForSingleObject(self.handle, 0) == WAIT_TIMEOUT }
    }
    pub fn exit_code(&self) -> Option<u32> {
        let mut code = 0u32;
        unsafe { GetExitCodeProcess(self.handle, &mut code).ok().map(|_| code) }
    }
    /// Memory and CPU time so far (for the heartbeat's `health`).
    pub fn usage(&self) -> Option<crate::usage::ProcUsage> {
        crate::usage::of(self.handle)
    }
    pub fn kill(&self) {
        unsafe {
            let _ = TerminateProcess(self.handle, 1);
            let _ = WaitForSingleObject(self.handle, 3000);
        }
    }
}

impl Drop for SessionProcess {
    fn drop(&mut self) {
        unsafe {
            let _ = CloseHandle(self.handle);
        }
    }
}

/// Starts `exe` as SYSTEM but inside `session`, on the user's desktop (winsta0\default): it can see the screen,
/// the input and draw the tray icon, while the user — not an administrator — can neither end nor change it.
pub fn launch_in_session(exe: &str, args: &str, session: u32) -> windows::core::Result<SessionProcess> {
    unsafe {
        let mut own = HANDLE::default();
        OpenProcessToken(
            GetCurrentProcess(),
            TOKEN_DUPLICATE | TOKEN_QUERY | TOKEN_ASSIGN_PRIMARY | TOKEN_ADJUST_SESSIONID | TOKEN_ADJUST_DEFAULT,
            &mut own,
        )?;
        let mut token = HANDLE::default();
        let dup = DuplicateTokenEx(own, TOKEN_ACCESS_MASK(TOKEN_ALL_ACCESS.0), None, SecurityImpersonation, TokenPrimary, &mut token);
        let _ = CloseHandle(own);
        dup?;
        let set = SetTokenInformation(token, TokenSessionId, &session as *const u32 as *const _, 4);
        if let Err(e) = set {
            let _ = CloseHandle(token);
            return Err(e);
        }

        let mut desktop: Vec<u16> = "winsta0\\default\0".encode_utf16().collect();
        let si =
            STARTUPINFOW { cb: std::mem::size_of::<STARTUPINFOW>() as u32, lpDesktop: PWSTR(desktop.as_mut_ptr()), ..Default::default() };
        let mut cmd: Vec<u16> = format!("\"{exe}\" {args}\0").encode_utf16().collect();
        let app = HSTRING::from(exe);
        let mut pi = PROCESS_INFORMATION::default();
        let r = CreateProcessAsUserW(
            token,
            PCWSTR(app.as_ptr()),
            PWSTR(cmd.as_mut_ptr()),
            None,
            None,
            false,
            CREATE_NO_WINDOW | CREATE_UNICODE_ENVIRONMENT,
            None,
            PCWSTR::null(),
            &si,
            &mut pi,
        );
        let _ = CloseHandle(token);
        r?;
        let _ = CloseHandle(pi.hThread);
        Ok(SessionProcess { handle: pi.hProcess, pid: pi.dwProcessId, session })
    }
}

/// Ends every process with this exe name (an orphan collector left by a crashed service).
pub fn kill_by_name(exe_name: &str) -> usize {
    let mut n = 0;
    unsafe {
        let Ok(snap) = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0) else { return 0 };
        let mut e = PROCESSENTRY32W { dwSize: std::mem::size_of::<PROCESSENTRY32W>() as u32, ..Default::default() };
        let mut ok = Process32FirstW(snap, &mut e).is_ok();
        while ok {
            let len = e.szExeFile.iter().position(|&c| c == 0).unwrap_or(e.szExeFile.len());
            let name = String::from_utf16_lossy(&e.szExeFile[..len]);
            if name.eq_ignore_ascii_case(exe_name) {
                if let Ok(h) = OpenProcess(PROCESS_TERMINATE, false, e.th32ProcessID) {
                    if TerminateProcess(h, 1).is_ok() {
                        n += 1;
                    }
                    let _ = CloseHandle(h);
                }
            }
            ok = Process32NextW(snap, &mut e).is_ok();
        }
        let _ = CloseHandle(snap);
    }
    n
}
