//! Desktop UI (Dioxus). "Living light": the window is lit by the cover of the song that plays; the panels and the player
//! dock are glass on top of it. Styles: assets/style.css; movement that CSS alone can't do: assets/motion.js.
pub mod components;
pub mod dl;
pub mod icon_map;
pub mod pages;
pub mod player;
pub mod settings_ui;
pub mod stats;
#[cfg(target_os = "linux")]
mod smooth;
pub mod wrapped;

use crate::model::{Item, Song};
use crate::playback;
use crate::tr;
use dioxus::prelude::*;
use once_cell::sync::OnceCell;

// ---------- background runtime bridge ----------
static RT: OnceCell<tokio::runtime::Handle> = OnceCell::new();
pub fn set_runtime(h: tokio::runtime::Handle) { let _ = RT.set(h); }
/// Runs a future on the app's background runtime (network, files) and awaits it from the UI.
pub async fn bg<T: Send + 'static>(f: impl std::future::Future<Output = T> + Send + 'static) -> T {
    match RT.get().expect("runtime").spawn(f).await {
        Ok(v) => v,
        // Something panicked in the background: that one view keeps waiting, the window stays open.
        Err(e) => { eprintln!("background task failed: {e}"); std::future::pending().await }
    }
}
/// Starts work on the background runtime that outlives the component that started it (e.g. a closing menu).
pub fn spawn_bg(f: impl std::future::Future<Output = ()> + Send + 'static) { if let Some(rt) = RT.get() { rt.spawn(f); } }
pub async fn sleep_ms(ms: u64) { bg(tokio::time::sleep(std::time::Duration::from_millis(ms))).await }

/// Artwork goes through our own `pmimg:` protocol, i.e. through the firewall and the local image cache.
#[cfg(windows)]
const IMAGE_ORIGIN: &str = "http://pmimg.localhost";
#[cfg(not(windows))]
const IMAGE_ORIGIN: &str = "pmimg://localhost";
pub fn img(url: Option<&str>) -> String {
    match url { Some(u) if !u.is_empty() => format!("{IMAGE_ORIGIN}/{}", urlencoding::encode(u)), _ => String::new() }
}

/// The same artwork as a small copy, `px` wide, for thumbnails: a list row would otherwise load and unpack a cover
/// ten times its size.
pub fn img_small(url: Option<&str>, px: u32) -> String {
    match url { Some(u) if u.starts_with("https://") => format!("{IMAGE_ORIGIN}/s{px}/{}", urlencoding::encode(u)), _ => img(url) }
}

/// The soft light of a cover, as a CSS background ("" = no cover).
pub fn light_of(url: Option<&str>) -> String {
    match url { Some(u) if !u.is_empty() => format!("background-image:url('{IMAGE_ORIGIN}/aura/{}')", urlencoding::encode(u)), _ => String::new() }
}

// ---------- navigation ----------
#[derive(Clone, Debug, PartialEq)]
pub enum Route {
    Home, Search, Results(String), Library, Album(String), Playlist(String), Artist(String), Local(i64),
    Liked, Downloads, History, Settings, Privacy, Stats, Import, Appearance, Support,
    /// A library section: "playlists", "albums", "artists".
    LibSection(String),
    /// Move data from the phone (its encrypted backup).
    Transfer,
    /// A genre or mood (id, name) from the Search page.
    Genre(String, String),
}

pub static STACK: GlobalSignal<Vec<Route>> = Signal::global(|| vec![start_route()]);

/// PM_START=<route> opens a page at launch (used for testing / screenshots).
fn start_route() -> Route {
    let v = std::env::var("PM_START").unwrap_or_default();
    let (k, arg) = v.split_once(':').unwrap_or((v.as_str(), ""));
    match k {
        "search" => Route::Search, "results" => Route::Results(arg.into()), "library" => Route::Library, "settings" => Route::Settings,
        "album" => Route::Album(arg.into()), "playlist" => Route::Playlist(arg.into()), "local" => Route::Local(arg.parse().unwrap_or(1)), "liked" => Route::Liked, "artist" => Route::Artist(arg.into()),
        "privacy" => Route::Privacy, "support" => Route::Support, "import" => Route::Import, "transfer" => Route::Transfer, "albums" => Route::LibSection("albums".into()), "appearance" => Route::Appearance, "stats" => Route::Stats,
        _ => Route::Home,
    }
}
/// Where the current queue was started (title → page), remembered when a queue starts on a page.
pub static QUEUE_FROM: GlobalSignal<Option<(String, Route)>> = Signal::global(|| None);
pub fn queue_source(title: &str) -> Option<Route> {
    QUEUE_FROM.read().as_ref().filter(|(t, _)| t == title).map(|(_, r)| r.clone())
}
pub fn route() -> Route { STACK.read().last().cloned().unwrap_or(Route::Home) }
/// Pages left with "back", for "forward" (mouse side buttons, Alt+→).
static FORWARD: GlobalSignal<Vec<Route>> = Signal::global(Vec::new);
/// Which way the last page change went ("fwd", "back", "tab"): the new page comes from that side.
pub static DIR: GlobalSignal<&'static str> = Signal::global(|| "tab");
fn dir(d: &'static str) { if *DIR.peek() != d { *DIR.write() = d } }
/// What is already known about the page being opened (from the card or row that was clicked), so its cover and name are
/// there at once while the rest loads: (page, title, line under it, cover).
#[derive(Clone, Debug, PartialEq)]
pub struct Preview { pub to: Route, pub title: String, pub sub: String, pub thumb: Option<String> }
pub static PREVIEW: GlobalSignal<Option<Preview>> = Signal::global(|| None);
pub fn preview(item: &Item) {
    let to = match item { Item::Album { id, .. } => Route::Album(id.clone()), Item::Playlist { id, .. } => Route::Playlist(id.clone()), Item::Artist { id, .. } => Route::Artist(id.clone()), _ => return };
    *PREVIEW.write() = Some(Preview { to, title: item.title().to_string(), sub: item.subtitle(), thumb: item.thumbnail().map(String::from) });
}
pub fn previewed(to: &Route) -> Option<Preview> { PREVIEW.peek().clone().filter(|p| p.to == *to) }
/// Any navigation shows the page: the player page steps back first (Home, a link in the player, Settings…).
fn close_player() { if *FULL.peek() { *FULL.write() = false } }
pub fn go(r: Route) { close_player(); if route() != r { dir("fwd"); STACK.write().push(r); FORWARD.write().clear() } }
/// Back: with the player page open it only closes it (like Esc); otherwise the previous page.
pub fn back() {
    if *FULL.peek() { *FULL.write() = false; return }
    if STACK.peek().len() < 2 { return }
    dir("back");
    if let Some(r) = STACK.write().pop() { FORWARD.write().push(r) }
}
pub fn has_forward() -> bool { !FORWARD.read().is_empty() }
pub fn forward() { close_player(); let r = FORWARD.write().pop(); if let Some(r) = r { dir("fwd"); STACK.write().push(r) } }
/// Top-level tab: resets the stack.
pub fn tab(r: Route) {
    close_player();
    if *STACK.peek() != [r.clone()] { dir("tab"); *STACK.write() = vec![r.clone()] }
    if !FORWARD.peek().is_empty() { FORWARD.write().clear() }
    if r == Route::Search { *FOCUS_SEARCH.write() = true }
}
/// Interface scale steps for Ctrl + / Ctrl − / Ctrl 0.
fn zoom_step(dir: i32) {
    const STEPS: [u32; 9] = [75, 80, 90, 100, 110, 125, 150, 175, 200];
    let cur = SETTINGS.peek().ui_scale;
    let i = STEPS.iter().position(|v| *v >= cur).unwrap_or(3) as i32;
    let v = if dir == 0 { 100 } else { STEPS[(i + dir).clamp(0, STEPS.len() as i32 - 1) as usize] };
    set(move |s| s.ui_scale = v);
    toast(tr!("Масштаб інтерфейсу: {0}%", v));
}

// ---------- global UI state ----------
pub static PSTATE: GlobalSignal<playback::State> = Signal::global(playback::State::default);
pub static POS: GlobalSignal<u64> = Signal::global(|| 0);
pub static BUFFERING: GlobalSignal<bool> = Signal::global(|| false);
pub static LIBV: GlobalSignal<u64> = Signal::global(|| 0);
/// Listening history alone (it changes with every song played): only the pages that show it read this.
pub static HISTV: GlobalSignal<u64> = Signal::global(|| 0);
/// The id of the song in the player. Rows compare with this, so a pause or a queue edit redraws none of them.
pub static CURRENT: GlobalMemo<String> = Signal::global_memo(|| PSTATE.read().current().map(|s| s.id.clone()).unwrap_or_default());
/// Music is playing here (the app is redrawn when this changes, not with every step of the player).
pub static PLAYING: GlobalMemo<bool> = Signal::global_memo(|| PSTATE.read().playing);
/// The cover of the song in the player ("" = none) and its colours.
pub static COVER: GlobalMemo<String> = Signal::global_memo(|| PSTATE.read().current().and_then(|s| s.thumbnail.clone()).unwrap_or_default());
pub static LIGHT: GlobalSignal<Option<crate::aura::Light>> = Signal::global(|| None);
pub static SETTINGS: GlobalSignal<crate::settings::Settings> = Signal::global(crate::settings::get);
pub static MENU: GlobalSignal<Option<MenuReq>> = Signal::global(|| None);
pub static TOAST: GlobalSignal<Option<String>> = Signal::global(|| None);
pub static PANEL: GlobalSignal<Option<player::Tab>> = Signal::global(|| None);
/// Full-screen player.
pub static FULL: GlobalSignal<bool> = Signal::global(|| false);
pub static ADD_TO: GlobalSignal<Option<Vec<Song>>> = Signal::global(|| None);
pub static FOCUS_SEARCH: GlobalSignal<bool> = Signal::global(|| false);
pub static QUERY: GlobalSignal<String> = Signal::global(String::new);
/// Devices nearby (link.rs) as the UI sees them.
pub static LINK: GlobalSignal<crate::link::View> = Signal::global(crate::link::View::default);
/// The devices pop-up above the player bar.
pub static DEVICES: GlobalSignal<bool> = Signal::global(|| false);
/// The equalizer pop-up above the player bar.
pub static EQ_OPEN: GlobalSignal<bool> = Signal::global(|| false);
/// Settings section to open (e.g. "devices" from the devices pop-up).
pub static SETTINGS_SECTION: GlobalSignal<Option<&'static str>> = Signal::global(|| None);
/// A newer release on GitHub (update notice in the sidebar).
pub static UPDATE: GlobalSignal<Option<crate::update::Release>> = Signal::global(|| None);
/// Cover lookup for imported files: (done, total).
pub static COVERS: GlobalSignal<Option<(usize, usize)>> = Signal::global(|| None);
/// A song that could not be played (shown above the player bar with the reason and "Try again").
pub static FAILED: GlobalSignal<Option<playback::Failed>> = Signal::global(|| None);

/// Messages from background tasks (e.g. "continued from the phone"), shown as toasts by the UI.
static BG_TOASTS: once_cell::sync::Lazy<tokio::sync::watch::Sender<(u64, String)>> = once_cell::sync::Lazy::new(|| tokio::sync::watch::channel((0, String::new())).0);
pub fn toast_from_bg(msg: String) { BG_TOASTS.send_modify(|t| { t.0 += 1; t.1 = msg }) }

#[derive(Clone, Debug, PartialEq)]
pub struct MenuReq { pub item: Item, pub queue_index: Option<usize>, pub local_playlist: Option<(i64, usize)>, pub x: f64, pub y: f64 }

pub fn set(f: impl FnOnce(&mut crate::settings::Settings)) {
    crate::settings::update(f);
    *SETTINGS.write() = crate::settings::get();
}

pub fn toast(msg: impl Into<String>) {
    let m = msg.into();
    *TOAST.write() = Some(m.clone());
    // Not tied to the component that showed it (a closed dialog would cancel the timer and the toast would stay).
    dioxus::dioxus_core::spawn_forever(async move { sleep_ms(2600).await; if TOAST.read().as_deref() == Some(m.as_str()) { *TOAST.write() = None } });
}

/// What tapping an item does.
pub fn open(item: &Item, context: Option<(Vec<Song>, Option<String>)>) {
    match item {
        Item::Song(s) => match context {
            Some((songs, title)) => { let i = songs.iter().position(|x| x.id == s.id).unwrap_or(0); playback::play_queue(songs, i, title, false) }
            None => playback::play_song(s.clone()),
        },
        Item::Album { id, .. } => { preview(item); go(Route::Album(id.clone())) }
        Item::Playlist { id, .. } => { preview(item); go(Route::Playlist(id.clone())) }
        Item::Artist { id, .. } => { preview(item); go(Route::Artist(id.clone())) }
        Item::Local { id, .. } => go(Route::Local(*id)),
    }
    if !matches!(item, Item::Song(_)) { *FULL.write() = false }
}

const CSS: &str = include_str!("../../assets/style.css");
/// How long movements take against the numbers in the style sheet and the scripts (Settings → General): 0 = nothing moves.
fn pace_of(speed: u32) -> f64 { if speed == 0 { 0.0 } else { (68.0 / speed.clamp(25, 400) as f64 * 1000.0).round() / 1000.0 } }
/// So long does something of `ms` take at the chosen speed.
pub fn paced_ms(ms: u64) -> u64 { (ms as f64 * pace_of(SETTINGS.peek().anim_speed)).round() as u64 }
/// The style sheet with every movement lasting `k` times as long. What goes round for ever (waiting, playing) keeps its time.
fn paced(css: &str, k: f64) -> String {
    static RULE: once_cell::sync::Lazy<regex::Regex> = once_cell::sync::Lazy::new(|| regex::Regex::new(r"\b(?:transition|animation)(?:-duration|-delay)?\s*:[^;}]*").unwrap());
    static TIME: once_cell::sync::Lazy<regex::Regex> = once_cell::sync::Lazy::new(|| regex::Regex::new(r"(\d*\.?\d+)(m?s)\b").unwrap());
    RULE.replace_all(css, |c: &regex::Captures| if c[0].contains("infinite") { c[0].to_string() } else {
        TIME.replace_all(&c[0], |t: &regex::Captures| format!("{}{}", (t[1].parse::<f64>().unwrap_or(0.0) * k * 1000.0).round() / 1000.0, &t[2])).into_owned()
    }).into_owned()
}

fn hex(c: u32) -> String { format!("#{:06x}", c & 0xffffff) }
fn luminance(c: u32) -> f32 { let (r, g, b) = ((c >> 16 & 255) as f32, (c >> 8 & 255) as f32, (c & 255) as f32); (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0 }

/// The title bar the system draws takes the window's own colours: a white one over a dark window looks torn off.
#[cfg(not(target_os = "linux"))]
fn title_bar(bg: u32, fg: u32) {
    use dioxus::desktop::tao::window::Theme;
    let w = dioxus::desktop::window();
    w.set_theme(Some(if luminance(bg) > 0.5 { Theme::Light } else { Theme::Dark }));
    #[cfg(windows)]
    {
        use dioxus::desktop::tao::platform::windows::WindowExtWindows;
        use windows_sys::Win32::Graphics::Dwm::{DwmSetWindowAttribute, DWMWA_CAPTION_COLOR, DWMWA_TEXT_COLOR};
        // From Windows 11 on the bar may have any colour (0x00BBGGRR); before that it is just dark or light.
        for (what, c) in [(DWMWA_CAPTION_COLOR, bg), (DWMWA_TEXT_COLOR, fg)] {
            let c: u32 = (c & 0xff) << 16 | c & 0xff00 | c >> 16 & 0xff;
            unsafe { DwmSetWindowAttribute(w.hwnd() as _, what as u32, &c as *const u32 as *const _, 4); }
        }
    }
    #[cfg(not(windows))]
    let _ = fg;
}

#[component]
pub fn App() -> Element {
    #[cfg(windows)]
    use_hook(|| {
        use dioxus::desktop::tao::platform::windows::WindowExtWindows;
        playback::init_media_keys(Some(dioxus::desktop::window().hwnd() as *mut _));
    });
    #[cfg(target_os = "linux")]
    use_hook(|| {
        use dioxus::desktop::wry::WebViewExtUnix;
        use webkit2gtk::{HardwareAccelerationPolicy, SettingsExt, WebViewExt};
        let policy = match crate::settings::get().gpu.as_str() {
            "on" => Some(HardwareAccelerationPolicy::Always),
            "off" => Some(HardwareAccelerationPolicy::Never),
            _ => None,
        };
        let view = dioxus::desktop::window().webview.webview();
        if let Some(settings) = view.settings() {
            if let Some(p) = policy { settings.set_hardware_acceleration_policy(p); }
            // A mouse-wheel notch glides instead of jumping a whole step.
            settings.set_enable_smooth_scrolling(true);
        }
        smooth::attach(&view, crate::settings::get().anim_full);
        // What must go on while nobody sees the window: it is not drawn then, and Dioxus waits for that, so its own loop stands still.
        let window = dioxus::desktop::window();
        gtk::glib::timeout_add_local(std::time::Duration::from_millis(400), move || {
            crate::diag::ui_beat();
            // The app was started again (or a media widget asks for it): this window comes forward.
            if crate::instance::take_show() { window.set_visible(true); window.set_minimized(false); window.set_focus(); }
            gtk::glib::ControlFlow::Continue
        });
    });
    // Tray: the close button / shortcut hides the window (music keeps playing); the tray menu brings it back.
    use_hook(|| {
        use dioxus::desktop::trayicon::menu::{Menu, MenuItem, PredefinedMenuItem};
        let menu = Menu::new();
        let _ = menu.append_items(&[
            &MenuItem::with_id("show", tr!("Показати Privacy Music"), true, None),
            &MenuItem::with_id("toggle", tr!("Відтворити/пауза"), true, None),
            &MenuItem::with_id("next", tr!("Наступна"), true, None),
            &PredefinedMenuItem::separator(),
            &MenuItem::with_id("quit", tr!("Закрити Privacy Music"), true, None),
        ]);
        let icon = dioxus::desktop::icon_from_memory(include_bytes!("../../assets/icon-64.png")).ok();
        dioxus::desktop::trayicon::init_tray_icon(menu, icon);
    });
    // macOS: clicking the Dock icon (or opening the app again) brings back a window hidden by the close button.
    #[cfg(target_os = "macos")]
    dioxus::desktop::use_wry_event_handler(|e, _| {
        if let dioxus::desktop::tao::event::Event::Reopen { .. } = e { let w = dioxus::desktop::window(); w.set_visible(true); w.set_focus(); }
    });
    // Dioxus registers the shared muda menu dispatcher before the tray dispatcher.
    dioxus::desktop::use_muda_event_handler(|e| match e.id.0.as_str() {
        "show" => { let w = dioxus::desktop::window(); w.set_visible(true); w.set_focus(); }
        "toggle" => playback::toggle(),
        "next" => playback::next(),
        "quit" => quit(),
        _ => {}
    });
    let close_to_tray = SETTINGS.read().close_to_tray;
    use_effect(use_reactive!(|close_to_tray| {
        dioxus::desktop::window().set_close_behavior(if close_to_tray { dioxus::desktop::WindowCloseBehaviour::WindowHides } else { dioxus::desktop::WindowCloseBehaviour::WindowCloses });
    }));
    use_hook(|| {
        // PM_PANEL=queue|lyrics opens the now-playing view at launch (testing / screenshots).
        if std::env::var("PM_AUTOPLAY").is_ok() { playback::set_playing(true) }
        // PM_TEST_DOWNLOAD=<video id>: downloads that song at launch (testing).
        if let Ok(id) = std::env::var("PM_TEST_DOWNLOAD") { player::download(vec![Song { id, title: "test".into(), artists: vec![], album: None, duration: None, thumbnail: None }]) }
        // PM_SETTINGS_SECTION=devices opens Settings at that section, the same way the devices pop-up does (testing).
        if let Ok(s) = std::env::var("PM_SETTINGS_SECTION") { *SETTINGS_SECTION.write() = Some(Box::leak(s.into_boxed_str())); go(Route::Settings) }
        // PM_TEST_JS="<js>;;<js>…": runs each script in the page 8 s after start, 2.5 s apart (testing only: clicks etc.).
        // A script that reports with `dioxus.send(text)` is waited for, and its text printed (measurements).
        if let Ok(js) = std::env::var("PM_TEST_JS") {
            spawn(async move {
                sleep_ms(8000).await;
                for part in js.split(";;") {
                    let mut run = document::eval(part);
                    if part.contains("dioxus.send") { if let Ok(v) = run.recv::<String>().await { println!("test: {v}") } }
                    sleep_ms(2500).await;
                }
            });
        }
        // PM_BENCH_SHEET=1: opens / closes the player page a few times and prints frame times (testing only).
        if std::env::var("PM_BENCH_SHEET").is_ok() {
            spawn(async {
                sleep_ms(9000).await;
                for round in 0..4 {
                    for open in [true, false] {
                        let mut rec = document::eval("let d=[],l=performance.now(),t0=l;function f(n){d.push(n-l);l=n;if(n-t0<900)requestAnimationFrame(f);else dioxus.send(JSON.stringify({n:d.length,max:Math.max(...d).toFixed(1),avg:(d.reduce((a,b)=>a+b,0)/d.length).toFixed(1),over20:d.filter(x=>x>20).length,long:d.map((x,i)=>x>30?i+'@'+Math.round(d.slice(0,i+1).reduce((a,b)=>a+b,0)):null).filter(Boolean).join(' ')}))}requestAnimationFrame(f);");
                        sleep_ms(40).await;
                        *FULL.write() = open;
                        if let Ok(v) = rec.recv::<String>().await { println!("bench round {round} {}: {v}", if open { "open " } else { "close" }); }
                        sleep_ms(1200).await;
                    }
                }
            });
        }
        match std::env::var("PM_PANEL").as_deref() { Ok("lyrics") => *PANEL.write() = Some(player::Tab::Lyrics), Ok("about") => *PANEL.write() = Some(player::Tab::About), Ok("queue") => *PANEL.write() = Some(player::Tab::Queue), Ok("full") => *FULL.write() = true, _ => {} }
        spawn(async {
            let mut rx = playback::STATE.subscribe();
            loop {
                let st = rx.borrow_and_update().clone();
                // A new queue: if it was started from a collection page, that page is its source.
                if st.title != PSTATE.peek().title {
                    if let Some(t) = st.title.clone() {
                        let r = route();
                        if matches!(r, Route::Album(_) | Route::Playlist(_) | Route::Local(_) | Route::Liked | Route::Downloads | Route::History | Route::Artist(_) | Route::Results(_)) { *QUEUE_FROM.write() = Some((t, r)) }
                    }
                }
                // Another song starts at its beginning: the bar does not wait at the place of the one before.
                if st.playing && st.current().map(|s| &s.id) != PSTATE.peek().current().map(|s| &s.id) { *POS.write() = 0 }
                *PSTATE.write() = st;
                match bg(async move { rx.changed().await.map(|_| rx) }).await { Ok(r) => rx = r, Err(_) => break }
            }
        });
        spawn_bg(crate::update::run());
        // Which audio output is in use (for the per-output lyrics offset).
        spawn(async { loop { bg(async { tokio::task::spawn_blocking(player::refresh_output).await.ok(); }).await; sleep_ms(15_000).await } });
        spawn(async {
            let mut rx = crate::link::VIEW.subscribe();
            loop { *LINK.write() = rx.borrow_and_update().clone(); match bg(async move { rx.changed().await.map(|_| rx) }).await { Ok(r) => rx = r, Err(_) => break } }
        });
        spawn(async {
            let mut rx = BG_TOASTS.subscribe();
            rx.borrow_and_update();
            loop { match bg(async move { rx.changed().await.map(|_| rx) }).await { Ok(mut r) => { let m = r.borrow_and_update().1.clone(); toast(m); rx = r } Err(_) => break } }
        });
        spawn(async {
            let mut rx = crate::db::VERSION.subscribe();
            loop { *LIBV.write() = *rx.borrow_and_update(); match bg(async move { rx.changed().await.map(|_| rx) }).await { Ok(r) => rx = r, Err(_) => break } }
        });
        // The statistics are counted once ahead, when the start is over: their page then opens without a moment of grey boxes.
        spawn(async { sleep_ms(6000).await; stats::ahead().await });
        spawn(async {
            let mut rx = crate::db::HISTORY_VERSION.subscribe();
            loop { *HISTV.write() = *rx.borrow_and_update(); match bg(async move { rx.changed().await.map(|_| rx) }).await { Ok(r) => rx = r, Err(_) => break } }
        });
        spawn(async {
            let mut n = 0u32;
            let mut settings_v = crate::settings::version();
            loop {
                sleep_ms(250).await;
                #[cfg(not(target_os = "linux"))]
                crate::diag::ui_beat();
                // Settings changed outside the window (the phone changed what is synced, the volume…).
                let v = crate::settings::version();
                if v != settings_v { settings_v = v; let s = crate::settings::get(); if *SETTINGS.peek() != s { *SETTINGS.write() = s } }
                let sh = playback::shared();
                let p = sh.position_ms();
                // In the tray nobody sees the progress bar: it is drawn again when the window comes back.
                // Twice a second is smooth enough (about a pixel a step) and halves the drawing; a seek shows at once.
                if *POS.peek() / 500 != p / 500 && dioxus::desktop::window().is_visible() { *POS.write() = p }
                let b = sh.buffering.load(std::sync::atomic::Ordering::Relaxed);
                if *BUFFERING.peek() != b { *BUFFERING.write() = b }
                dl::sync();
                // The app was started again: show this window instead of a second one.
                #[cfg(not(target_os = "linux"))]
                if crate::instance::take_show() { let w = dioxus::desktop::window(); w.set_visible(true); w.set_minimized(false); w.set_focus(); }
                // A shared playlist opened from its page: show it with "Save to library" / "Play".
                if let Some(l) = crate::instance::take_link() {
                    match crate::share::parse_link(&l) { Some((name, ids)) => components::open_shared_link(name, ids, crate::share::link_songs(&l)), None => toast(tr!("Посилання не розпізнано")) }
                }
                let f = crate::playback::FAILED.lock().clone();
                if *FAILED.peek() != f { *FAILED.write() = f }
                let c = *crate::covers::PROGRESS.lock();
                if *COVERS.peek() != c { *COVERS.write() = c }
                n += 1;
                if n % 20 == 0 {
                    let u = crate::update::AVAILABLE.lock().clone().filter(|r| SETTINGS.peek().update_check && SETTINGS.peek().update_skipped != r.version);
                    if *UPDATE.peek() != u { *UPDATE.write() = u }
                }
            }
        });
    });
    // The colours of the cover that plays (worked out in the background, remembered per cover).
    use_resource(|| async {
        let url = COVER.read().clone();
        let found = if url.is_empty() { None } else { bg(crate::aura::light(url)).await };
        if *LIGHT.peek() != found { *LIGHT.write() = found }
    });
    let s = SETTINGS.read().clone();
    // A light background (white or any pale colour) gets dark text: the light theme.
    let light = luminance(s.theme_bg) > 0.5;
    let fg = if light { 0x15151b } else { 0xffffff };
    #[cfg(not(target_os = "linux"))]
    { let bar = s.theme_bg; use_effect(use_reactive!(|(bar, fg)| title_bar(bar, fg))); }
    // The accent: the cover's own colour (a black-and-white cover: the text colour), or the one chosen in Appearance.
    let accent = if !s.theme_auto || COVER.read().is_empty() { s.theme_accent } else { LIGHT.read().map_or(fg, |l| if light { l.on_light } else { l.on_dark }) };
    let on_accent = if luminance(accent) > 0.52 { "#0e0e14" } else { "#fff" };
    let r = route();
    let page = format!("{r:?}");
    let lib_w = if s.library_collapsed { 70 } else { s.library_width.clamp(220, 640) };
    let vars = format!("--bg:{};--fg:{};color-scheme:{};--accent:{};--on-accent:{on_accent};--lib-w:{lib_w}px;", hex(s.theme_bg), hex(fg), if light { "light" } else { "dark" }, hex(accent));
    // Interface scale (Settings → General): zooms the whole web view, so layouts reflow instead of blurring.
    let scale = s.ui_scale;
    use_effect(use_reactive!(|scale| { let _ = dioxus::desktop::window().webview.zoom(scale.clamp(50, 300) as f64 / 100.0); }));
    // How fast things move, and how many pictures a second.
    let speed = s.anim_speed;
    let css = use_memo(use_reactive!(|speed| paced(CSS, pace_of(speed))));
    use_effect(use_reactive!(|speed| { document::eval(&format!("window.pmPace={}", pace_of(speed))); }));
    #[cfg(target_os = "linux")]
    {
        let full = s.anim_full;
        use_effect(use_reactive!(|full| { use dioxus::desktop::wry::WebViewExtUnix; smooth::set(&dioxus::desktop::window().webview.webview(), full) }));
    }
    let mut cls = String::from("app");
    for (on, c) in [(light, " light"), (s.theme_image, " has-bg"), (!s.theme_aura, " no-aura"), (*FULL.read(), " stage")] { if on { cls += c } }
    rsx! {
        style { "{css}" }
        div { class: "{cls}", style: "{vars}", "data-playing": if *PLAYING.read() { "1" } else { "0" }, tabindex: "0",
            onkeydown: move |e: KeyboardEvent| {
                // Space = play / pause, unless typing in a field.
                if e.key() == Key::Character(" ".into()) && !e.modifiers().ctrl() { player::space_pressed() }
                // ⌘ on a Mac, Ctrl elsewhere.
                let cmd = if cfg!(target_os = "macos") { e.modifiers().meta() } else { e.modifiers().ctrl() };
                if cmd && e.key() == Key::Character("q".into()) { quit() }
                if e.key() == Key::Escape { if MENU.peek().is_some() { *MENU.write() = None } else if *FULL.peek() { *FULL.write() = false } }
                // Ctrl + / − / 0: interface scale (always reachable, even when a big scale hides the settings).
                if cmd {
                    match e.key() { Key::Character(c) if c == "=" || c == "+" => zoom_step(1), Key::Character(c) if c == "-" || c == "_" => zoom_step(-1), Key::Character(c) if c == "0" => zoom_step(0), _ => {} }
                }
                if e.modifiers().alt() { match e.key() { Key::ArrowLeft => back(), Key::ArrowRight => forward(), _ => {} } }
            },
            // Mouse side buttons: back / forward between visited pages.
            onmouseup: move |e: MouseEvent| {
                match e.trigger_button() {
                    Some(dioxus::html::input_data::MouseButton::Fourth) => back(),
                    Some(dioxus::html::input_data::MouseButton::Fifth) => forward(),
                    _ => {}
                }
            },
            Canvas {}
            components::Sidebar {}
            components::TopNav {}
            // data-page: assets/ui.js scrolls to the top when it changes. data-dir: the side the new page comes from.
            main { class: "content", "data-page": "{page}", "data-dir": "{DIR}",
                match r {
                    Route::Home => rsx! { pages::Home {} },
                    Route::Search => rsx! { pages::Search {} },
                    Route::Results(q) => rsx! { pages::Results { query: q } },
                    Route::Library => rsx! { pages::Library {} },
                    Route::LibSection(k) => rsx! { pages::LibSection { kind: k } },
                    Route::Album(id) => rsx! { pages::Collection { id, album: true } },
                    Route::Playlist(id) => rsx! { pages::Collection { id, album: false } },
                    Route::Artist(id) => rsx! { pages::Artist { id } },
                    Route::Local(id) => rsx! { pages::LocalPlaylist { id } },
                    Route::Liked => rsx! { pages::SongList { kind: "liked" } },
                    Route::Downloads => rsx! { pages::SongList { kind: "downloads" } },
                    Route::History => rsx! { pages::SongList { kind: "history" } },
                    Route::Settings => rsx! { settings_ui::Settings {} },
                    Route::Privacy => rsx! { settings_ui::Privacy {} },
                    Route::Stats => rsx! { stats::Stats {} },
                    Route::Import => rsx! { settings_ui::Import {} },
                    Route::Transfer => rsx! { settings_ui::Transfer {} },
                    Route::Appearance => rsx! { settings_ui::Appearance {} },
                    Route::Support => rsx! { settings_ui::Support {} },
                    Route::Genre(id, name) => rsx! { pages::Genre { id, name } },
                }
            }
            player::SidePanel {}
            components::WarmSink {}
            player::PlayerOverlay {}
            player::PlayerBar {}
            if MENU.read().is_some() { components::Menu {} }
            components::AskDialog {}
            components::ShareDialog {}
            components::IncomingDialog {}
            settings_ui::PairDialog {}
            if ADD_TO.read().is_some() { components::AddToPlaylist {} }
            if *components::NEW_PLAYLIST.read() { components::NewPlaylistDialog {} }
            if let Some((w, period)) = wrapped::STORY.read().clone() { wrapped::Story { w, period } }
            if let Some(t) = TOAST.read().clone() { div { class: "toast", "{t}" } }
        }
    }
}

/// The light of the open page (an album's or a playlist's own cover), on top of the light of the song that plays:
/// (which page it belongs to, CSS background, class).
static PAGE_LIGHT: GlobalSignal<Option<(u64, String, &'static str)>> = Signal::global(|| None);
/// Put on a page, lights the window with `style` (see `light_of`) or with one of the app's own colours (`tint`) while the
/// page is open.
#[component]
pub fn PageLight(#[props(default)] style: String, #[props(default)] tint: &'static str) -> Element {
    static NEXT: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(1);
    let me = use_hook(|| NEXT.fetch_add(1, std::sync::atomic::Ordering::Relaxed));
    use_effect(use_reactive!(|style| { *PAGE_LIGHT.write() = Some((me, style, tint)) }));
    use_drop(move || if PAGE_LIGHT.peek().as_ref().is_some_and(|l| l.0 == me) { *PAGE_LIGHT.write() = None });
    rsx! {}
}

/// What lies behind everything: the user's own picture, or the light of the cover that plays. There are two layers of light:
/// a new song's rises over the previous one's. Both are pictures blurred once in the background (aura.rs).
#[component]
fn Canvas() -> Element {
    let mut layers = use_signal(|| (String::new(), String::new(), false));
    use_effect(move || {
        let url = COVER.read().clone();
        let (a, b, second) = layers.peek().clone();
        if *(if second { &b } else { &a }) == url { return }
        layers.set(if second { (url, b, false) } else { (a, url, true) });
    });
    let s = SETTINGS.read();
    // The user's picture. A blurred copy is made once by the app (main.rs image()), so nothing is re-blurred while drawing.
    let picture = s.theme_image.then(|| (format!("background-image:url('{IMAGE_ORIGIN}/__bg{}b{}')", s.theme_image_v, s.theme_blur.min(60)), format!("opacity:{};background:{}", s.theme_dim.min(90) as f32 / 100.0, hex(s.theme_bg))));
    let (a, b, second) = layers.read().clone();
    let page = PAGE_LIGHT.read().clone();
    // Twice: behind everything, and a strip of the very same over the top of a scrolled page. The page disappears under it
    // without a seam — it looks as if it melted away in front of the light.
    rsx! {
        for over in [false, true] {
            div { key: "{over}", class: if over { "canvas over" } else { "canvas" },
                if let Some((pic, dim)) = &picture { div { class: "app-bg", style: "{pic}", div { class: "app-bg-dim", style: "{dim}" } } }
                div { class: "aura",
                    div { class: if second { "aura-l" } else { "aura-l on" }, style: light_of(Some(&a)) }
                    div { class: if second { "aura-l on" } else { "aura-l" }, style: light_of(Some(&b)) }
                    div { class: "aura-dim" }
                    div { class: "aura-veil" }
                }
                // Keyed by its page: another page's light fades in anew. assets/motion.js moves it with the page's scrolling.
                if let Some((id, style, tint)) = &page { div { key: "{id}", class: "page-light {tint}", style: "{style}" } }
            }
        }
    }
}

/// Really exit (the window close button only hides to the tray).
pub fn quit() {
    playback::persist_queue();
    playback::save_play();
    std::process::exit(0);
}

pub fn greeting() -> String {
    let h = (std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0) as i64
        + local_offset_secs()) / 3600 % 24;
    match h { 5..=11 => tr!("Доброго ранку"), 12..=17 => tr!("Доброго дня"), 18..=22 => tr!("Доброго вечора"), _ => tr!("Доброї ночі") }
}

fn local_offset_secs() -> i64 {
    // The system's current UTC offset (works the same on Linux and Windows).
    chrono::Local::now().offset().local_minus_utc() as i64
}

#[cfg(test)]
mod tests {
    use super::{pace_of, paced};
    #[test]
    fn speed_of_movements() {
        assert_eq!([0, 50, 100, 200, 300].map(pace_of), [0.0, 1.36, 0.68, 0.34, 0.227]);
        // Out of the slider's range (a settings file changed by hand).
        assert_eq!([pace_of(1), pace_of(9999)], [pace_of(25), pace_of(400)]);
    }
    #[test]
    fn times_in_the_style_sheet() {
        assert_eq!(paced("a{transition:transform .5s var(--spring), opacity 200ms ease .1s;width:5px}b{animation: pop 1s both; animation-delay: -.8s}", 0.5),
            "a{transition:transform 0.25s var(--spring), opacity 100ms ease 0.05s;width:5px}b{animation: pop 0.5s both; animation-delay: -0.4s}");
        // What goes round for ever keeps its time; so does everything that is no movement.
        let same = ".spin{animation: spin .9s linear infinite} .a5s{margin:1s} @keyframes x{to{opacity:1}} i{color:#123}";
        assert_eq!(paced(same, 3.0), same);
        // The app's own sheet: nothing but times changes, and at 0 none is left.
        let (css, time) = (include_str!("../../assets/style.css"), regex::Regex::new(r"\d*\.?\d+m?s\b").unwrap());
        let bare = |s: &str| time.replace_all(s, "T").into_owned();
        assert_eq!(bare(&paced(css, 0.31)), bare(css));
        let still = paced(css, 0.0);
        for rule in regex::Regex::new(r"\b(?:transition|animation)\s*:[^;}]*").unwrap().find_iter(&still).filter(|r| !r.as_str().contains("infinite")) {
            assert!(!time.find_iter(rule.as_str()).any(|t| t.as_str().trim_end_matches(['m', 's']).parse::<f64>().unwrap() > 0.0), "{}", rule.as_str());
        }
    }
}
