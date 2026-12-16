//! Screenshot math that does not need Windows: downscale the captured BGRA frame, optional blur, a 64-bit
//! perceptual hash (dHash — the same screen again and again gives the same or a very close hash) and a
//! "black frame" check (a screen captured while locked / a blocked capture comes back black).

/// A frame in RGB (3 bytes per pixel), row by row.
#[derive(Debug, Clone, PartialEq)]
pub struct Rgb {
    pub width: u32,
    pub height: u32,
    pub data: Vec<u8>,
}

/// BGRA (as GDI gives it, `stride` bytes per row) → RGB, scaled down (area average) to at most `max_width` wide.
pub fn downscale_bgra(src: &[u8], width: u32, height: u32, stride: usize, max_width: u32) -> Rgb {
    let (w, h) = (width.max(1), height.max(1));
    let tw = w.min(max_width.max(1));
    let th = ((h as u64 * tw as u64) / w as u64).max(1) as u32;
    let mut out = vec![0u8; (tw * th * 3) as usize];
    for ty in 0..th {
        let y0 = (ty as u64 * h as u64 / th as u64) as u32;
        let y1 = (((ty + 1) as u64 * h as u64 / th as u64) as u32).max(y0 + 1).min(h);
        for tx in 0..tw {
            let x0 = (tx as u64 * w as u64 / tw as u64) as u32;
            let x1 = (((tx + 1) as u64 * w as u64 / tw as u64) as u32).max(x0 + 1).min(w);
            let (mut r, mut g, mut b, mut n) = (0u32, 0u32, 0u32, 0u32);
            for y in y0..y1 {
                let row = y as usize * stride;
                for x in x0..x1 {
                    let i = row + x as usize * 4;
                    if i + 2 < src.len() {
                        b += src[i] as u32;
                        g += src[i + 1] as u32;
                        r += src[i + 2] as u32;
                        n += 1;
                    }
                }
            }
            let o = ((ty * tw + tx) * 3) as usize;
            let n = n.max(1);
            out[o] = (r / n) as u8;
            out[o + 1] = (g / n) as u8;
            out[o + 2] = (b / n) as u8;
        }
    }
    Rgb { width: tw, height: th, data: out }
}

/// Strong blur (policy "screenshot_blur"): shows what kind of screen it is, not what it says.
pub fn blur(img: &Rgb, factor: u32) -> Rgb {
    let f = factor.max(2);
    let small_w = (img.width / f).max(1);
    // RGB → BGRA so we can reuse the area-average downscale
    let mut bgra = Vec::with_capacity((img.width * img.height * 4) as usize);
    for p in img.data.as_chunks::<3>().0.iter() {
        bgra.extend_from_slice(&[p[2], p[1], p[0], 255]);
    }
    let small = downscale_bgra(&bgra, img.width, img.height, img.width as usize * 4, small_w);
    // nearest-neighbour back up to the original size
    let mut out = vec![0u8; img.data.len()];
    for y in 0..img.height {
        let sy = (y as u64 * small.height as u64 / img.height as u64) as u32;
        for x in 0..img.width {
            let sx = (x as u64 * small.width as u64 / img.width as u64) as u32;
            let s = ((sy * small.width + sx) * 3) as usize;
            let o = ((y * img.width + x) * 3) as usize;
            out[o..o + 3].copy_from_slice(&small.data[s..s + 3]);
        }
    }
    Rgb { width: img.width, height: img.height, data: out }
}

fn luma(p: &[u8]) -> u32 {
    (p[0] as u32 * 299 + p[1] as u32 * 587 + p[2] as u32 * 114) / 1000
}

/// dHash: 9×8 grayscale, one bit per "left brighter than right".
pub fn dhash(img: &Rgb) -> u64 {
    let mut bgra = Vec::with_capacity((img.width * img.height * 4) as usize);
    for p in img.data.as_chunks::<3>().0.iter() {
        bgra.extend_from_slice(&[p[2], p[1], p[0], 255]);
    }
    // two steps: area-average to 9 wide keeps the aspect, then sample 8 rows
    let small = downscale_bgra(&bgra, img.width, img.height, img.width as usize * 4, 9);
    let mut hash = 0u64;
    let mut bit = 0;
    for row in 0..8u32 {
        let y = (row * small.height / 8).min(small.height - 1);
        for x in 0..8u32 {
            let a = luma(&small.data[((y * small.width + x) * 3) as usize..]);
            let b = luma(&small.data[((y * small.width + x + 1) * 3) as usize..]);
            if a > b {
                hash |= 1 << bit;
            }
            bit += 1;
        }
    }
    hash
}

pub fn hamming(a: u64, b: u64) -> u32 {
    (a ^ b).count_ones()
}

/// Nearly all pixels dark and flat.
pub fn is_black(img: &Rgb) -> bool {
    let n = (img.data.len() / 3).max(1) as u64;
    let mut sum = 0u64;
    let mut bright = 0u64;
    for p in img.data.as_chunks::<3>().0.iter() {
        let l = luma(p) as u64;
        sum += l;
        if l > 40 {
            bright += 1;
        }
    }
    sum / n < 10 && bright * 1000 / n < 5
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bgra(w: u32, h: u32, f: impl Fn(u32, u32) -> [u8; 3]) -> Vec<u8> {
        let mut v = Vec::new();
        for y in 0..h {
            for x in 0..w {
                let [r, g, b] = f(x, y);
                v.extend_from_slice(&[b, g, r, 255]);
            }
        }
        v
    }

    #[test]
    fn downscale_keeps_aspect_and_colour() {
        let src = bgra(1920, 1080, |_, _| [200, 100, 50]);
        let img = downscale_bgra(&src, 1920, 1080, 1920 * 4, 1280);
        assert_eq!((img.width, img.height), (1280, 720));
        assert_eq!(&img.data[0..3], &[200, 100, 50]);
        let same = downscale_bgra(&src, 1920, 1080, 1920 * 4, 4000);
        assert_eq!(same.width, 1920);
    }

    #[test]
    fn black_and_not_black() {
        let black = downscale_bgra(&bgra(64, 64, |_, _| [0, 0, 0]), 64, 64, 256, 64);
        assert!(is_black(&black));
        let text = downscale_bgra(&bgra(64, 64, |x, _| if x % 8 == 0 { [255, 255, 255] } else { [0, 0, 0] }), 64, 64, 256, 64);
        assert!(!is_black(&text));
    }

    #[test]
    fn dhash_same_and_different() {
        let a = downscale_bgra(&bgra(320, 200, |x, y| [(x % 256) as u8, (y % 256) as u8, 0]), 320, 200, 1280, 320);
        let a2 = downscale_bgra(&bgra(320, 200, |x, y| [((x + 1) % 256) as u8, (y % 256) as u8, 0]), 320, 200, 1280, 320);
        let b = downscale_bgra(&bgra(320, 200, |x, y| [(255 - x % 256) as u8, ((x * y) % 256) as u8, 9]), 320, 200, 1280, 320);
        assert!(hamming(dhash(&a), dhash(&a2)) <= 4);
        assert!(hamming(dhash(&a), dhash(&b)) > 10);
    }

    #[test]
    fn blur_keeps_size() {
        let img = downscale_bgra(&bgra(100, 50, |x, _| [x as u8, 0, 0]), 100, 50, 400, 100);
        let b = blur(&img, 16);
        assert_eq!((b.width, b.height, b.data.len()), (100, 50, img.data.len()));
        assert_ne!(b.data, img.data);
    }
}
