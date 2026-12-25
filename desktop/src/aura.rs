//! "Living light": the interface is lit by the cover of the song that plays. From a cover this makes
//!  * a small, soft picture of it (`pmimg://localhost/aura/<address>`): blurred here once, so drawing it behind the
//!    window costs nothing and no CSS blur is ever recomputed;
//!  * an accent colour that belongs to the cover and still reads well on a dark or a light background.
//! Everything happens on this computer, from the copy of the cover that is already in the cache.
use once_cell::sync::Lazy;
use parking_lot::Mutex;
use std::collections::HashMap;

/// The accent of a cover for a dark and for a light theme. A black-and-white cover has none (the text colour is used).
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Light { pub on_dark: u32, pub on_light: u32 }

/// Side of the picture the colours are read from, and of the soft picture that is drawn.
const READ: u32 = 48;
const SOFT: u32 = 256;

// ---------- OKLab: lightness and colour as the eye sees them ----------
fn to_linear(c: f32) -> f32 { if c <= 0.04045 { c / 12.92 } else { ((c + 0.055) / 1.055).powf(2.4) } }
fn to_srgb(c: f32) -> f32 { if c <= 0.0031308 { c * 12.92 } else { 1.055 * c.powf(1.0 / 2.4) - 0.055 } }
fn oklab(p: [u8; 3]) -> [f32; 3] {
    let [r, g, b] = p.map(|c| to_linear(c as f32 / 255.0));
    let l = (0.412_221_47 * r + 0.536_332_54 * g + 0.051_445_995 * b).cbrt();
    let m = (0.211_903_5 * r + 0.680_699_5 * g + 0.107_396_96 * b).cbrt();
    let s = (0.088_302_46 * r + 0.281_718_85 * g + 0.629_978_7 * b).cbrt();
    [0.210_454_26 * l + 0.793_617_8 * m - 0.004_072_047 * s, 1.977_998_5 * l - 2.428_592_2 * m + 0.450_593_7 * s, 0.025_904_037 * l + 0.782_771_77 * m - 0.808_675_77 * s]
}
fn linear_rgb([l, a, b]: [f32; 3]) -> [f32; 3] {
    let x = (l + 0.396_337_78 * a + 0.215_803_76 * b).powi(3);
    let y = (l - 0.105_561_346 * a - 0.063_854_17 * b).powi(3);
    let z = (l - 0.089_484_18 * a - 1.291_485_5 * b).powi(3);
    [4.076_741_7 * x - 3.307_711_6 * y + 0.230_969_94 * z, -1.268_438 * x + 2.609_757_4 * y - 0.341_319_38 * z, -0.004_196_086_3 * x - 0.703_418_6 * y + 1.707_614_7 * z]
}
/// The colour of that lightness, strength and hue; the strength gives way where a screen can't show it.
fn screen(l: f32, chroma: f32, hue: f32) -> u32 {
    let mut c = chroma;
    loop {
        let rgb = linear_rgb([l, c * hue.cos(), c * hue.sin()]);
        if c <= 0.002 || rgb.iter().all(|v| (-0.001..=1.001).contains(v)) {
            return rgb.iter().fold(0, |n, v| n << 8 | (to_srgb(v.clamp(0.0, 1.0)) * 255.0).round() as u32);
        }
        c *= 0.94;
    }
}

/// The accent colour: the hue that covers the most of the picture with the most colour.
fn light_of(small: &image::RgbImage) -> Option<Light> {
    const BINS: usize = 36;
    let mut bins = [(0.0f32, 0.0f32, 0.0f32); BINS];
    let mut seen = 0.0;
    for p in small.pixels() {
        let [l, a, b] = oklab(p.0);
        let chroma = a.hypot(b);
        // Near-black and near-white pixels carry no colour the eye would name.
        if !(0.16..0.97).contains(&l) || chroma < 0.035 { continue }
        // Middle tones speak louder than deep shadows; strong colours louder than washed-out ones.
        let w = chroma.powf(1.4) * (1.0 - (l - 0.62).abs()).max(0.1);
        let bin = ((b.atan2(a) / std::f32::consts::TAU).rem_euclid(1.0) * BINS as f32) as usize % BINS;
        bins[bin].0 += w; bins[bin].1 += a * w; bins[bin].2 += b * w;
        seen += 1.0;
    }
    // Only a few coloured pixels: the cover reads as black and white.
    if seen < (small.width() * small.height()) as f32 * 0.035 { return None }
    let around = |i: usize| [BINS - 1, 0, 1].iter().map(|d| bins[(i + d) % BINS]).fold((0.0, 0.0, 0.0), |s, b| (s.0 + b.0, s.1 + b.1, s.2 + b.2));
    let best = (0..BINS).map(around).max_by(|a, b| a.0.total_cmp(&b.0))?;
    if best.0 <= 0.0 { return None }
    let (a, b) = (best.1 / best.0, best.2 / best.0);
    let (chroma, hue) = (a.hypot(b), b.atan2(a));
    Some(Light { on_dark: screen(0.79, (chroma * 1.15).clamp(0.085, 0.165), hue), on_light: screen(0.53, (chroma * 1.2).clamp(0.1, 0.18), hue) })
}

/// The cover as soft light: richer colour, no glare and no black holes, blurred until only its light is left.
fn soften(small: &image::RgbImage) -> image::RgbImage {
    let lit = image::Rgb32FImage::from_fn(small.width(), small.height(), |x, y| {
        let [l, a, b] = oklab(small.get_pixel(x, y).0);
        // Black is lifted to the lightness of the window's own background: darker than that it would be a hole in the light.
        let l = 0.15 + 0.56 * l;
        let k = 1.75_f32.min(0.2 / a.hypot(b).max(0.0001)).max(1.0);
        image::Rgb(linear_rgb([l, a * k, b * k]).map(|v| v.max(0.0)))
    });
    let soft = image::imageops::blur(&lit, READ as f32 / 8.5);
    let big = image::imageops::resize(&soft, SOFT, SOFT, image::imageops::FilterType::CatmullRom);
    // Half a step of noise: without it a dark gradient across a whole window shows bands.
    let mut seed = 0x9e37_79b9_u32;
    image::RgbImage::from_fn(SOFT, SOFT, |x, y| {
        image::Rgb(big.get_pixel(x, y).0.map(|v| {
            seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5;
            (to_srgb(v.clamp(0.0, 1.0)) * 255.0 + (seed & 0xffff) as f32 / 65535.0 * 1.6 - 0.3) as u8
        }))
    })
}

static KNOWN: Lazy<Mutex<HashMap<String, Option<Light>>>> = Lazy::new(Default::default);

async fn small(encoded: &str) -> Option<image::RgbImage> {
    let (bytes, _) = crate::image(&if encoded.starts_with("https") { format!("s120/{encoded}") } else { encoded.to_string() }).await?;
    tokio::task::spawn_blocking(move || Some(image::load_from_memory(&bytes).ok()?.resize_exact(READ, READ, image::imageops::FilterType::Triangle).to_rgb8())).await.ok()?
}

/// The accent of the cover at `url` (None: unknown yet or no colour in it). Worked out once per cover and run.
pub async fn light(url: String) -> Option<Light> {
    if let Some(l) = KNOWN.lock().get(&url) { return *l }
    let pixels = small(&urlencoding::encode(&url)).await?;
    let l = light_of(&pixels);
    KNOWN.lock().insert(url, l);
    l
}

/// The soft picture of a cover, made once and kept in the cache.
pub async fn picture(encoded: &str) -> Option<(Vec<u8>, &'static str)> {
    use sha2::Digest;
    let file = crate::settings::cache_dir().join("img").join(format!("{:x}.aura3", sha2::Sha256::digest(encoded.as_bytes())));
    if let Ok(b) = tokio::fs::read(&file).await { return Some((b, "image/jpeg")) }
    let pixels = small(encoded).await?;
    let made = tokio::task::spawn_blocking(move || {
        let mut out = Vec::new();
        image::codecs::jpeg::JpegEncoder::new_with_quality(&mut out, 93).encode_image(&soften(&pixels)).ok()?;
        Some(out)
    }).await.ok()??;
    let _ = tokio::fs::write(&file, &made).await;
    Some((made, "image/jpeg"))
}

#[cfg(test)]
mod tests {
    use super::*;
    fn lum(c: u32) -> f32 { let f = |s: u32| to_linear((c >> s & 255) as f32 / 255.0); 0.2126 * f(16) + 0.7152 * f(8) + 0.0722 * f(0) }
    fn contrast(a: u32, b: u32) -> f32 { let (x, y) = (lum(a) + 0.05, lum(b) + 0.05); x.max(y) / x.min(y) }

    #[test]
    fn oklab_round_trip() {
        for c in [[0u8, 0, 0], [255, 255, 255], [250, 30, 60], [12, 200, 90], [40, 60, 240]] {
            let back = linear_rgb(oklab(c)).map(|v| (to_srgb(v.clamp(0.0, 1.0)) * 255.0).round() as u8);
            for i in 0..3 { assert!((back[i] as i32 - c[i] as i32).abs() <= 1, "{c:?} → {back:?}") }
        }
    }
    #[test]
    fn accents_read_on_both_themes() {
        for c in [[200u8, 20, 30], [30, 60, 200], [250, 220, 40], [20, 120, 60], [120, 30, 160], [240, 130, 20]] {
            let l = light_of(&image::RgbImage::from_pixel(READ, READ, image::Rgb(c))).expect("a coloured cover");
            assert!(contrast(l.on_dark, 0x0b0b10) > 7.0, "{c:?} on dark {:06x}", l.on_dark);
            assert!(contrast(l.on_light, 0xffffff) > 4.5, "{c:?} on light {:06x}", l.on_light);
        }
    }
    #[test]
    fn grey_covers_have_no_accent() {
        assert_eq!(light_of(&image::RgbImage::from_fn(READ, READ, |x, y| image::Rgb([(x * 5) as u8 ^ (y * 5) as u8; 3]))), None);
    }
    #[test]
    fn soft_light_has_no_glare_or_holes() {
        for v in [0u8, 255] {
            let s = soften(&image::RgbImage::from_pixel(READ, READ, image::Rgb([v; 3])));
            assert_eq!(s.dimensions(), (SOFT, SOFT));
            let p = s.get_pixel(SOFT / 2, SOFT / 2)[0];
            assert!((4..=200).contains(&p), "{v} → {p}");
        }
    }
}
