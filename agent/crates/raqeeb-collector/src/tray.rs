//! The red dot next to the clock: the employee always knows the PC is monitored.
//! Clicking it explains what is collected. There is no "exit" item.

use windows::core::w;
use windows::Win32::Foundation::HWND;
use windows::Win32::Graphics::Gdi::{CreateBitmap, DeleteObject};
use windows::Win32::UI::Shell::{
    Shell_NotifyIconW, NIF_ICON, NIF_INFO, NIF_MESSAGE, NIF_TIP, NIIF_INFO, NIM_ADD, NIM_DELETE, NIM_MODIFY, NOTIFYICONDATAW,
};
use windows::Win32::UI::WindowsAndMessaging::{
    ChangeWindowMessageFilterEx, CreateIconIndirect, RegisterWindowMessageW, HICON, ICONINFO, MSGFLT_ALLOW, WM_APP,
};

pub const WM_TRAY: u32 = WM_APP + 1;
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
    let mut d = data(hwnd);
    d.uFlags = NIF_INFO;
    d.dwInfoFlags = NIIF_INFO;
    copy(&mut d.szInfoTitle, INFO_TITLE);
    copy(&mut d.szInfo, INFO);
    unsafe {
        let _ = Shell_NotifyIconW(NIM_MODIFY, &d);
    }
}

pub fn remove(hwnd: HWND) {
    let d = data(hwnd);
    unsafe {
        let _ = Shell_NotifyIconW(NIM_DELETE, &d);
    }
}
