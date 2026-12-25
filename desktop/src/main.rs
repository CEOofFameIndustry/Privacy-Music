#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]
mod audio;
mod aura;
mod covers;
mod instance;
mod update;
mod backup;
mod importer;
mod ui;
mod db;
mod firewall;
mod i18n;
mod link;
mod links;
mod lyrics;
mod model;
mod playback;
mod settings;
mod sys;
mod outputs;
mod yt;
mod align;
mod whisper;
mod share;
mod diag;

/// Render node and kernel driver of the GPU that drives a connected display (e.g. "/dev/dri/renderD129", "i915").
#[cfg(target_os = "linux")]
fn display_gpu() -> Option<(String, String)> {
    let mut found = None;
    for e in std::fs::read_dir("/sys/class/drm").ok()?.flatten() {
        let name = e.file_name().to_string_lossy().into_owned();
        let Some((card, _)) = name.split_once('-') else { continue };
        if std::fs::read_to_string(e.path().join("status")).map_or(true, |s| s.trim() != "connected") { continue }
        let dev = std::path::Path::new("/sys/class/drm").join(card).join("device");
        let driver = std::fs::read_link(dev.join("driver")).ok()?.file_name()?.to_string_lossy().into_owned();
        let node = std::fs::read_dir(dev.join("drm")).ok()?.flatten()
            .map(|d| d.file_name().to_string_lossy().into_owned()).find(|n| n.starts_with("renderD"))?;
        // Prefer the built-in screen (eDP / LVDS / DSI): that is where the window usually is.
        let internal = ["eDP", "LVDS", "DSI"].iter().any(|k| name.contains(k));
        let item = (format!("/dev/dri/{node}"), driver);
        if internal { return Some(item) }
        found.get_or_insert(item);
    }
    found
}

fn main() -> anyhow::Result<()> {
    // Hybrid laptops (Intel + NVIDIA): WebKit otherwise may render on the first GPU it finds, often the NVIDIA
    // one, and copy every frame across to the GPU that drives the screen: janky animations and scrolling.
    // Pin it to the GPU of the connected display. Must happen before any thread starts.
    #[cfg(target_os = "linux")]
    {
        let screen_gpu = display_gpu();
        if let Some((node, _)) = &screen_gpu {
            if std::env::var_os("WEBKIT_WEB_RENDER_DEVICE_FILE").is_none() { std::env::set_var("WEBKIT_WEB_RENDER_DEVICE_FILE", node) }
        }
        // The DMABUF renderer is slow / glitchy only when NVIDIA itself drives the screen.
        if std::env::var_os("WEBKIT_DISABLE_DMABUF_RENDERER").is_none() {
            let off = match settings::get().gpu.as_str() {
                "on" => false,
                "off" => true,
                _ => match &screen_gpu { Some((_, driver)) => driver == "nvidia", None => std::path::Path::new("/proc/driver/nvidia").exists() },
            };
            if off { std::env::set_var("WEBKIT_DISABLE_DMABUF_RENDERER", "1"); }
        }
        // "Off" also keeps the old, most compatible path: the window goes through XWayland.
        // Otherwise the window is a native Wayland one, drawn by the GPU with no extra copy per frame.
        if settings::get().gpu == "off" && std::env::var_os("GDK_BACKEND").is_none() { std::env::set_var("GDK_BACKEND", "x11") }
    }
    diag::init();
    // Size notes of yt-dlp downloads that were stopped half-way (they used to pile up in the cache).
    if let Ok(rd) = std::fs::read_dir(settings::cache_dir()) {
        for e in rd.flatten() { if e.path().extension().is_some_and(|x| x == "size") { let _ = std::fs::remove_file(e.path()); } }
    }
    let rt = tokio::runtime::Builder::new_multi_thread().enable_all().build()?;
    i18n::set_language(&settings::get().ui_language);
    rt.block_on(firewall::start())?;
    yt::init()?;
    let args: Vec<String> = std::env::args().collect();
    // Testing: restore a phone backup without the UI (`--restore <file> <key>`).
    if args.get(1).map(String::as_str) == Some("--restore") {
        let bytes = std::fs::read(args.get(2).ok_or_else(|| anyhow::anyhow!("file"))?)?;
        let payload = backup::open(&bytes, args.get(3).map(String::as_str).unwrap_or(""))?;
        println!("{:?}", backup::restore(&payload)?);
        return Ok(());
    }
    if args.get(1).map(String::as_str) == Some("--selftest") {
        let q = args.get(2).cloned().unwrap_or_else(|| "Queen Bohemian Rhapsody".into());
        return rt.block_on(async move {
            let songs = yt::search_songs(&q).await?;
            let s = songs.first().ok_or_else(|| anyhow::anyhow!("no results"))?;
            println!("song: {} — {} ({:?}s)", s.title, s.artist_text(), s.duration);
            for l in lyrics::all(s).await? {
                println!("lyrics: {} ({} chars, {} timed lines, {} timed word by word)", l.source, l.text.len(),
                    l.synced.as_ref().map_or(0, |s| s.len()), l.synced.as_ref().map_or(0, |s| s.iter().filter(|x| !x.marks.is_empty()).count()));
            }
            let src = audio::Source::YtDlp { video_id: s.id.clone(), economy: false, cache_to: None };
            let t0 = std::time::Instant::now();
            let secs = tokio::task::spawn_blocking(move || audio::decode_test(src, 10_000.0)).await??;
            println!("decoded {secs:.1}s in {:.1}s OK", t0.elapsed().as_secs_f64());
            println!("firewall: allowed tunnels {}, blocked {:?}", firewall::ALLOWED.load(std::sync::atomic::Ordering::Relaxed), *firewall::BLOCKED.lock());
            Ok(())
        });
    }
    // ---- the window ----
    // Already running (e.g. started again from the app menu)? Bring that window forward instead of a second copy.
    // Opened with a shared playlist's address (the playlist page's "Open in Privacy Music").
    let link = args.iter().skip(1).find(|a| a.starts_with("privacymusic:")).cloned();
    if instance::forward_to_running(link.as_deref()) { return Ok(()) }
    if let Some(l) = link { instance::set_link(l) }
    instance::listen();
    playback::init(rt.handle().clone());
    link::init(rt.handle().clone());
    ui::set_runtime(rt.handle().clone());
    let handle = rt.handle().clone();
    // Keep the background runtime alive on its own thread while the UI runs.
    std::thread::spawn(move || rt.block_on(std::future::pending::<()>()));
    use dioxus::desktop::{Config, WindowBuilder, LogicalSize};
    // The web view may load nothing from the network: images come only through our own protocol, and the
    // only connection allowed is to the local UI engine.
    let fonts = {
        use base64::Engine;
        let face = |name: &str, weight: &str, file: &[u8]| format!("@font-face{{font-family:'{name}';font-weight:{weight};font-display:block;src:url(data:font/woff2;base64,{}) format('woff2')}}", base64::engine::general_purpose::STANDARD.encode(file));
        face("PM Text", "400 750", include_bytes!("../assets/fonts/inter.woff2")) + &face("PM Display", "500", include_bytes!("../assets/fonts/geologica-medium.woff2")) + &face("PM Display", "700", include_bytes!("../assets/fonts/geologica-bold.woff2"))
    };
    let head = format!(r#"<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'self' 'unsafe-inline' 'unsafe-eval' dioxus:; style-src 'self' 'unsafe-inline' dioxus:; img-src http://pmimg.localhost pmimg: data: dioxus:; font-src data: dioxus:; connect-src 'self' dioxus: ipc: http://ipc.localhost ws://127.0.0.1:*; media-src 'none'; frame-src 'none'"><style>{fonts}</style><script>{}</script><script>{}</script><script>{}</script><script>{}</script><script>{}</script>"#, ui::player::LYRICS_JS, include_str!("../assets/ui.js"), include_str!("../assets/motion.js"), include_str!("../assets/drag.js"), include_str!("../assets/glass.js"));
    let cfg = Config::new()
        // Started at login (`--tray`): only the tray icon; the window opens from it.
        .with_window(WindowBuilder::new().with_visible(!std::env::args().any(|a| a == "--tray")).with_title("Privacy Music").with_decorations(!tiling_wm()).with_inner_size(test_size().unwrap_or(LogicalSize::new(1280.0, 820.0))).with_min_inner_size(LogicalSize::new(420.0, 360.0)))
        .with_background_color((11, 11, 16, 255))
        .with_icon(dioxus::desktop::icon_from_memory(include_bytes!("../assets/icon-256.png")).expect("icon"))
        .with_close_behaviour(if settings::get().close_to_tray { dioxus::desktop::WindowCloseBehaviour::WindowHides } else { dioxus::desktop::WindowCloseBehaviour::WindowCloses })
        // Dioxus would otherwise force XWayland + the CPU (shared-memory) renderer on every Wayland session, which
        // copies the whole window each frame: the cause of choppy animations, worst at full screen. main() decides instead.
        .with_disable_dma_buf_on_wayland(false)
        // wry's own file-drop handler swallows drag events inside the window, which breaks drag-to-reorder
        // (home blocks, queue, playlists). Nothing here accepts dropped files, so let the page handle drags.
        .with_disable_drag_drop_handler(true)
        .with_disable_context_menu(true);
    // macOS keeps its standard menu bar: ⌘Q, ⌘H and the Edit menu (⌘C / ⌘V in text fields) work through it.
    #[cfg(not(target_os = "macos"))]
    let cfg = cfg.with_menu(None);
    let cfg = cfg
        .with_custom_head(head)
        .with_navigation_handler(|url: &str| url.starts_with("dioxus://") || url.starts_with("http://dioxus.") || url.starts_with("about:"))
        .with_asynchronous_custom_protocol("pmimg", move |_id, req, responder| {
            let path = req.uri().path().trim_start_matches('/').to_string();
            handle.spawn(async move {
                let resp = match image(&path).await {
                    Some((bytes, ct)) => dioxus::desktop::wry::http::Response::builder().header("Content-Type", ct).header("Cache-Control", "max-age=31536000").body(bytes),
                    None => dioxus::desktop::wry::http::Response::builder().status(404).body(Vec::new()),
                };
                if let Ok(r) = resp { responder.respond(r) }
            });
        });
    dioxus::LaunchBuilder::desktop().with_cfg(cfg).launch(ui::App);
    Ok(())
}

/// Tiling compositors (Hyprland, sway, niri…) draw their own borders; a GTK title bar on top is just noise there.
fn tiling_wm() -> bool {
    if std::env::var("PM_DECORATIONS").as_deref() == Ok("1") { return false }
    let d = std::env::var("XDG_CURRENT_DESKTOP").unwrap_or_default().to_lowercase();
    std::env::var_os("HYPRLAND_INSTANCE_SIGNATURE").is_some() || std::env::var_os("SWAYSOCK").is_some() || std::env::var_os("NIRI_SOCKET").is_some()
        || ["hyprland", "sway", "niri", "river", "i3", "bspwm", "dwl", "qtile", "awesome"].iter().any(|w| d.contains(w))
}

/// Artwork through the firewall, cached on disk (so a cover is fetched from Google only once).
pub(crate) async fn image(encoded: &str) -> Option<(Vec<u8>, &'static str)> {
    use sha2::Digest;
    // The app's mark at the top of the side panel.
    // The user's own background picture (local file, never fetched).
    if encoded.starts_with("__bg") {
        // "__bg<version>b<blur px>": the blurred copy is made once here and cached (a CSS blur filter would be
        // redrawn by WebKit and darkens the picture's edges).
        let blur: u32 = encoded.rsplit_once('b').and_then(|(_, b)| b.parse().ok()).unwrap_or(0);
        if blur > 0 {
            let out = settings::cache_dir().join(format!("{encoded}.jpg"));
            if let Ok(b) = tokio::fs::read(&out).await { return Some((b, "image/jpeg")) }
            let src = settings::background_file();
            let made = tokio::task::spawn_blocking(move || -> Option<Vec<u8>> {
                // The file has no extension: detect the format from its bytes.
                let img = image::ImageReader::open(&src).ok()?.with_guessed_format().ok()?.decode().ok()?;
                // Small copy (the view scales it up smoothly), then a Gaussian blur in proportion.
                let small = img.resize(720, 720, image::imageops::FilterType::Triangle).to_rgb8();
                let sigma = blur as f32 * small.width() as f32 / 1600.0;
                let blurred = image::imageops::blur(&small, sigma.max(0.5));
                let mut bytes = Vec::new();
                image::codecs::jpeg::JpegEncoder::new_with_quality(&mut bytes, 90).encode_image(&blurred).ok()?;
                Some(bytes)
            }).await.ok().flatten()?;
            let _ = tokio::fs::write(&out, &made).await;
            return Some((made, "image/jpeg"));
        }
        let b = tokio::fs::read(settings::background_file()).await.ok()?;
        let ct = if b.starts_with(&[0x89, b'P']) { "image/png" } else if b.starts_with(b"RIFF") { "image/webp" } else { "image/jpeg" };
        return Some((b, ct));
    }
    // "aura/<address>": the cover's soft light, drawn behind the interface.
    if let Some(rest) = encoded.strip_prefix("aura/") { return Box::pin(aura::picture(rest)).await }
    // "s<px>/<address>": the same cover as a small copy.
    if let Some((px, rest)) = encoded.strip_prefix('s').and_then(|r| r.split_once('/')) { return small_image(px.parse().ok()?, rest).await }
    let url = urlencoding::decode(encoded).ok()?.into_owned();
    // A playlist cover the user picked (local file, never fetched): "local:cover-<id>-<version>".
    if let Some(rest) = url.strip_prefix("local:cover-") {
        let id: i64 = rest.split('-').next()?.parse().ok()?;
        let b = tokio::fs::read(db::cover_file(id)).await.ok()?;
        let ct = if b.starts_with(&[0x89, b'P']) { "image/png" } else if b.starts_with(b"RIFF") { "image/webp" } else { "image/jpeg" };
        return Some((b, ct));
    }
    if !url.starts_with("https://") { return None }
    let dir = settings::cache_dir().join("img");
    let file = dir.join(format!("{:x}", sha2::Sha256::digest(url.as_bytes())));
    let ct = |b: &[u8]| if b.starts_with(&[0x89, b'P']) { "image/png" } else if b.starts_with(b"RIFF") { "image/webp" } else { "image/jpeg" };
    if let Ok(b) = tokio::fs::read(&file).await { let c = ct(&b); return Some((b, c)) }
    let b = firewall::HTTP.get(&url).send().await.ok()?.error_for_status().ok()?.bytes().await.ok()?.to_vec();
    let _ = tokio::fs::create_dir_all(&dir).await;
    let _ = tokio::fs::write(&file, &b).await;
    let c = ct(&b);
    Some((b, c))
}

/// A cover `px` wide for a thumbnail. Made here once from the full one if that is already on disk (nothing is asked
/// from the network), otherwise the image server is asked for that size; both ways it is kept on disk.
async fn small_image(px: u32, encoded: &str) -> Option<(Vec<u8>, &'static str)> {
    use sha2::Digest;
    let px = px.clamp(32, 800);
    let url = urlencoding::decode(encoded).ok()?.into_owned();
    let small = yt::resize(&url, px);
    // An address without a size in it (video frames are small already).
    if small == url { return Box::pin(image(encoded)).await }
    let file = |u: &str| settings::cache_dir().join("img").join(format!("{:x}", sha2::Sha256::digest(u.as_bytes())));
    let out = file(&small);
    if !out.exists() {
        if let Ok(full) = tokio::fs::read(file(&url)).await {
            if let Some(made) = tokio::task::spawn_blocking(move || shrink(&full, px)).await.ok().flatten() {
                let _ = tokio::fs::write(&out, &made).await;
                return Some((made, "image/jpeg"));
            }
        }
    }
    Box::pin(image(&urlencoding::encode(&small))).await
}
fn shrink(bytes: &[u8], px: u32) -> Option<Vec<u8>> {
    let img = image::load_from_memory(bytes).ok()?;
    if img.width() <= px { return None }
    let mut out = Vec::new();
    image::codecs::jpeg::JpegEncoder::new_with_quality(&mut out, 88).encode_image(&img.thumbnail(px, px).to_rgb8()).ok()?;
    Some(out)
}

/// PM_SIZE=WxH opens the window at that size (tests of narrow windows on a virtual display).
fn test_size() -> Option<dioxus::desktop::LogicalSize<f64>> {
    let v = std::env::var("PM_SIZE").ok()?;
    let (w, h) = v.split_once('x')?;
    Some(dioxus::desktop::LogicalSize::new(w.parse().ok()?, h.parse().ok()?))
}

#[cfg(test)]
mod tests {
    #[test]
    fn shrinks_covers() {
        let mut png = std::io::Cursor::new(Vec::new());
        image::RgbImage::from_pixel(544, 544, image::Rgb([200, 30, 60])).write_to(&mut png, image::ImageFormat::Png).unwrap();
        let small = image::load_from_memory(&super::shrink(png.get_ref(), 120).unwrap()).unwrap().to_rgb8();
        assert_eq!(small.dimensions(), (120, 120));
        assert!(small.get_pixel(60, 60)[0] > 180);
        assert!(super::shrink(png.get_ref(), 544).is_none(), "never made bigger");
        assert!(super::shrink(b"not a picture", 120).is_none());
    }
}
