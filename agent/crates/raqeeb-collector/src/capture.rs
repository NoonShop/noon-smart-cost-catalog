//! Screenshot of the whole virtual screen (all monitors) with GDI, then downscale → (blur) → WebP.
//! GDI BitBlt is the lightest way that works on every Windows 10/11 PC, old graphics drivers included.

use raqeeb_core::imaging::{blur, dhash, downscale_bgra, is_black, Rgb};
use raqeeb_core::policy::Settings;
use windows::Win32::Graphics::Gdi::{
    BitBlt, CreateCompatibleDC, CreateDIBSection, DeleteDC, DeleteObject, GetDC, ReleaseDC, SelectObject, BITMAPINFO, BITMAPINFOHEADER,
    BI_RGB, CAPTUREBLT, DIB_RGB_COLORS, SRCCOPY,
};
use windows::Win32::UI::WindowsAndMessaging::{
    GetSystemMetrics, SM_CMONITORS, SM_CXVIRTUALSCREEN, SM_CYVIRTUALSCREEN, SM_XVIRTUALSCREEN, SM_YVIRTUALSCREEN,
};

pub struct Shot {
    pub webp: Vec<u8>,
    pub width: u32,
    pub height: u32,
    pub phash: u64,
    pub is_black: bool,
    pub monitors: i32,
}

fn grab() -> Option<(Vec<u8>, u32, u32)> {
    unsafe {
        let (x, y) = (GetSystemMetrics(SM_XVIRTUALSCREEN), GetSystemMetrics(SM_YVIRTUALSCREEN));
        let (w, h) = (GetSystemMetrics(SM_CXVIRTUALSCREEN), GetSystemMetrics(SM_CYVIRTUALSCREEN));
        if w <= 0 || h <= 0 || w > 16_384 || h > 16_384 {
            return None;
        }
        let screen = GetDC(None);
        if screen.0.is_null() {
            return None;
        }
        let mem = CreateCompatibleDC(screen);
        let bmi = BITMAPINFO {
            bmiHeader: BITMAPINFOHEADER {
                biSize: std::mem::size_of::<BITMAPINFOHEADER>() as u32,
                biWidth: w,
                biHeight: -h, // top-down rows
                biPlanes: 1,
                biBitCount: 32,
                biCompression: BI_RGB.0,
                ..Default::default()
            },
            ..Default::default()
        };
        let mut bits: *mut core::ffi::c_void = std::ptr::null_mut();
        let result = match CreateDIBSection(screen, &bmi, DIB_RGB_COLORS, &mut bits, None, 0) {
            Ok(bmp) => {
                let old = SelectObject(mem, bmp);
                let ok = BitBlt(mem, 0, 0, w, h, screen, x, y, SRCCOPY | CAPTUREBLT).is_ok();
                let out = (ok && !bits.is_null()).then(|| std::slice::from_raw_parts(bits as *const u8, (w * h * 4) as usize).to_vec());
                SelectObject(mem, old);
                let _ = DeleteObject(bmp);
                out
            }
            Err(_) => None,
        };
        let _ = DeleteDC(mem);
        ReleaseDC(None, screen);
        result.map(|b| (b, w as u32, h as u32))
    }
}

pub fn take(settings: &Settings) -> Option<Shot> {
    let (bgra, w, h) = grab()?;
    let mut img: Rgb = downscale_bgra(&bgra, w, h, w as usize * 4, settings.screenshot_max_width);
    drop(bgra);
    let phash = dhash(&img);
    let black = is_black(&img);
    if settings.screenshot_blur {
        img = blur(&img, 12);
    }
    let webp = webp::Encoder::from_rgb(&img.data, img.width, img.height).encode(settings.screenshot_quality as f32).to_vec();
    Some(Shot { webp, width: img.width, height: img.height, phash, is_black: black, monitors: unsafe { GetSystemMetrics(SM_CMONITORS) } })
}
