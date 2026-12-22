//! A small local log for finding freezes and crashes: data_dir/diagnostics.log. Nothing in it is ever sent anywhere;
//! it holds the app's version, crashes (with their cause) and moments when the window or the sound stopped answering.
use std::io::Write;
use std::sync::atomic::{AtomicU64, Ordering::Relaxed};
use std::time::Duration;

static UI_BEAT: AtomicU64 = AtomicU64::new(0);
static AUDIO_BEAT: AtomicU64 = AtomicU64::new(0);
const MAX_BYTES: u64 = 256 << 10;

fn now_ms() -> u64 { std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_millis() as u64) }
fn file() -> std::path::PathBuf { crate::settings::data_dir().join("diagnostics.log") }

/// The lines after the middle. The middle byte may fall inside a letter (song titles in Cyrillic), so it moves on to
/// the next whole one: slicing there panicked, and this also runs inside the panic handler.
fn newer_half(t: &str) -> &str {
    let mid = (t.len() / 2..=t.len()).find(|&i| t.is_char_boundary(i)).unwrap_or(t.len());
    t[mid..].split_once('\n').map_or("", |x| x.1)
}

/// Appends one line (the file is kept under 256 KB: the older half is dropped).
pub fn log(msg: &str) {
    let path = file();
    if std::fs::metadata(&path).map_or(0, |m| m.len()) > MAX_BYTES {
        if let Ok(t) = std::fs::read_to_string(&path) { let _ = std::fs::write(&path, newer_half(&t)); }
    }
    let line = format!("{} {msg}\n", chrono::Local::now().format("%Y-%m-%d %H:%M:%S"));
    if let Ok(mut f) = std::fs::OpenOptions::new().create(true).append(true).open(&path) { let _ = f.write_all(line.as_bytes()); }
}

/// The window's 250 ms loop is alive.
pub fn ui_beat() { UI_BEAT.store(now_ms(), Relaxed) }
/// The audio engine's loop is alive.
pub fn audio_beat() { AUDIO_BEAT.store(now_ms(), Relaxed) }

pub fn init() {
    log(&format!("start: Privacy Music {} ({}, {}; gpu={}, scale={}%)", env!("CARGO_PKG_VERSION"), std::env::consts::OS,
        std::env::var("XDG_SESSION_TYPE").unwrap_or_default(), crate::settings::get().gpu, crate::settings::get().ui_scale));
    // Crashes: what and where (the default message still goes to the terminal).
    let prev = std::panic::take_hook();
    std::panic::set_hook(Box::new(move |info| {
        let t = std::thread::current();
        log(&format!("crash in thread '{}': {info}", t.name().unwrap_or("?")));
        prev(info)
    }));
    // Freezes: a beat older than 3 s means that part stopped answering; logged once, then again when it recovers.
    std::thread::Builder::new().name("watchdog".into()).spawn(|| {
        let (mut ui_stuck, mut audio_stuck) = (0u64, 0u64);
        let mut last_check = now_ms();
        loop {
            std::thread::sleep(Duration::from_secs(1));
            let now = now_ms();
            // The computer slept (this loop itself was stopped): not a freeze.
            if now.saturating_sub(last_check) > 3000 { last_check = now; ui_stuck = 0; audio_stuck = 0; UI_BEAT.store(now, Relaxed); AUDIO_BEAT.store(now, Relaxed); continue }
            last_check = now;
            let what = || { let s = crate::playback::state(); format!("{} '{}'", if s.playing { "playing" } else { "paused" }, s.current().map(|x| x.title.as_str()).unwrap_or("-")) };
            for (beat, stuck, name) in [(&UI_BEAT, &mut ui_stuck, "window"), (&AUDIO_BEAT, &mut audio_stuck, "audio engine")] {
                let last = beat.load(Relaxed);
                if last == 0 { continue }
                let age = now.saturating_sub(last);
                if age > 3000 && *stuck == 0 { *stuck = last; log(&format!("{name} not answering for {} s ({})", age / 1000, what())) }
                else if age <= 3000 && *stuck != 0 { log(&format!("{name} answering again after {:.1} s", (last - *stuck) as f64 / 1000.0)); *stuck = 0 }
            }
        }
    }).ok();
}

#[cfg(test)]
mod tests {
    #[test]
    fn halves_cyrillic_logs() {
        assert_eq!(super::newer_half("aї\nb\n"), "b\n");
        for n in 1..9 { let t = format!("{}\nкінець", "ї".repeat(n)); super::newer_half(&t); super::newer_half(&format!("x{t}")); }
    }
}
