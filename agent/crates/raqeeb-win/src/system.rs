//! Registry, DPAPI, machine and session facts.

use windows::core::{HSTRING, PCWSTR, PWSTR};
use windows::Win32::Foundation::{CloseHandle, LocalFree, HANDLE, HLOCAL};
use windows::Win32::Security::Authorization::ConvertSidToStringSidW;
use windows::Win32::Security::Cryptography::{CryptProtectData, CryptUnprotectData, CRYPTPROTECT_LOCAL_MACHINE, CRYPT_INTEGER_BLOB};
use windows::Win32::Security::{GetTokenInformation, TokenUser, TOKEN_USER};
use windows::Win32::System::Registry::{
    RegDeleteKeyValueW, RegGetValueW, RegSetKeyValueW, HKEY_LOCAL_MACHINE, REG_SZ, RRF_RT_REG_DWORD, RRF_RT_REG_SZ,
};
use windows::Win32::System::RemoteDesktop::{
    WTSDomainName, WTSFreeMemory, WTSGetActiveConsoleSessionId, WTSQuerySessionInformationW, WTSQueryUserToken, WTSUserName,
    WTS_CURRENT_SERVER_HANDLE, WTS_INFO_CLASS,
};
use windows::Win32::System::SystemInformation::GetTickCount64;

fn wide(s: &str) -> HSTRING {
    HSTRING::from(s)
}

/// A REG_SZ under HKLM.
pub fn reg_get_string(subkey: &str, name: &str) -> Option<String> {
    unsafe {
        let (k, n) = (wide(subkey), wide(name));
        let mut size = 0u32;
        if RegGetValueW(HKEY_LOCAL_MACHINE, &k, &n, RRF_RT_REG_SZ, None, None, Some(&mut size)).is_err() || size < 2 {
            return None;
        }
        let mut buf = vec![0u16; size as usize / 2 + 1];
        if RegGetValueW(HKEY_LOCAL_MACHINE, &k, &n, RRF_RT_REG_SZ, None, Some(buf.as_mut_ptr() as *mut _), Some(&mut size)).is_err() {
            return None;
        }
        let len = buf.iter().position(|&c| c == 0).unwrap_or(buf.len());
        let s = String::from_utf16_lossy(&buf[..len]);
        (!s.trim().is_empty()).then(|| s.trim().to_string())
    }
}

pub fn reg_get_dword(subkey: &str, name: &str) -> Option<u32> {
    unsafe {
        let (k, n) = (wide(subkey), wide(name));
        let mut v = 0u32;
        let mut size = 4u32;
        RegGetValueW(HKEY_LOCAL_MACHINE, &k, &n, RRF_RT_REG_DWORD, None, Some(&mut v as *mut u32 as *mut _), Some(&mut size)).ok().ok()?;
        Some(v)
    }
}

pub fn reg_set_string(subkey: &str, name: &str, value: &str) -> bool {
    unsafe {
        let data: Vec<u16> = value.encode_utf16().chain(std::iter::once(0)).collect();
        RegSetKeyValueW(HKEY_LOCAL_MACHINE, &wide(subkey), &wide(name), REG_SZ.0, Some(data.as_ptr() as *const _), (data.len() * 2) as u32)
            .is_ok()
    }
}

pub fn reg_delete(subkey: &str, name: &str) {
    unsafe {
        let _ = RegDeleteKeyValueW(HKEY_LOCAL_MACHINE, &wide(subkey), &wide(name));
    }
}

fn blob(data: &[u8]) -> CRYPT_INTEGER_BLOB {
    CRYPT_INTEGER_BLOB { cbData: data.len() as u32, pbData: data.as_ptr() as *mut u8 }
}

unsafe fn take_blob(b: CRYPT_INTEGER_BLOB) -> Vec<u8> {
    let v = std::slice::from_raw_parts(b.pbData, b.cbData as usize).to_vec();
    let _ = LocalFree(HLOCAL(b.pbData as *mut _));
    v
}

/// DPAPI, machine scope: only this PC can read it back (and the file is SYSTEM-only on top of that).
pub fn protect(data: &[u8]) -> Option<Vec<u8>> {
    unsafe {
        let input = blob(data);
        let mut out = CRYPT_INTEGER_BLOB::default();
        CryptProtectData(&input, &HSTRING::from("raqeeb"), None, None, None, CRYPTPROTECT_LOCAL_MACHINE, &mut out).ok()?;
        Some(take_blob(out))
    }
}

pub fn unprotect(data: &[u8]) -> Option<Vec<u8>> {
    unsafe {
        let input = blob(data);
        let mut out = CRYPT_INTEGER_BLOB::default();
        CryptUnprotectData(&input, None, None, None, None, 0, &mut out).ok()?;
        Some(take_blob(out))
    }
}

pub fn hostname() -> String {
    std::env::var("COMPUTERNAME").unwrap_or_else(|_| "unknown".into())
}

/// e.g. "Windows 10 Pro 22H2 (19045.5131)"
pub fn os_description() -> String {
    const K: &str = r"SOFTWARE\Microsoft\Windows NT\CurrentVersion";
    let build: u32 = reg_get_string(K, "CurrentBuild").and_then(|b| b.parse().ok()).unwrap_or(0);
    let mut name = reg_get_string(K, "ProductName").unwrap_or_else(|| "Windows".into());
    if build >= 22000 {
        name = name.replace("Windows 10", "Windows 11"); // Windows 11 still says 10 in ProductName
    }
    let display = reg_get_string(K, "DisplayVersion").unwrap_or_default();
    let ubr = reg_get_dword(K, "UBR").unwrap_or(0);
    format!("{name} {display} ({build}.{ubr})").replace("  ", " ")
}

/// unix ms
pub fn boot_time_ms() -> i64 {
    raqeeb_core::now_ms() - unsafe { GetTickCount64() } as i64
}

/// The session on the physical console (where the screen and keyboard are), if any.
pub fn active_console_session() -> Option<u32> {
    let s = unsafe { WTSGetActiveConsoleSessionId() };
    (s != 0xFFFF_FFFF).then_some(s)
}

fn session_string(session: u32, class: WTS_INFO_CLASS) -> Option<String> {
    unsafe {
        let mut p = PWSTR::null();
        let mut bytes = 0u32;
        WTSQuerySessionInformationW(WTS_CURRENT_SERVER_HANDLE, session, class, &mut p, &mut bytes).ok()?;
        let s = p.to_string().ok();
        WTSFreeMemory(p.0 as *mut _);
        s.filter(|s| !s.is_empty())
    }
}

#[derive(Debug, Clone)]
pub struct SessionUser {
    pub sid: String,
    /// DOMAIN\user
    pub name: String,
}

/// The Windows account signed in to `session`; None at the sign-in screen.
pub fn session_user(session: u32) -> Option<SessionUser> {
    let user = session_string(session, WTSUserName)?;
    let domain = session_string(session, WTSDomainName).unwrap_or_default();
    let sid = unsafe {
        let mut token = HANDLE::default();
        WTSQueryUserToken(session, &mut token).ok()?;
        let mut len = 0u32;
        let _ = GetTokenInformation(token, TokenUser, None, 0, &mut len);
        let mut buf = vec![0u8; len as usize];
        let ok = GetTokenInformation(token, TokenUser, Some(buf.as_mut_ptr() as *mut _), len, &mut len).is_ok();
        let _ = CloseHandle(token);
        if !ok {
            return None;
        }
        let tu = &*(buf.as_ptr() as *const TOKEN_USER);
        let mut p = PWSTR::null();
        ConvertSidToStringSidW(tu.User.Sid, &mut p).ok()?;
        let s = p.to_string().ok();
        let _ = LocalFree(HLOCAL(p.0 as *mut _));
        s?
    };
    Some(SessionUser { sid, name: if domain.is_empty() { user } else { format!("{domain}\\{user}") } })
}

pub fn pcwstr(s: &HSTRING) -> PCWSTR {
    PCWSTR(s.as_ptr())
}
