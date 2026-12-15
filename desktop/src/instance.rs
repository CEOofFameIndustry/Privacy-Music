//! One copy of the app at a time. The first one listens on a fixed local port (127.0.0.1 only); starting the app
//! again just asks it to show its window and exits, so there is never a second window or a second tray icon.
//! Started with a shared playlist's address (`privacymusic://playlist?d=…`, from the playlist page), it hands that
//! address over too.
use std::io::{Read, Write};
use std::net::{SocketAddr, TcpListener, TcpStream};
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Duration;

const PORT: u16 = 47718;
const HELLO: &[u8] = b"privacy-music:show\n";
const OPEN: &str = "privacy-music:open ";
const REPLY: &[u8] = b"privacy-music:ok\n";
/// Set when another start asked for the window; the UI shows it and clears the flag.
pub static SHOW: AtomicBool = AtomicBool::new(false);
/// A playlist address to open (given at start, or handed over by another start).
static LINK: parking_lot::Mutex<Option<String>> = parking_lot::Mutex::new(None);
pub fn set_link(l: String) { *LINK.lock() = Some(l) }
pub fn take_link() -> Option<String> { LINK.lock().take() }

fn addr() -> SocketAddr { SocketAddr::from(([127, 0, 0, 1], PORT)) }

/// True if a running copy took over (this one should exit).
pub fn forward_to_running(link: Option<&str>) -> bool {
    if std::env::var_os("PM_MULTI").is_some() { return false } // tests run several copies side by side
    let Ok(mut s) = TcpStream::connect_timeout(&addr(), Duration::from_millis(300)) else { return false };
    let _ = s.set_read_timeout(Some(Duration::from_millis(1500)));
    let msg = match link { Some(l) => format!("{OPEN}{}\n", l.trim()).into_bytes(), None => HELLO.to_vec() };
    if s.write_all(&msg).is_err() { return false }
    let mut buf = [0u8; 32];
    let n = s.read(&mut buf).unwrap_or(0);
    &buf[..n] == REPLY
}

pub fn listen() {
    if std::env::var_os("PM_MULTI").is_some() { return }
    let Ok(l) = TcpListener::bind(addr()) else { return };
    std::thread::spawn(move || {
        for mut c in l.incoming().flatten() {
            let _ = c.set_read_timeout(Some(Duration::from_millis(1000)));
            // One line: "show", or "open <address>" (a playlist link is a few KB at most).
            let mut buf = Vec::new();
            let mut chunk = [0u8; 4096];
            while buf.len() < 16 << 10 && !buf.ends_with(b"\n") {
                match c.read(&mut chunk) { Ok(0) | Err(_) => break, Ok(n) => buf.extend_from_slice(&chunk[..n]) }
            }
            if buf == HELLO { let _ = c.write_all(REPLY); SHOW.store(true, Ordering::Relaxed); }
            else if let Some(link) = std::str::from_utf8(&buf).ok().and_then(|t| t.strip_prefix(OPEN)) {
                let _ = c.write_all(REPLY);
                set_link(link.trim().to_string());
                SHOW.store(true, Ordering::Relaxed);
            }
        }
    });
}

pub fn take_show() -> bool { SHOW.swap(false, Ordering::Relaxed) }
