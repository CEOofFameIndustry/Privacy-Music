//! Queue and playback control on top of the audio engine (the desktop twin of playback/Playback.kt).
use crate::audio::{self, Cmd, Engine, Event, Source};
use crate::model::Song;
use once_cell::sync::{Lazy, OnceCell};
use parking_lot::Mutex;
use rand::seq::SliceRandom;
use std::sync::{Arc, atomic::{AtomicU64, Ordering::*}};
use tokio::sync::watch;

#[derive(Clone, Debug, Default, PartialEq)]
pub struct State {
    /// Shared, not copied: the state is read several times a second, and a queue can hold thousands of songs.
    pub queue: Arc<Vec<Song>>,
    pub index: usize,
    pub title: Option<String>,
    pub playing: bool,
    pub shuffle: bool,
    /// 0 = off, 1 = whole queue, 2 = this track
    pub repeat: u8,
    pub error: Option<String>,
}
impl State { pub fn current(&self) -> Option<&Song> { self.queue.get(self.index) } }

static ENGINE: OnceCell<Engine> = OnceCell::new();
static RT: OnceCell<tokio::runtime::Handle> = OnceCell::new();
pub static STATE: Lazy<watch::Sender<State>> = Lazy::new(|| watch::channel(State::default()).0);
static ORIGINAL: Lazy<Mutex<Option<Arc<Vec<Song>>>>> = Lazy::new(|| Mutex::new(None));
static GEN: AtomicU64 = AtomicU64::new(0);
/// Listened time of the current play, and the position it was last counted at.
static LISTENED: AtomicU64 = AtomicU64::new(0);
static LAST_POS: AtomicU64 = AtomicU64::new(0);
static PLAY_ROW: Lazy<Mutex<Option<(i64, String)>>> = Lazy::new(|| Mutex::new(None));
static CONTROLS: OnceCell<Mutex<souvlaki::MediaControls>> = OnceCell::new();

fn engine() -> &'static Engine { ENGINE.get().expect("audio not started") }
pub fn shared() -> &'static audio::Shared { &engine().shared }
pub fn state() -> State { STATE.borrow().clone() }
fn spawn<F: std::future::Future<Output = ()> + Send + 'static>(f: F) { if let Some(rt) = RT.get() { rt.spawn(f); } }

pub fn init(rt: tokio::runtime::Handle) {
    let _ = RT.set(rt);
    let e = audio::start();
    let events = e.events.clone();
    let _ = ENGINE.set(e);
    std::thread::spawn(move || {
        while let Ok(ev) = events.recv() {
            match ev {
                Event::Ended => spawn(async { on_ended().await }),
                Event::Advanced(id) => on_advanced(&id),
                Event::Reload(ms) => { *PRELOADED.lock() = None; spawn(load_again(ms)) }
                Event::Dropped => *PRELOADED.lock() = None,
                Event::Error(msg) => {
                    // YouTube sometimes refuses a single request: try the same song once more before skipping it.
                    let cur = state().current().map(|s| s.id.clone());
                    // A stream address resolved ahead may have expired: the retry asks yt-dlp again.
                    if let Some(c) = &cur { forget_resolved(c) }
                    let lasting = permanent(&msg);
                    if cur.is_some() && *RETRIED.lock() != cur && !lasting {
                        *RETRIED.lock() = cur;
                        let pos = shared().position_ms();
                        spawn(async move { tokio::time::sleep(std::time::Duration::from_millis(400)).await; load(pos).await });
                        continue;
                    }
                    // Say which song and why (it stays on screen with "Try again" while the next song plays).
                    if let Some(song) = state().current().cloned() {
                        *FAILED.lock() = Some(Failed { id: song.id.clone(), title: song.title.clone(), reason: reason(&msg), detail: msg.clone() });
                    }
                    // A song the user chose stays (with "Try again"): playback never jumps to a song nobody picked.
                    // Only when the queue reached it by itself, it moves on to the next one.
                    if USER_PICKED.load(SeqCst) { STATE.send_modify(|s| { s.error = Some(msg); s.playing = false }); continue }
                    STATE.send_modify(|s| s.error = Some(msg));
                    spawn(async { tokio::time::sleep(std::time::Duration::from_millis(800)).await; next_inner(true).await })
                }
            }
        }
    });
    // Statistics: time actually listened per play (seeks and pauses don't count), saved every few seconds (local only).
    spawn(async {
        let mut n = 0u32;
        loop {
            tokio::time::sleep(std::time::Duration::from_secs(1)).await;
            let p = shared().position_ms();
            let last = LAST_POS.swap(p, SeqCst);
            if STATE.borrow().playing && p > last && p - last <= 2500 { LISTENED.fetch_add(p - last, SeqCst); }
            n += 1;
            if n % 5 == 0 { if let Some((row, _)) = PLAY_ROW.lock().clone() { crate::db::update_play(row, LISTENED.load(SeqCst) as i64) } }
            // Here, not in the window: with that in the tray they have to go on too.
            tick();
            if n % 10 == 0 { persist_queue() }
        }
    });
    #[cfg(not(windows))]
    init_media_keys(None);
    restore_queue();
    spawn(preload_manager());
}

// ---------- a song that could not be played ----------
#[derive(Clone, Debug, PartialEq)]
pub struct Failed { pub id: String, pub title: String, pub reason: String, pub detail: String }
/// The last song that failed (shown above the player bar with "Try again" until dismissed or replaced).
pub static FAILED: Lazy<Mutex<Option<Failed>>> = Lazy::new(Default::default);

/// Errors that a second try can't fix.
fn permanent(msg: &str) -> bool {
    let l = msg.to_lowercase();
    ["confirm your age", "age-restricted", "inappropriate", "private video", "video unavailable", "not available in your country", "members-only"].iter().any(|k| l.contains(k))
}
/// The error in plain words.
fn reason(msg: &str) -> String {
    let l = msg.to_lowercase();
    if l.contains("confirm your age") || l.contains("age-restricted") || l.contains("inappropriate") {
        crate::tr!("YouTube віддає цю пісню лише після входу в акаунт (вікове обмеження). Без акаунта її не отримати.")
    } else if l.contains("not available in your country") {
        crate::tr!("Ця пісня недоступна у вашій країні.")
    } else if l.contains("private video") || l.contains("video unavailable") || l.contains("members-only") {
        crate::tr!("YouTube прибрав цю пісню або обмежив до неї доступ.")
    } else if ["connect", "dns", "timed out", "network", "proxy"].iter().any(|k| l.contains(k)) {
        crate::tr!("Немає з'єднання з YouTube. Перевірте інтернет.")
    } else { crate::tr!("YouTube зараз не віддає цю пісню.") }
}
/// The current song was chosen by the user (clicked, skipped to), not reached by the queue moving on by itself.
static USER_PICKED: std::sync::atomic::AtomicBool = std::sync::atomic::AtomicBool::new(false);
fn picked() { USER_PICKED.store(true, SeqCst) }

/// Plays the failed song again (from the queue if it is still there).
pub fn retry_failed() {
    let Some(f) = FAILED.lock().take() else { return };
    *RETRIED.lock() = None;
    forget_resolved(&f.id);
    match state().queue.iter().position(|s| s.id == f.id) { Some(i) => skip_to(i), None => {} }
}

// ---------- the next song, ready before it is needed (instant switch, crossfade) ----------
static RETRIED: Lazy<Mutex<Option<String>>> = Lazy::new(Default::default);
/// (song id, fade ms) handed to the engine as the next song.
static PRELOADED: Lazy<Mutex<Option<(String, u64)>>> = Lazy::new(Default::default);
static EXTENDED_FOR: Lazy<Mutex<Option<String>>> = Lazy::new(Default::default);

fn next_song(s: &State) -> Option<Song> {
    if s.repeat == 2 { return None }
    s.queue.get(s.index + 1).cloned().or_else(|| if s.repeat == 1 { s.queue.first().cloned() } else { None })
}
/// The song that comes after the one that plays, once it is certain.
pub fn up_next() -> Option<Song> { next_song(&state()) }
fn ready_file(id: &str) -> Option<std::path::PathBuf> {
    crate::db::download_path(id).map(Into::into).or_else(|| Some(cached_file(id)).filter(|p| p.exists()))
}

/// Twice a second: keeps the engine's "next song" in step with the queue, downloads it in the background while
/// the current one plays, and (with autoplay) fetches more songs before the queue runs out.
async fn preload_manager() {
    // The song whose address was asked for here, and: is it on its way right now?
    let (mut asked, mut soon) = (String::new(), false);
    let mut asked_after = String::new();
    loop {
        tokio::time::sleep(std::time::Duration::from_millis(if std::mem::take(&mut soon) { 150 } else { 500 })).await;
        let s = state();
        // On pause the next song stays as it is.
        if !s.playing { continue }
        let settings = crate::settings::get();
        let started = shared().loaded.load(Relaxed) && shared().position_ms() > 3000;
        let Some(cur) = s.current().cloned() else { continue };
        // Autoplay: extend the queue early so the next song can be prepared too.
        if started && s.index + 1 >= s.queue.len() && s.repeat == 0 && settings.autoplay && !settings.offline
            && EXTENDED_FOR.lock().as_deref() != Some(cur.id.as_str()) {
            *EXTENDED_FOR.lock() = Some(cur.id.clone());
            if let Ok(radio) = crate::yt::radio(&cur.id).await {
                let known: std::collections::HashSet<String> = state().queue.iter().map(|x| x.id.clone()).collect();
                let more: Vec<Song> = radio.into_iter().filter(|x| !known.contains(&x.id) && !crate::db::is_disliked(&x.id)).collect();
                if !more.is_empty() && state().current().map(|c| c.id == cur.id).unwrap_or(false) { STATE.send_modify(|st| Arc::make_mut(&mut st.queue).extend(more)) }
            }
            continue;
        }
        let want = next_song(&s);
        let mut fade = settings.crossfade_secs.min(12) as u64 * 1000;
        if let Some(n) = &want {
            // Songs of one album are meant to run into each other: join them without a gap, never blend.
            let same_album = matches!((&cur.album, &n.album), (Some(a), Some(b)) if a.id.is_some() && a.id == b.id);
            if same_album && settings.album_gapless { fade = 0 }
            // A blend is never longer than half of either song.
            for d in [cur.duration, n.duration].into_iter().flatten() { fade = fade.min(d as u64 * 500) }
        }
        let have = PRELOADED.lock().clone();
        match (&want, &have) {
            (Some(n), Some((id, f))) if *id == n.id && *f == fade => {
                // And the address of the song after it, once: "next" pressed twice in a row does not have to wait either.
                if let Some(after) = s.queue.get(s.index + 2).filter(|a| a.id != asked_after && !refused() && shared().loaded.load(Relaxed) && shared().position_ms() > 2000) {
                    asked_after = after.id.clone();
                    warm_inner(&after.id, true);
                }
                continue
            }
            (None, None) => continue,
            (_, Some(_)) => { let _ = engine().tx.send(Cmd::ClearPreload); *PRELOADED.lock() = None; }
            _ => {}
        }
        let Some(next) = want else { continue };
        let end_ms = cur.duration.map(|d| d as u64 * 1000).unwrap_or(0);
        if let Some(path) = ready_file(&next.id) {
            let _ = engine().tx.send(Cmd::Preload { id: next.id.clone(), src: Source::File(path), end_ms, fade_ms: fade });
            *PRELOADED.lock() = Some((next.id.clone(), fade));
        } else if shared().loaded.load(Relaxed) && shared().position_ms() > 400 && !settings.offline && !next.id.starts_with("file:")
            && !shared().buffering.load(Relaxed) {
            // Not on disk yet: the engine opens the stream now (it downloads in the background and is saved to the
            // cache when complete), so the blend / the switch happens on time instead of after a pause.
            // First its address (about 3 s): our own reader then starts as soon as YouTube allows it. yt-dlp does all of it by
            // itself too, but sleeps through that pause; it is asked only when no address was to be had.
            let src = match resolved(&next.id) {
                Some((url, size, opus)) => Source::Remote { url, size, opus, cache_to: Some(cached_file(&next.id)) },
                None if asked != next.id => { asked = next.id.clone(); warm_inner(&next.id, true); soon = true; continue }
                None if RESOLVING.lock().contains(&next.id) => { soon = true; continue }
                None => Source::YtDlp { video_id: next.id.clone(), economy: settings.economy, cache_to: Some(cached_file(&next.id)) },
            };
            let _ = std::fs::create_dir_all(cached_file("x").parent().unwrap());
            let _ = engine().tx.send(Cmd::Preload { id: next.id.clone(), src, end_ms, fade_ms: fade });
            *PRELOADED.lock() = Some((next.id.clone(), fade));
        }
    }
}

/// The engine moved on to the preloaded song by itself (crossfade / gapless): follow it in the queue.
/// The engine went on to the song `id` by itself: that one is shown now.
fn on_advanced(id: &str) {
    USER_PICKED.store(false, SeqCst);
    *PRELOADED.lock() = None;
    let s = state();
    let i = s.queue.iter().enumerate().skip(s.index + 1).find(|(_, x)| x.id == id).map(|(i, _)| i).or_else(|| s.queue.iter().position(|x| x.id == id));
    // Taken out of the queue a moment ago: what is really next plays instead.
    let Some(i) = i else { return spawn(async { next_inner(false).await }) };
    GEN.fetch_add(1, SeqCst);
    STATE.send_modify(|st| { st.index = i; st.playing = true; st.error = None });
    if let Some(song) = state().current().cloned() { begin(&song) }
}

/// Equalizer for what plays now: the song's own setting, else the global one (if on).
pub fn apply_eq() {
    let st = crate::settings::get();
    let id = state().current().map(|s| s.id.clone()).unwrap_or_default();
    let gains = st.eq_songs.get(&id).copied().or(if st.eq_on { Some(st.eq_gains) } else { None });
    shared().set_eq(gains);
}

/// Bookkeeping when a song starts being heard: history, statistics, media widget, saved queue, equalizer.
fn begin(song: &Song) {
    crate::db::add_history(song);
    if let Some((row, _)) = PLAY_ROW.lock().take() { crate::db::update_play(row, LISTENED.swap(0, SeqCst) as i64) }
    LISTENED.store(0, SeqCst);
    LAST_POS.store(shared().position_ms(), SeqCst);
    *PLAY_ROW.lock() = crate::db::start_play(song).map(|r| (r, song.id.clone()));
    if RETRIED.lock().as_deref() != Some(song.id.as_str()) { *RETRIED.lock() = None }
    apply_eq();
    update_controls();
    persist_queue();
    // Songs from search suggestions and some shelves come without a length: look it up, or the
    // progress bar, crossfade and media widget have nothing to work with.
    if song.duration.is_none() {
        let id = song.id.clone();
        spawn(async move {
            let Ok(full) = crate::yt::track(&id).await else { return };
            // Lists (history, liked, playlists) show it from now on too.
            crate::db::complete_song(&full); crate::db::bump();
            let Some(d) = full.duration else { return };
            STATE.send_modify(|s| for x in Arc::make_mut(&mut s.queue).iter_mut().filter(|x| x.id == id) {
                x.duration = Some(d);
                if x.thumbnail.is_none() { x.thumbnail = full.thumbnail.clone() }
                if x.album.is_none() { x.album = full.album.clone() }
            });
            *META_SENT.lock() = Default::default();
            update_controls();
            persist_queue();
        });
    }
}

// ---------- system media controls (MPRIS on Linux) ----------
pub fn init_media_keys(hwnd: Option<*mut std::ffi::c_void>) {
    use souvlaki::{MediaControlEvent, MediaControls, PlatformConfig};
    let cfg = PlatformConfig { dbus_name: "privacy_music", display_name: "Privacy Music", hwnd };
    let Ok(mut c) = MediaControls::new(cfg) else { return };
    let _ = c.attach(move |e| match e {
        MediaControlEvent::Play => set_playing(true),
        MediaControlEvent::Pause => set_playing(false),
        MediaControlEvent::Toggle => toggle(),
        MediaControlEvent::Next => next(),
        MediaControlEvent::Previous => previous(),
        MediaControlEvent::Stop => set_playing(false),
        MediaControlEvent::SetPosition(p) => seek(p.0.as_millis() as u64),
        MediaControlEvent::Raise => crate::instance::SHOW.store(true, SeqCst),
        _ => {}
    });
    let _ = CONTROLS.set(Mutex::new(c));
}

/// What the system media widget last got (song id, cover file): metadata is sent only when it changes.
static META_SENT: Lazy<Mutex<(String, Option<String>)>> = Lazy::new(Default::default);

/// The cover as a local file for the system media widget (Windows flyout, MPRIS). It is fetched through our own
/// firewall + image cache, so Windows / the desktop never contact Google for it.
fn cover_file(song: &Song) -> Option<std::path::PathBuf> {
    use sha2::Digest;
    let url = crate::yt::resize(song.thumbnail.as_deref()?, 544);
    Some(crate::settings::cache_dir().join("art").join(format!("{:x}.jpg", sha2::Sha256::digest(url.as_bytes()))))
}
fn fetch_cover(song: Song) {
    spawn(async move {
        let (Some(path), Some(thumb)) = (cover_file(&song), song.thumbnail.clone()) else { return };
        let url = crate::yt::resize(&thumb, 544);
        if let Some((bytes, _)) = crate::image(&urlencoding::encode(&url)).await {
            let _ = std::fs::create_dir_all(path.parent().unwrap());
            if std::fs::write(&path, bytes).is_ok() { update_controls() }
        }
    });
}

fn update_controls() {
    let Some(c) = CONTROLS.get() else { return };
    let s = state();
    let mut c = c.lock();
    if let Some(song) = s.current() {
        let file = cover_file(song).filter(|p| p.exists());
        let cover = file.map(|p| format!("file://{}", p.display()));
        let key = (song.id.clone(), cover.clone());
        if *META_SENT.lock() != key {
            let artist = song.artist_text();
            let _ = c.set_metadata(souvlaki::MediaMetadata {
                title: Some(&song.title), artist: Some(&artist), album: song.album.as_ref().map(|a| a.name.as_str()),
                cover_url: cover.as_deref(), duration: song.duration.map(|d| std::time::Duration::from_secs(d as u64)),
            });
            if cover.is_none() && META_SENT.lock().0 != song.id { fetch_cover(song.clone()) }
            *META_SENT.lock() = key;
        }
    }
    let progress = Some(souvlaki::MediaPosition(std::time::Duration::from_millis(shared().position_ms())));
    let _ = c.set_playback(if s.current().is_none() { souvlaki::MediaPlayback::Stopped } else if s.playing { souvlaki::MediaPlayback::Playing { progress } } else { souvlaki::MediaPlayback::Paused { progress } });
}

// ---------- loading ----------
// ---------- stream addresses resolved ahead (instant start) ----------
// Asking YouTube for a song's stream address takes yt-dlp ~3 s (more on Windows). Done while the pointer rests on
// a song (or the button is being pressed), the click then starts the sound at once. Addresses expire after a few
// hours, so they are kept for 2 h and forgotten after any playback error.
struct Resolved { url: String, size: u64, opus: bool, at: std::time::Instant }
static RESOLVED: Lazy<Mutex<std::collections::HashMap<String, Resolved>>> = Lazy::new(Default::default);
static RESOLVING: Lazy<Mutex<std::collections::HashSet<String>>> = Lazy::new(Default::default);
/// Speculative look-ups in progress (pointer resting on a song), oldest first: a newer one replaces the oldest, so
/// the song the pointer is on now is always being prepared.
static SPECULATIVE: Lazy<Mutex<std::collections::VecDeque<(String, tokio::task::AbortHandle)>>> = Lazy::new(Default::default);

fn resolved(id: &str) -> Option<(String, u64, bool)> {
    let mut m = RESOLVED.lock();
    match m.get(id) {
        Some(r) if r.at.elapsed() < std::time::Duration::from_secs(7200) => Some((r.url.clone(), r.size, r.opus)),
        Some(_) => { m.remove(id); None }
        None => None,
    }
}
fn forget_resolved(id: &str) { RESOLVED.lock().remove(id); }

/// Look-ups that failed one after another, and when the last one did. YouTube refuses for a while an address that asks too much:
/// then only what is really wanted is asked for, nothing ahead, or the wait would only grow.
static REFUSED: Lazy<Mutex<(u32, Option<std::time::Instant>)>> = Lazy::new(Default::default);
fn refused() -> bool { let r = REFUSED.lock(); r.0 >= 2 && r.1.is_some_and(|t| t.elapsed() < std::time::Duration::from_secs(300)) }

/// Starts resolving a song's stream address in the background (no-op if known, in progress, offline or a file).
pub fn warm(id: &str) { if !refused() { warm_inner(id, false) } }
fn warm_inner(id: &str, now: bool) {
    if id.is_empty() || id.starts_with("file:") || crate::settings::get().offline || resolved(id).is_some()
        || crate::db::download_path(id).is_some() || cached_file(id).exists() { return }
    {
        let mut r = RESOLVING.lock();
        if r.contains(id) {
            // Already on its way: if it is now needed for real, it must not be replaced by a newer hover.
            if now { SPECULATIVE.lock().retain(|(x, _)| x != id) }
            return;
        }
        // At most two speculative look-ups at a time (the oldest gives way); the song actually played always gets one.
        if !now {
            let mut spec = SPECULATIVE.lock();
            while spec.len() >= 2 { if let Some((old, h)) = spec.pop_front() { h.abort(); r.remove(&old); } }
        }
        r.insert(id.to_string());
    }
    let id = id.to_string();
    let economy = crate::settings::get().economy;
    let Some(rt) = RT.get() else { RESOLVING.lock().remove(&id); return };
    let task_id = id.clone();
    let task = rt.spawn(async move {
        let id = task_id;
        let mut args = crate::audio::ytdlp_args(&id, economy);
        args.splice(0..0, ["--simulate".to_string(), "--print".to_string(), "%(acodec)s %(filesize,filesize_approx)s %(url)s".to_string()]);
        // kill_on_drop: a look-up that gave way ends its yt-dlp at once.
        let out = crate::sys::tokio_command("yt-dlp").args(&args).stdin(std::process::Stdio::null()).stderr(std::process::Stdio::null()).kill_on_drop(true).output().await;
        let good = out.as_ref().is_ok_and(|o| o.status.success());
        { let mut r = REFUSED.lock(); *r = if good { (0, None) } else { (r.0 + 1, Some(std::time::Instant::now())) }; }
        if let Some(o) = out.ok().filter(|_| good) {
            let line = String::from_utf8_lossy(&o.stdout).lines().last().unwrap_or("").to_string();
            let mut it = line.splitn(3, ' ');
            if let (Some(codec), Some(size), Some(url)) = (it.next(), it.next(), it.next()) {
                let size = size.parse::<f64>().unwrap_or(0.0) as u64;
                // Only an exact size works for the ranged reader (an estimate would cut the end or overrun).
                if url.starts_with("https://") && size > 0 {
                    RESOLVED.lock().insert(id.clone(), Resolved { url: url.to_string(), size, opus: codec.contains("opus"), at: std::time::Instant::now() });
                }
            }
        }
        RESOLVING.lock().remove(&id);
        SPECULATIVE.lock().retain(|(x, _)| *x != id);
    });
    if !now { SPECULATIVE.lock().push_back((id, task.abort_handle())) }
}

/// The stream address for `id`: known already, or resolved now. YouTube makes every new address wait out a few
/// seconds (an "ad" pause) before it serves it; yt-dlp sleeps a fixed 5 s for that, while our reader asks again every
/// 0.3 s and starts as soon as it is allowed (and an address resolved while the pointer rested on the song has
/// usually waited it out already, so it starts at once).
async fn resolved_soon(id: &str) -> Option<(String, u64, bool)> {
    if let Some(r) = resolved(id) { return Some(r) }
    warm_inner(id, true);
    for _ in 0..400 { // up to 12 s
        if let Some(r) = resolved(id) { return Some(r) }
        if !RESOLVING.lock().contains(id) { return None }
        tokio::time::sleep(std::time::Duration::from_millis(30)).await;
    }
    None
}

fn cached_file(id: &str) -> std::path::PathBuf { crate::settings::cache_dir().join("audio").join(format!("{id}.audio")) }

/// The whole song as a file on this computer: downloaded, cached while it played, or the user's own. None: not here (yet).
pub fn sound_file(id: &str) -> Option<std::path::PathBuf> {
    if let Some(own) = id.strip_prefix("file:") { return Some(std::path::PathBuf::from(own)).filter(|p| p.exists()) }
    let file = crate::db::download_path(id).map(std::path::PathBuf::from).filter(|p| p.exists()).unwrap_or_else(|| cached_file(id));
    // A file that is still being written is left for the next look.
    (file.metadata().ok()?.modified().ok()?.elapsed().unwrap_or_default().as_millis() >= 1200).then_some(file)
}

/// Bars in the time line.
pub const WAVE: usize = 88;
/// The outline of a song for the time line, once its sound is on this computer (downloaded, or cached while it played).
/// Worked out once per song and kept in the cache. None: not here yet.
pub async fn wave(id: &str) -> Option<Vec<u8>> {
    use sha2::Digest;
    let dir = crate::settings::cache_dir().join("waves");
    let store = dir.join(format!("{:x}", sha2::Sha256::digest(id.as_bytes())));
    if let Ok(w) = tokio::fs::read(&store).await { if w.len() == WAVE { return Some(w) } }
    let file = sound_file(id)?;
    let w = tokio::task::spawn_blocking(move || audio::waveform(file, WAVE)).await.ok()?.ok()?;
    let _ = tokio::fs::create_dir_all(&dir).await;
    let _ = tokio::fs::write(&store, &w).await;
    Some(w)
}

/// A click on the progress bar while the song was still starting.
static PENDING_SEEK: Lazy<Mutex<Option<u64>>> = Lazy::new(Default::default);

async fn load(start_ms: u64) { load_inner(start_ms, false).await }
/// The same song once more (the engine had let go of it): it counts as begun already.
async fn load_again(start_ms: u64) { load_inner(start_ms, true).await }
async fn load_inner(start_ms: u64, again: bool) {
    let gen = GEN.fetch_add(1, SeqCst) + 1;
    *PENDING_SEEK.lock() = None;
    *RESUME.lock() = None;
    let Some(song) = state().current().cloned() else { return };
    STATE.send_modify(|s| { s.playing = true; s.error = None });
    shared().paused.store(false, Relaxed);
    shared().buffering.store(true, Relaxed);
    // Opened ahead as the next song? Then the engine goes on to it at once. Any other load replaces what was prepared there.
    let ahead = PRELOADED.lock().take().is_some_and(|(id, _)| id == song.id) && start_ms == 0 && !again;
    let retry = RETRIED.lock().as_deref() == Some(song.id.as_str()) && PLAY_ROW.lock().as_ref().map(|r| r.1 == song.id).unwrap_or(false);
    if retry || again { apply_eq() } else { begin(&song) }
    if ahead { let _ = engine().tx.send(Cmd::Go(song.id.clone())); return }
    let source = if let Some(p) = crate::db::download_path(&song.id) { Source::File(p.into()) }
        else if cached_file(&song.id).exists() { Source::File(cached_file(&song.id)) }
        else {
            let _ = std::fs::create_dir_all(cached_file("x").parent().unwrap());
            if crate::settings::get().offline {
                let _ = engine().tx.send(Cmd::Quiet { loading: false });
                STATE.send_modify(|s| { s.error = Some(crate::tr!("Офлайн-режим: мережу вимкнено в налаштуваннях приватності")); s.playing = false });
                return;
            }
            // Looking it up takes a few seconds: the song before falls silent now, not when this one starts.
            if resolved(&song.id).is_none() { let _ = engine().tx.send(Cmd::Quiet { loading: true }); }
            match resolved_soon(&song.id).await {
                Some((url, size, opus)) => Source::Remote { url, size, opus, cache_to: Some(cached_file(&song.id)) },
                None => Source::YtDlp { video_id: song.id.clone(), economy: crate::settings::get().economy, cache_to: Some(cached_file(&song.id)) },
            }
        };
    if GEN.load(SeqCst) != gen { return } // the user already moved on
    let start_ms = PENDING_SEEK.lock().take().unwrap_or(start_ms);
    let _ = engine().tx.send(Cmd::Load(source, start_ms));
}

async fn on_ended() {
    USER_PICKED.store(false, SeqCst);
    let s = state();
    if s.repeat == 2 { spawn(load(0)); return }
    next_inner(false).await;
}

async fn next_inner(_after_error: bool) {
    let s = state();
    if s.index + 1 < s.queue.len() {
        STATE.send_modify(|s| s.index += 1);
        load(0).await;
    } else if s.repeat == 1 && !s.queue.is_empty() {
        STATE.send_modify(|s| s.index = 0);
        load(0).await;
    } else if crate::settings::get().autoplay {
        // Autoplay: continue with YouTube Music's radio for the last song (what the original app does).
        if let Some(last) = s.current().cloned() {
            if let Ok(radio) = crate::yt::radio(&last.id).await {
                let known: std::collections::HashSet<String> = state().queue.iter().map(|x| x.id.clone()).collect();
                let more: Vec<Song> = radio.into_iter().filter(|x| !known.contains(&x.id) && !crate::db::is_disliked(&x.id)).collect();
                if !more.is_empty() {
                    STATE.send_modify(|s| { Arc::make_mut(&mut s.queue).extend(more); s.index += 1 });
                    load(0).await;
                    return;
                }
            }
        }
        STATE.send_modify(|s| s.playing = false);
    } else { STATE.send_modify(|s| s.playing = false) }
}

// ---------- public controls (callable from the UI thread) ----------
pub fn play_queue(songs: Vec<Song>, start: usize, title: Option<String>, shuffled: bool) {
    picked();
    if songs.is_empty() { return }
    crate::audio::timing("click");
    let mut songs = songs;
    let mut start = start.min(songs.len() - 1);
    *ORIGINAL.lock() = None;
    if shuffled {
        *ORIGINAL.lock() = Some(Arc::new(songs.clone()));
        songs.shuffle(&mut rand::rng());
        start = 0;
    }
    STATE.send_modify(|s| { s.queue = Arc::new(songs); s.index = start; s.title = title; s.shuffle = shuffled });
    spawn(load(0));
}

/// Continues a queue that was playing on another device (hand-off): same song, same position.
pub fn play_queue_at(songs: Vec<Song>, index: usize, pos_ms: u64, title: Option<String>, playing: bool) {
    picked();
    if songs.is_empty() { return }
    let index = index.min(songs.len() - 1);
    *ORIGINAL.lock() = None;
    STATE.send_modify(|s| { s.queue = Arc::new(songs); s.index = index; s.title = title; s.shuffle = false; s.playing = false });
    if playing { spawn(load(pos_ms)) } else { *RESUME.lock() = Some(pos_ms); shared().stand_at(pos_ms); persist_queue() }
}

/// One song + its radio after it (what tapping a song does in YouTube Music).
pub fn play_song(song: Song) {
    let title = crate::tr!("Радіо: {0}", song.title);
    play_queue(vec![song.clone()], 0, Some(title), false);
    spawn(async move {
        if let Ok(radio) = crate::yt::radio(&song.id).await {
            STATE.send_modify(|s| {
                if s.queue.first().map(|x| x.id == song.id).unwrap_or(false) && s.queue.len() == 1 {
                    Arc::make_mut(&mut s.queue).extend(radio.into_iter().filter(|x| x.id != song.id));
                }
            });
        }
    });
}

pub fn play_radio_playlist(id: String, title: String) {
    spawn(async move { if let Ok(songs) = crate::yt::radio_playlist(&id).await { play_queue(songs, 0, Some(title), false) } });
}

pub fn play_next(songs: Vec<Song>) {
    if state().queue.is_empty() { return play_queue(songs, 0, None, false) }
    STATE.send_modify(|s| { let at = s.index + 1; Arc::make_mut(&mut s.queue).splice(at..at, songs); });
    persist_queue();
}
pub fn add_to_queue(songs: Vec<Song>) {
    if state().queue.is_empty() { return play_queue(songs, 0, None, false) }
    STATE.send_modify(|s| Arc::make_mut(&mut s.queue).extend(songs));
    persist_queue();
}
pub fn remove_at(i: usize) {
    let s = state();
    if i == s.index || i >= s.queue.len() { return }
    STATE.send_modify(|s| { Arc::make_mut(&mut s.queue).remove(i); if i < s.index { s.index -= 1 } });
    persist_queue();
}
pub fn clear_upcoming() { STATE.send_modify(|s| { let keep = s.index + 1; Arc::make_mut(&mut s.queue).truncate(keep) }); persist_queue() }
pub fn skip_to(i: usize) { if i < state().queue.len() { picked(); STATE.send_modify(|s| s.index = i); spawn(load(0)) } }
pub fn move_item(from: usize, to: usize) {
    STATE.send_modify(|s| {
        if from >= s.queue.len() || to >= s.queue.len() { return }
        let q = Arc::make_mut(&mut s.queue);
        let x = q.remove(from); q.insert(to, x);
        if s.index == from { s.index = to } else if from < s.index && to >= s.index { s.index -= 1 } else if from > s.index && to <= s.index { s.index += 1 }
    });
}

pub fn toggle() { set_playing(!state().playing) }
pub fn set_playing(on: bool) {
    let s = state();
    if s.current().is_none() { return }
    if on && !shared().loaded.load(Relaxed) && !shared().buffering.load(Relaxed) {
        // Nothing loaded (restored queue, or the track ended): start it.
        let pos = RESUME.lock().take().unwrap_or(0);
        STATE.send_modify(|s| s.playing = true);
        spawn(load(pos));
        return;
    }
    shared().paused.store(!on, Relaxed);
    let _ = engine().tx.send(Cmd::Pause(!on));
    STATE.send_modify(|s| s.playing = on);
    update_controls();
}
pub fn next() { picked(); spawn(async { let s = state(); if s.index + 1 < s.queue.len() || s.repeat == 1 || crate::settings::get().autoplay { next_inner(false).await } }) }
pub fn previous() {
    picked();
    if shared().position_ms() > 3000 || state().index == 0 { seek(0); return }
    STATE.send_modify(|s| s.index -= 1);
    spawn(load(0));
}
pub fn seek(ms: u64) {
    // Nothing is loaded yet (the queue of last time): it will start there.
    if !shared().loaded.load(Relaxed) && !shared().buffering.load(Relaxed) { *RESUME.lock() = Some(ms); shared().stand_at(ms); return }
    // Still being looked up: remembered for the start. (Opening already: the engine takes the place itself.)
    if !shared().loaded.load(Relaxed) && shared().buffering.load(Relaxed) { *PENDING_SEEK.lock() = Some(ms) }
    let _ = engine().tx.send(Cmd::Seek(ms));
    update_controls()
}
/// The user picked another output device in Settings ("" = follow the system).
pub fn set_output(name: String) { crate::settings::update(|s| s.audio_device = name); let _ = engine().tx.send(Cmd::Device); }
pub fn set_mono(on: bool) { shared().mono.store(on, Relaxed); crate::settings::update(|s| s.mono = on) }
pub fn set_volume(v: f32) {
    shared().set_volume(v);
    // A level above silence is what "unmute" returns to later.
    crate::settings::update(|s| { s.volume = v; if v > 0.01 { s.volume_unmute = v } })
}
/// The speaker button: silence, or back to the level it had before.
pub fn toggle_mute() {
    let s = crate::settings::get();
    set_volume(if s.volume > 0.001 { 0.0 } else { s.volume_unmute.clamp(0.05, if s.volume_boost { 1.5 } else { 1.0 }) });
}

pub fn toggle_shuffle() {
    let s = state();
    if !s.shuffle {
        // Physically shuffle what comes after the current song, so "Up next" shows the real order.
        *ORIGINAL.lock() = Some(s.queue.clone());
        STATE.send_modify(|st| { let at = st.index + 1; if let Some(rest) = Arc::make_mut(&mut st.queue).get_mut(at..) { rest.shuffle(&mut rand::rng()) } st.shuffle = true });
    } else {
        let orig = ORIGINAL.lock().take();
        STATE.send_modify(|st| {
            st.shuffle = false;
            if let (Some(orig), Some(cur)) = (orig, st.current().cloned()) {
                let known: std::collections::HashSet<&str> = orig.iter().map(|o| o.id.as_str()).collect();
                let extra: Vec<Song> = st.queue.iter().filter(|x| !known.contains(x.id.as_str())).cloned().collect();
                let mut q = orig.to_vec(); q.extend(extra);
                st.index = q.iter().position(|x| x.id == cur.id).unwrap_or(0);
                st.queue = Arc::new(q);
            }
        });
    }
    persist_queue();
}
pub fn cycle_repeat() { STATE.send_modify(|s| s.repeat = (s.repeat + 1) % 3) }

pub fn start_radio(song: Song) { play_song(song) }

// ---------- queue persistence ----------
static RESUME: Lazy<Mutex<Option<u64>>> = Lazy::new(|| Mutex::new(None));
fn queue_file() -> std::path::PathBuf { crate::settings::data_dir().join("queue.json") }
fn place_file() -> std::path::PathBuf { crate::settings::data_dir().join("queue-place.json") }
pub fn persist_queue() {
    if !crate::settings::get().persist_queue { forget_queue_file(); return }
    // Called every 10 s: the songs are written only when they changed, the place in them goes to a tiny file of its own.
    static SAVED: Lazy<Mutex<Option<Arc<Vec<Song>>>>> = Lazy::new(Default::default);
    static PLACE: Lazy<Mutex<String>> = Lazy::new(Default::default);
    let s = state();
    let mut saved = SAVED.lock();
    let same = saved.as_ref().is_some_and(|q| Arc::ptr_eq(q, &s.queue)) && queue_file().exists();
    let place = serde_json::json!({ "id": s.current().map(|c| c.id.as_str()), "index": s.index, "title": s.title, "pos": shared().position_ms() }).to_string();
    if !same {
        let v = serde_json::json!({ "queue": &*s.queue, "index": s.index, "title": s.title, "pos": shared().position_ms() });
        if std::fs::write(queue_file(), v.to_string()).is_ok() { *saved = Some(s.queue.clone()) }
    }
    let mut last = PLACE.lock();
    if (!same || *last != place) && std::fs::write(place_file(), &place).is_ok() { *last = place }
}
/// Song and position in the saved queue, if they belong to it (an older version writes only the queue file).
fn saved_place(queue: &[Song], place: &str) -> Option<(usize, u64)> {
    let p: serde_json::Value = serde_json::from_str(place).ok()?;
    let i = p["index"].as_u64()? as usize;
    (queue.get(i)?.id == p["id"].as_str()?).then(|| (i, p["pos"].as_u64().unwrap_or(0)))
}
fn restore_queue() {
    if !crate::settings::get().persist_queue { return }
    let Ok(t) = std::fs::read_to_string(queue_file()) else { return };
    let Ok(v) = serde_json::from_str::<serde_json::Value>(&t) else { return };
    let queue: Vec<Song> = serde_json::from_value(v["queue"].clone()).unwrap_or_default();
    if queue.is_empty() { return }
    // The place file is newer than the queue file, unless an older version of the app wrote the queue since.
    let newer = |a: std::path::PathBuf, b: std::path::PathBuf| Some(a.metadata().ok()?.modified().ok()? >= b.metadata().ok()?.modified().ok()?);
    let place = std::fs::read_to_string(place_file()).ok().filter(|_| newer(place_file(), queue_file()) == Some(true)).and_then(|p| saved_place(&queue, &p));
    let (index, pos) = place.unwrap_or(((v["index"].as_u64().unwrap_or(0) as usize).min(queue.len() - 1), v["pos"].as_u64().unwrap_or(0)));
    *RESUME.lock() = Some(pos);
    shared().stand_at(pos);
    // The song it stopped at is likely to be played first: its address is looked up as soon as the window has settled.
    let first = queue[index].id.clone();
    STATE.send_modify(|s| { s.index = index; s.queue = Arc::new(queue); s.title = v["title"].as_str().map(String::from); s.playing = false });
    spawn(async move { tokio::time::sleep(std::time::Duration::from_millis(1500)).await; warm(&first) });
}
pub fn forget_queue_file() { let _ = std::fs::remove_file(queue_file()); let _ = std::fs::remove_file(place_file()); }

/// Once a second: MPRIS shows the right position.
fn tick() {
    // Paused: nothing moves, so the desktop is not woken every second for the same position.
    static LAST: Lazy<Mutex<Option<(bool, u64, usize)>>> = Lazy::new(Default::default);
    let now = { let s = STATE.borrow(); (s.playing, shared().position_ms(), s.index) };
    if LAST.lock().replace(now) != Some(now) { update_controls() }
}
/// Stores the listened time of what plays now (before quitting).
pub fn save_play() { if let Some((row, _)) = PLAY_ROW.lock().clone() { crate::db::update_play(row, LISTENED.load(SeqCst) as i64) } }

/// Songs saved without a length (e.g. from search suggestions) get it looked up in the background, a few at a time,
/// so every row of a list shows its duration. Each song is asked about once per run.
pub fn fill_durations(songs: &[Song]) {
    static ASKED: Lazy<Mutex<std::collections::HashSet<String>>> = Lazy::new(Default::default);
    if crate::settings::get().offline { return }
    let todo: Vec<String> = {
        let mut a = ASKED.lock();
        songs.iter().filter(|s| s.duration.is_none() && !s.id.starts_with("file:")).map(|s| s.id.clone()).filter(|id| a.insert(id.clone())).take(20).collect()
    };
    if todo.is_empty() { return }
    spawn(async move {
        for id in todo {
            if let Ok(full) = crate::yt::track(&id).await { crate::db::complete_song(&full) }
            tokio::time::sleep(std::time::Duration::from_millis(300)).await;
        }
        crate::db::bump();
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    fn song(id: &str) -> Song { Song { id: id.into(), title: id.into(), artists: vec![], album: None, duration: None, thumbnail: None } }
    #[test]
    fn place_belongs_to_the_queue() {
        let q = [song("a"), song("b")];
        assert_eq!(saved_place(&q, r#"{"id":"b","index":1,"pos":42000,"title":null}"#), Some((1, 42000)));
        assert_eq!(saved_place(&q, r#"{"id":"b","index":0,"pos":42000}"#), None, "another queue was saved since");
        assert_eq!(saved_place(&q, r#"{"id":"b","index":9,"pos":1}"#), None);
        assert_eq!(saved_place(&q, "broken"), None);
    }
}
