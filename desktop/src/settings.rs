//! All settings in one JSON file in the user's data directory. Nothing is synced anywhere.
use once_cell::sync::Lazy;
use parking_lot::RwLock;
use serde::{Deserialize, Serialize};
use std::path::PathBuf;

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
#[serde(default)]
pub struct Settings {
    pub ui_language: String,
    /// "ytm" (YouTube Music-like) or "minimal" (clean, Apple Music-like).
    pub ui_style: String,
    pub theme_bg: u32,
    pub theme_accent: u32,
    /// The accent colour comes from the cover of the song that plays (`theme_accent` is used while nothing does).
    #[serde(default = "yes")]
    pub theme_auto: bool,
    /// The cover's light behind the interface.
    #[serde(default = "yes")]
    pub theme_aura: bool,
    pub history: bool,
    pub search_history: bool,
    pub search_suggestions: bool,
    pub lrclib: bool,
    /// Word-by-word lyrics from Better Lyrics and NetEase (title, artist, album and length are sent to them).
    pub word_lyrics: bool,
    /// The time of every word found on this computer from the sound, with a small speech model fetched once (align.rs).
    pub word_align: bool,
    /// The same with a second, larger model beside the first.
    pub word_align_best: bool,
    pub lrclib_hint_hidden: bool,
    pub lyrics_flow: bool,
    pub offline: bool,
    pub stats: bool,
    pub autoplay: bool,
    pub persist_queue: bool,
    pub volume: f32,
    /// A picture behind the interface (stored as data_dir/background) and how much it is darkened (0–90 %).
    pub theme_image: bool,
    #[serde(default = "dim_default")]
    pub theme_dim: u32,
    /// Bumped when the picture changes, so the view reloads it.
    pub theme_image_v: u64,
    /// Close button / shortcut hides the window to the tray instead of quitting.
    #[serde(default = "yes")]
    pub close_to_tray: bool,
    /// GPU rendering of the interface: "auto" (off on NVIDIA, where WebKitGTK is slow), "on", "off". Needs a restart.
    #[serde(default = "auto")]
    pub gpu: String,
    /// Interface scale in percent.
    #[serde(default = "hundred")]
    pub ui_scale: u32,
    /// How fast everything moves, in percent (0 = nothing moves), and whether it may take every frame the screen can show
    /// (off = about 60 a second, ui/smooth.rs).
    #[serde(default = "hundred")]
    pub anim_speed: u32,
    #[serde(default = "yes")]
    pub anim_full: bool,
    /// Panels of clear glass whose rims bend what lies around them (else flat, almost solid ones).
    pub theme_glass: bool,
    /// Lower bitrate to save data.
    pub economy: bool,
    pub hl: String,
    pub gl: String,
    pub layout_home: String,
    pub layout_library: String,
    pub layout_search: String,
    pub layout_tabs: String,
    /// Devices nearby: encrypted link to the user's own phone over the local network (off = nothing is sent or listened for).
    #[serde(default)]
    pub link: bool,
    /// Sync likes, playlists and saved albums / artists with paired devices.
    #[serde(default = "yes")]
    pub link_sync: bool,
    /// Per kind of data ("likes", "playlists", "saved", "stats", "eq"): "both", "to_pc", "to_phone" or "off" (missing = both),
    /// and when that choice was last changed (ms) — the newer choice wins on both devices.
    #[serde(default)]
    pub link_dirs: std::collections::HashMap<String, String>,
    #[serde(default)]
    pub link_dirs_at: i64,
    /// Paired devices may control playback here (play / pause / skip / volume / hand-off).
    #[serde(default = "yes")]
    pub link_control: bool,
    /// Starting music here pauses the paired device that is playing (one device plays at a time).
    #[serde(default = "yes")]
    pub link_single: bool,
    /// Lyrics timing nudge per audio output (ms, + = lyrics later), e.g. Bluetooth headphones add their own delay.
    #[serde(default)]
    pub lyrics_offsets: std::collections::HashMap<String, i32>,
    /// Blend songs into each other for this many seconds (0 = gapless, no blend).
    #[serde(default = "four")]
    pub crossfade_secs: u32,
    /// Equalizer for all songs (dB per band, see audio::EQ_FREQS), and its own setting for single songs.
    #[serde(default)]
    pub eq_on: bool,
    #[serde(default)]
    pub eq_gains: [f32; 10],
    #[serde(default)]
    pub eq_songs: std::collections::HashMap<String, [f32; 10]>,
    /// Downloads: smaller files (lower bitrate), and the folder they go to (empty = the app's data folder).
    #[serde(default)]
    pub dl_economy: bool,
    #[serde(default)]
    pub dl_dir: String,
    /// Linux: the PipeWire / PulseAudio output this app plays to ("" = the system's default).
    #[serde(default)]
    pub linux_sink: String,
    /// Volume above 100 % (up to 150 %), with a limiter so it never clips.
    #[serde(default)]
    pub volume_boost: bool,
    /// The level that "unmute" brings back (the volume before the speaker button silenced it).
    #[serde(default = "unmute_default")]
    pub volume_unmute: f32,
    /// Library panel: width in px (drag its edge), folded to covers only, sort ("recent" | "alpha" | "creator"),
    /// view ("list" | "compact" | "grid").
    #[serde(default = "lib_w")]
    pub library_width: u32,
    #[serde(default)]
    pub library_collapsed: bool,
    #[serde(default)]
    pub library_sort: String,
    #[serde(default)]
    pub library_view: String,
    /// Start Privacy Music (in the tray) when you log in.
    #[serde(default)]
    pub autostart: bool,
    /// Same mix in both ears (one earbud, hearing on one side).
    #[serde(default)]
    pub mono: bool,
    /// Songs of one album follow each other without a blend (gapless), as the artist sequenced them.
    #[serde(default = "yes")]
    pub album_gapless: bool,
    /// The user's own equalizer presets (name → dB per band).
    #[serde(default)]
    pub eq_presets: Vec<(String, [f32; 10])>,
    /// Blur of the background picture in px (0 = sharp).
    #[serde(default = "blur_default")]
    pub theme_blur: u32,
    /// Audio output device name ("" = follow the system default, also when headphones are plugged in / out).
    #[serde(default)]
    pub audio_device: String,
    /// Ask GitHub (api.github.com) once in a while whether a newer version was released, and say so.
    #[serde(default = "yes")]
    pub update_check: bool,
    /// The version the user chose to skip in the update notice.
    #[serde(default)]
    pub update_skipped: String,
    /// Sorting per song list ("local:ID", "liked", "downloads", "pl:ID"…): "custom", "recent", "title", "artist", "album", "duration" (+ ":desc").
    #[serde(default)]
    pub list_sort: std::collections::HashMap<String, String>,
    /// Compact song rows (no cover, one line).
    #[serde(default)]
    pub list_compact: bool,
    /// Imported files without artwork: look the song up on YouTube Music and use its cover.
    #[serde(default = "yes")]
    pub auto_covers: bool,
    /// Settings format version (for one-time migrations).
    #[serde(default)] // missing in old files → 0 → migrated below
    pub version: u32,
}

impl Default for Settings {
    fn default() -> Self {
        Settings {
            ui_language: "system".into(), ui_style: "ytm".into(), theme_bg: NIGHT, theme_accent: EMBER, theme_auto: true, theme_aura: true,
            history: true, search_history: true, search_suggestions: true, lrclib: false, word_lyrics: false, word_align: false, word_align_best: false, lrclib_hint_hidden: false,
            lyrics_flow: true, offline: false, stats: true, autoplay: true, persist_queue: true, volume: 0.8, ui_scale: 100, anim_speed: 100, anim_full: true, theme_glass: true, theme_image: false, theme_dim: 55, theme_image_v: 0, close_to_tray: true, gpu: "auto".into(), economy: false, dl_economy: false, dl_dir: String::new(), linux_sink: String::new(), volume_boost: false, volume_unmute: 0.8, eq_presets: Vec::new(), mono: false, album_gapless: true, library_width: 300, library_collapsed: false, library_sort: String::new(), library_view: String::new(), autostart: false,
            hl: crate::i18n::system_lang(), gl: "US".into(),
            layout_home: String::new(), layout_library: String::new(), layout_search: String::new(), layout_tabs: String::new(), link: false, link_sync: true, link_dirs: Default::default(), link_dirs_at: 0, link_control: true, link_single: true, lyrics_offsets: Default::default(), crossfade_secs: 4, eq_on: false, eq_gains: [0.0; 10], eq_songs: Default::default(), version: 4,
            theme_blur: 16, audio_device: String::new(), update_check: true, update_skipped: String::new(), list_sort: Default::default(), list_compact: false, auto_covers: true,
        }
    }
}

/// The design's own background and accent: a deep blue-black and the warm red of the app's icon.
pub const NIGHT: u32 = 0x0b0b10;
pub const EMBER: u32 = 0xff5a4d;
fn hundred() -> u32 { 100 }
/// Where new downloads are saved.
pub fn download_dir() -> std::path::PathBuf {
    let d = get().dl_dir;
    if d.is_empty() { data_dir().join("downloads") } else { std::path::PathBuf::from(d) }
}
fn dim_default() -> u32 { 55 }
fn unmute_default() -> f32 { 0.8 }
fn blur_default() -> u32 { 16 }
fn lib_w() -> u32 { 300 }
fn yes() -> bool { true }
fn four() -> u32 { 4 }
fn auto() -> String { "auto".into() }

pub fn background_file() -> PathBuf { data_dir().join("background") }

pub fn data_dir() -> PathBuf {
    let dir = directories::ProjectDirs::from("", "", "privacy-music").map(|d| d.data_dir().to_path_buf())
        .unwrap_or_else(|| PathBuf::from(".privacy-music"));
    let _ = std::fs::create_dir_all(&dir);
    dir
}

pub fn cache_dir() -> PathBuf {
    let dir = directories::ProjectDirs::from("", "", "privacy-music").map(|d| d.cache_dir().to_path_buf())
        .unwrap_or_else(|| PathBuf::from(".privacy-music-cache"));
    let _ = std::fs::create_dir_all(&dir);
    dir
}

static SETTINGS: Lazy<RwLock<Settings>> = Lazy::new(|| {
    let mut s: Settings = std::fs::read_to_string(data_dir().join("settings.json")).ok()
        .and_then(|t| serde_json::from_str(&t).ok()).unwrap_or_default();
    // v2: one design on the desktop; the old default white accent becomes the new default.
    if s.version < 2 { if s.theme_accent == 0xffffff { s.theme_accent = 0xfa2d48 } s.ui_style = "minimal".into(); s.version = 2; }
    // v3: the Spotify-style design; the old default red accent becomes its green (any other pick is kept).
    if s.version < 3 { if s.theme_accent == 0xfa2d48 { s.theme_accent = 0x1ed760 } s.version = 3; }
    // v4: the "living light" design. The old default colours become the new ones; colours the user picked stay as they are.
    if s.version < 4 {
        if s.theme_bg == 0x000000 { s.theme_bg = NIGHT }
        s.theme_auto = s.theme_accent == 0x1ed760;
        if s.theme_auto { s.theme_accent = EMBER }
        s.version = 4;
    }
    RwLock::new(s)
});

pub fn get() -> Settings { SETTINGS.read().clone() }

/// Bumped on every change, so the window notices changes made in the background (the phone, the link).
static VERSION: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
pub fn version() -> u64 { VERSION.load(std::sync::atomic::Ordering::Relaxed) }

pub fn update(f: impl FnOnce(&mut Settings)) {
    let mut s = SETTINGS.write();
    f(&mut s);
    VERSION.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
    if let Ok(t) = serde_json::to_string_pretty(&*s) { let _ = std::fs::write(data_dir().join("settings.json"), t); }
}
