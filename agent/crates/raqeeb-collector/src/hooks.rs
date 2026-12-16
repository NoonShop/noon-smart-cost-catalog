//! Low-level input hooks on a thread that does nothing else, so Windows never drops them for being slow
//! (a hook that misses LowLevelHooksTimeout is removed silently — see [`reinstall`]).

use std::sync::atomic::{AtomicI64, AtomicU32, Ordering};
use windows::Win32::Foundation::{HINSTANCE, LPARAM, LRESULT, WPARAM};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::Threading::GetCurrentThreadId;
use windows::Win32::UI::WindowsAndMessaging::{
    CallNextHookEx, GetMessageW, PostThreadMessageW, SetWindowsHookExW, UnhookWindowsHookEx, HHOOK, KBDLLHOOKSTRUCT, LLKHF_INJECTED, MSG,
    MSLLHOOKSTRUCT, WH_KEYBOARD_LL, WH_MOUSE_LL, WM_APP, WM_KEYDOWN, WM_SYSKEYDOWN,
};

const LLMHF_INJECTED: u32 = 0x1;
const LLMHF_LOWER_IL_INJECTED: u32 = 0x2;
const WM_REHOOK: u32 = WM_APP + 7;

static MOUSE: AtomicU32 = AtomicU32::new(0);
static KEYS: AtomicU32 = AtomicU32::new(0);
static MOUSE_INJ: AtomicU32 = AtomicU32::new(0);
static KEYS_INJ: AtomicU32 = AtomicU32::new(0);
static LAST_EVENT_MS: AtomicI64 = AtomicI64::new(0);
static THREAD: AtomicU32 = AtomicU32::new(0);

unsafe extern "system" fn mouse_proc(code: i32, w: WPARAM, l: LPARAM) -> LRESULT {
    if code >= 0 {
        let info = &*(l.0 as *const MSLLHOOKSTRUCT);
        if info.flags & (LLMHF_INJECTED | LLMHF_LOWER_IL_INJECTED) != 0 {
            MOUSE_INJ.fetch_add(1, Ordering::Relaxed);
        } else {
            MOUSE.fetch_add(1, Ordering::Relaxed);
        }
        LAST_EVENT_MS.store(raqeeb_core::now_ms(), Ordering::Relaxed);
    }
    CallNextHookEx(HHOOK::default(), code, w, l)
}

unsafe extern "system" fn keyboard_proc(code: i32, w: WPARAM, l: LPARAM) -> LRESULT {
    if code >= 0 && (w.0 as u32 == WM_KEYDOWN || w.0 as u32 == WM_SYSKEYDOWN) {
        // only that a key went down — never which one
        let info = &*(l.0 as *const KBDLLHOOKSTRUCT);
        if info.flags.0 & LLKHF_INJECTED.0 != 0 {
            KEYS_INJ.fetch_add(1, Ordering::Relaxed);
        } else {
            KEYS.fetch_add(1, Ordering::Relaxed);
        }
        LAST_EVENT_MS.store(raqeeb_core::now_ms(), Ordering::Relaxed);
    }
    CallNextHookEx(HHOOK::default(), code, w, l)
}

unsafe fn install() -> Option<(HHOOK, HHOOK)> {
    let module = GetModuleHandleW(None).ok()?;
    let m = SetWindowsHookExW(WH_MOUSE_LL, Some(mouse_proc), HINSTANCE(module.0), 0).ok()?;
    let k = match SetWindowsHookExW(WH_KEYBOARD_LL, Some(keyboard_proc), HINSTANCE(module.0), 0) {
        Ok(k) => k,
        Err(_) => {
            let _ = UnhookWindowsHookEx(m);
            return None;
        }
    };
    Some((m, k))
}

/// Starts the hook thread.
pub fn start() {
    std::thread::Builder::new()
        .name("hooks".into())
        .spawn(|| unsafe {
            THREAD.store(GetCurrentThreadId(), Ordering::SeqCst);
            let mut hooks = install();
            if hooks.is_none() {
                log::error!("could not install input hooks");
            }
            let mut msg = MSG::default();
            while GetMessageW(&mut msg, None, 0, 0).as_bool() {
                if msg.message == WM_REHOOK {
                    if let Some((m, k)) = hooks.take() {
                        let _ = UnhookWindowsHookEx(m);
                        let _ = UnhookWindowsHookEx(k);
                    }
                    hooks = install();
                    log::warn!("input hooks reinstalled (ok: {})", hooks.is_some());
                }
            }
        })
        .expect("hook thread");
}

/// Windows dropped the hooks (input arrives but we count nothing): put them back.
pub fn reinstall() {
    let t = THREAD.load(Ordering::SeqCst);
    if t != 0 {
        unsafe {
            let _ = PostThreadMessageW(t, WM_REHOOK, WPARAM(0), LPARAM(0));
        }
    }
}

/// Counts since the last call (reset to zero).
pub fn take() -> raqeeb_core::minute::InputCounts {
    raqeeb_core::minute::InputCounts {
        mouse: MOUSE.swap(0, Ordering::Relaxed),
        keys: KEYS.swap(0, Ordering::Relaxed),
        mouse_injected: MOUSE_INJ.swap(0, Ordering::Relaxed),
        keys_injected: KEYS_INJ.swap(0, Ordering::Relaxed),
    }
}

pub fn last_event_ms() -> i64 {
    LAST_EVENT_MS.load(Ordering::Relaxed)
}
