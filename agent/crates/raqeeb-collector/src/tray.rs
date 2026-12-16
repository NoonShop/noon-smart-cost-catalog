//! The red dot next to the clock: the employee always knows the PC is monitored.
//! Clicking it opens a small menu: what is collected, start / end a break, answer «كنت فين؟». There is no "exit" item.

use windows::core::{w, HSTRING};
use windows::Win32::Foundation::{HWND, LPARAM, POINT, WPARAM};
use windows::Win32::Graphics::Gdi::{CreateBitmap, DeleteObject};
use windows::Win32::UI::Shell::{
    Shell_NotifyIconW, NIF_ICON, NIF_INFO, NIF_MESSAGE, NIF_TIP, NIIF_INFO, NIM_ADD, NIM_DELETE, NIM_MODIFY, NOTIFYICONDATAW,
};
use windows::Win32::UI::WindowsAndMessaging::{
    AppendMenuW, ChangeWindowMessageFilterEx, CreateIconIndirect, CreatePopupMenu, DestroyMenu, GetCursorPos, PostMessageW,
    RegisterWindowMessageW, SetForegroundWindow, TrackPopupMenuEx, HICON, HMENU, ICONINFO, MF_GRAYED, MF_POPUP, MF_SEPARATOR, MF_STRING,
    MSGFLT_ALLOW, TPM_BOTTOMALIGN, TPM_LAYOUTRTL, TPM_NONOTIFY, TPM_RETURNCMD, TPM_RIGHTBUTTON, WM_APP, WM_NULL, WM_USER,
};

pub const WM_TRAY: u32 = WM_APP + 1;
/// the employee clicked the balloon (lParam's low word with the classic tray protocol)
pub const NIN_BALLOONUSERCLICK: u32 = WM_USER + 5;
const ID: u32 = 1;
const TIP: &str = "رقيب — الجهاز ده عليه متابعة من الشركة";
const INFO_TITLE: &str = "متابعة الجهاز شغالة";
const INFO: &str = "بيتسجل: وقت الشغل، البرنامج المفتوح، ولقطات شاشة في أوقات عشوائية. مش بيتسجل أي حاجة بتكتبها.";

fn copy(dst: &mut [u16], s: &str) {
    for (d, c) in dst.iter_mut().zip(s.encode_utf16().chain(std::iter::once(0))) {
        *d = c;
    }
    if let Some(last) = dst.last_mut() {
        *last = 0;
    }
}

/// A red dot drawn in code (no icon file to ship or replace).
pub fn red_dot(size: i32) -> Option<HICON> {
    let n = size as usize;
    let mut color = vec![0u32; n * n];
    let c = (size as f32 - 1.0) / 2.0;
    let r = size as f32 * 0.42;
    for y in 0..n {
        for x in 0..n {
            let d = ((x as f32 - c).powi(2) + (y as f32 - c).powi(2)).sqrt();
            let a = ((r - d + 0.5).clamp(0.0, 1.0) * 255.0) as u32;
            if a > 0 {
                // premultiplied ARGB: red 0xE0 0x1B 0x24
                let (rr, gg, bb) = (0xE0 * a / 255, 0x1B * a / 255, 0x24 * a / 255);
                color[y * n + x] = (a << 24) | (rr << 16) | (gg << 8) | bb;
            }
        }
    }
    let mask = vec![0u8; n.div_ceil(16) * 2 * n];
    unsafe {
        let hb_color = CreateBitmap(size, size, 1, 32, Some(color.as_ptr() as *const _));
        let hb_mask = CreateBitmap(size, size, 1, 1, Some(mask.as_ptr() as *const _));
        let info = ICONINFO { fIcon: true.into(), xHotspot: 0, yHotspot: 0, hbmMask: hb_mask, hbmColor: hb_color };
        let icon = CreateIconIndirect(&info).ok();
        let _ = DeleteObject(hb_color);
        let _ = DeleteObject(hb_mask);
        icon
    }
}

fn data(hwnd: HWND) -> NOTIFYICONDATAW {
    NOTIFYICONDATAW { cbSize: std::mem::size_of::<NOTIFYICONDATAW>() as u32, hWnd: hwnd, uID: ID, ..Default::default() }
}

/// The message explorer broadcasts when it restarts (the icon must be added again).
pub fn taskbar_created() -> u32 {
    unsafe { RegisterWindowMessageW(w!("TaskbarCreated")) }
}

/// We run as SYSTEM, explorer as the user: allow explorer's messages through to our window.
pub fn allow_messages(hwnd: HWND) {
    unsafe {
        let _ = ChangeWindowMessageFilterEx(hwnd, WM_TRAY, MSGFLT_ALLOW, None);
        let _ = ChangeWindowMessageFilterEx(hwnd, taskbar_created(), MSGFLT_ALLOW, None);
    }
}

pub fn add(hwnd: HWND, icon: HICON) -> bool {
    let mut d = data(hwnd);
    d.uFlags = NIF_ICON | NIF_TIP | NIF_MESSAGE;
    d.uCallbackMessage = WM_TRAY;
    d.hIcon = icon;
    copy(&mut d.szTip, TIP);
    unsafe { Shell_NotifyIconW(NIM_ADD, &d).as_bool() }
}

pub fn explain(hwnd: HWND) {
    balloon(hwnd, INFO_TITLE, INFO);
}

/// A notification from the red dot (Windows shows it as a toast on 10/11).
pub fn balloon(hwnd: HWND, title: &str, text: &str) {
    let mut d = data(hwnd);
    d.uFlags = NIF_INFO;
    d.dwInfoFlags = NIIF_INFO;
    copy(&mut d.szInfoTitle, title);
    copy(&mut d.szInfo, text);
    unsafe {
        let _ = Shell_NotifyIconW(NIM_MODIFY, &d);
    }
}

/// The hover text: «on a break since 13:05» while on one.
pub fn set_tip(hwnd: HWND, extra: Option<&str>) {
    let mut d = data(hwnd);
    d.uFlags = NIF_TIP;
    match extra {
        Some(x) => copy(&mut d.szTip, &format!("{TIP}\n{x}")),
        None => copy(&mut d.szTip, TIP),
    }
    unsafe {
        let _ = Shell_NotifyIconW(NIM_MODIFY, &d);
    }
}

/// One line of the menu: `Item(id, text)`, a greyed title, a line, or a sub-menu.
pub enum Entry {
    Item(u32, String),
    Title(String),
    Line,
    Sub(String, Vec<Entry>),
}

fn build(entries: &[Entry]) -> Option<HMENU> {
    unsafe {
        let m = CreatePopupMenu().ok()?;
        for e in entries {
            match e {
                Entry::Item(id, text) => {
                    let _ = AppendMenuW(m, MF_STRING, *id as usize, &HSTRING::from(text.as_str()));
                }
                Entry::Title(text) => {
                    let _ = AppendMenuW(m, MF_STRING | MF_GRAYED, 0, &HSTRING::from(text.as_str()));
                }
                Entry::Line => {
                    let _ = AppendMenuW(m, MF_SEPARATOR, 0, None);
                }
                Entry::Sub(text, items) => {
                    if let Some(sub) = build(items) {
                        let _ = AppendMenuW(m, MF_STRING | MF_POPUP, sub.0 as usize, &HSTRING::from(text.as_str()));
                    }
                }
            }
        }
        Some(m)
    }
}

/// Shows the menu at the mouse (right-to-left) and returns the chosen id, or 0.
pub fn menu(hwnd: HWND, entries: &[Entry]) -> u32 {
    let Some(m) = build(entries) else { return 0 };
    unsafe {
        let mut pt = POINT::default();
        let _ = GetCursorPos(&mut pt);
        // without this the menu does not close when the employee clicks elsewhere (documented Windows quirk)
        let _ = SetForegroundWindow(hwnd);
        let id = TrackPopupMenuEx(
            m,
            (TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON | TPM_BOTTOMALIGN | TPM_LAYOUTRTL).0,
            pt.x,
            pt.y,
            hwnd,
            None,
        );
        let _ = PostMessageW(hwnd, WM_NULL, WPARAM(0), LPARAM(0));
        let _ = DestroyMenu(m); // sub-menus go with it
        id.0 as u32
    }
}

pub fn remove(hwnd: HWND) {
    let d = data(hwnd);
    unsafe {
        let _ = Shell_NotifyIconW(NIM_DELETE, &d);
    }
}
