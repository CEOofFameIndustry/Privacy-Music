//! Sharing a playlist so it arrives as a playlist (same formats as the phone, app/.../data/PlaylistShare.kt):
//! - a link `https://ceooffameindustry.github.io/Privacy-Music/p/#1.<data>`: the project's own page (docs/p/index.html,
//!   GitHub Pages). <data> = the name and the songs (id, title, artist) as raw-deflate JSON in base64url, after "#" so
//!   browsers never send it to a server. The page lists the songs and has "Open in Privacy Music"
//!   (`privacymusic://playlist?d=1.<data>`, registered by the Linux package and opened by the phone app). Links from
//!   older versions (`…&pmlist=…`, `youtube.com/watch_videos?…`) are still read.
//! - a file `<name>.pmplaylist.json` with titles and artists, imported without asking YouTube.
use crate::model::Song;
use serde_json::{json, Value};

fn is_id(s: &str) -> bool { s.len() == 11 && s.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_') }

pub const PAGE: &str = "https://ceooffameindustry.github.io/Privacy-Music/p/#";
/// Longest <data> in a link (~3.9 KB): fits a Telegram message; a longer playlist goes as a file.
const BUDGET: usize = 3800;

fn online(songs: &[Song]) -> Vec<&Song> {
    let mut out: Vec<&Song> = Vec::new();
    for s in songs { if is_id(&s.id) && !out.iter().any(|x| x.id == s.id) { out.push(s) } }
    out
}

fn pack(name: &str, songs: &[&Song]) -> String {
    use base64::Engine as _;
    let rows: Vec<Value> = songs.iter().map(|s| {
        let artists = s.artists.iter().map(|a| a.name.as_str()).collect::<Vec<_>>().join(", ");
        json!([s.id, s.title.chars().take(60).collect::<String>(), artists.chars().take(40).collect::<String>()])
    }).collect();
    let raw = json!({"n": name.chars().take(120).collect::<String>(), "s": rows}).to_string();
    let mut e = flate2::write::DeflateEncoder::new(Vec::new(), flate2::Compression::best());
    let _ = std::io::Write::write_all(&mut e, raw.as_bytes());
    format!("1.{}", base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(e.finish().unwrap_or_default()))
}

/// How many songs fit in one link (all of them, unless the playlist is too long).
fn fitting(list: &[&Song]) -> usize {
    if list.is_empty() || pack("", list).len() <= BUDGET { return list.len() }
    let pad = "x".repeat(40);
    let (mut lo, mut hi) = (1, list.len());
    while lo < hi { let mid = (lo + hi + 1) / 2; if pack(&pad, &list[..mid]).len() <= BUDGET { lo = mid } else { hi = mid - 1 } }
    lo
}
pub fn link_count(songs: &[Song]) -> usize { fitting(&online(songs)) }

pub fn link(name: &str, songs: &[Song]) -> Option<String> {
    let list = online(songs);
    if list.is_empty() { return None }
    Some(format!("{PAGE}{}", pack(name, &list[..fitting(&list)])))
}

/// The songs with the titles a playlist-page link carries (shown and kept if YouTube can't be asked for details).
pub fn link_songs(text: &str) -> Vec<Song> {
    for marker in ["/p/#", "?d=", "&d="] {
        let Some(i) = text.find(marker) else { continue };
        let data: String = text[i + marker.len()..].chars().take_while(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | '_')).collect();
        if let Some(v) = unpack_json(&data) {
            return v["s"].as_array().map(|rows| rows.iter().filter_map(|r| {
                let id = r[0].as_str().filter(|id| is_id(id))?;
                let artist = r[2].as_str().unwrap_or("").trim();
                Some(Song { id: id.to_string(), title: r[1].as_str().unwrap_or(id).to_string(), album: None, duration: None, thumbnail: None,
                    artists: if artist.is_empty() { vec![] } else { vec![crate::model::Ref { name: artist.to_string(), id: None }] } })
            }).collect()).unwrap_or_default();
        }
    }
    Vec::new()
}

fn unpack_json(data: &str) -> Option<Value> {
    use base64::Engine as _;
    use std::io::Read;
    let bytes = base64::engine::general_purpose::URL_SAFE_NO_PAD.decode(data.strip_prefix("1.")?.trim_end_matches('=')).ok()?;
    let mut text = String::new();
    flate2::read::DeflateDecoder::new(&bytes[..]).take(1 << 20).read_to_string(&mut text).ok()?;
    serde_json::from_str(&text).ok()
}

fn unpack(data: &str) -> Option<(String, Vec<String>)> {
    let v = unpack_json(data)?;
    let mut ids: Vec<String> = Vec::new();
    for row in v["s"].as_array()? { if let Some(id) = row[0].as_str() { if is_id(id) && !ids.iter().any(|x| x == id) { ids.push(id.to_string()) } } }
    (!ids.is_empty()).then(|| (v["n"].as_str().unwrap_or("").trim().chars().take(120).collect(), ids))
}

/// (name, video ids) from a shared link anywhere in the text: the playlist page, its privacymusic: address, or an
/// older `pmlist=` / `watch_videos` link.
pub fn parse_link(text: &str) -> Option<(String, Vec<String>)> {
    for marker in ["/p/#", "?d=", "&d="] {
        if let Some(i) = text.find(marker) {
            let data: String = text[i + marker.len()..].chars().take_while(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | '_')).collect();
            if let Some(r) = unpack(&data) { return Some(r) }
        }
    }
    let start = text.find("pmlist=").and_then(|i| text[..i].rfind("http")).or_else(|| text.find("watch_videos?"))?;
    let url = text[start..].split_whitespace().next()?;
    let query = url.split_once('?')?.1;
    let (mut name, mut ids) = (String::new(), Vec::new());
    for kv in query.split('&') {
        let (k, v) = kv.split_once('=').unwrap_or((kv, ""));
        let v = urlencoding::decode(&v.replace('+', " ")).map(|c| c.into_owned()).unwrap_or_default();
        match k {
            "pmlist" | "video_ids" => for id in v.split(',').map(str::trim) { if is_id(id) && !ids.iter().any(|x: &String| x == id) { ids.push(id.to_string()) } },
            "pmtitle" | "title" => name = v.trim().chars().take(120).collect(),
            _ => {}
        }
    }
    (!ids.is_empty()).then_some((name, ids))
}

pub fn file_json(name: &str, description: &str, songs: &[Song]) -> String {
    json!({"pm": "playlist", "v": 1, "name": name, "desc": description,
        "songs": songs.iter().filter(|s| !s.id.starts_with("file:")).map(crate::link::song_to_wire).collect::<Vec<_>>()}).to_string()
}

/// (name, description, songs) from a playlist file.
pub fn parse_file(text: &str) -> Option<(String, String, Vec<Song>)> {
    let v: Value = serde_json::from_str(text).ok()?;
    if v["pm"].as_str() != Some("playlist") { return None }
    let songs = v["songs"].as_array().map(|a| a.iter().filter_map(crate::link::wire_to_song).collect()).unwrap_or_default();
    Some((v["name"].as_str().unwrap_or("").chars().take(120).collect(), v["desc"].as_str().unwrap_or("").chars().take(2000).collect(), songs))
}

/// Titles and artists for songs that came as bare ids (a link), 6 lookups at a time, in the link's order.
pub async fn resolve(ids: Vec<String>) -> Vec<Song> {
    use futures::StreamExt;
    let found: Vec<(usize, Song)> = futures::stream::iter(ids.into_iter().enumerate())
        .map(|(i, id)| async move { crate::yt::track(&id).await.ok().map(|s| (i, s)) })
        .buffer_unordered(6).filter_map(|x| async move { x }).collect().await;
    let mut found = found;
    found.sort_by_key(|x| x.0);
    found.into_iter().map(|x| x.1).collect()
}

/// A local playlist as text: one "Artist — Title  link" line per song.
pub fn as_text(name: &str, songs: &[Song]) -> String {
    let mut out = format!("{name}\n\n");
    for (i, s) in songs.iter().enumerate() {
        let artists = s.artists.iter().map(|a| a.name.as_str()).collect::<Vec<_>>().join(", ");
        out += &format!("{}. {} — {}", i + 1, artists, s.title);
        if !s.id.starts_with("file:") { out += &format!("  https://music.youtube.com/watch?v={}", s.id) }
        out.push('\n');
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;
    fn song(id: &str) -> Song { Song { id: id.into(), title: format!("T {id}"), artists: vec![], album: None, duration: Some(200), thumbnail: None } }
    #[test]
    fn link_roundtrip() {
        let l = link("Мій мікс & друзі", &[song("dQw4w9WgXcQ"), song("file:/x.mp3"), song("9bZkp7q19f0")]).unwrap();
        assert!(l.starts_with(PAGE), "{l}");
        let (name, ids) = parse_link(&format!("look: {l} !")).unwrap();
        assert_eq!(name, "Мій мікс & друзі");
        assert_eq!(ids, vec!["dQw4w9WgXcQ", "9bZkp7q19f0"]);
        assert_eq!(link_songs(&l).iter().map(|s| s.title.as_str()).collect::<Vec<_>>(), vec!["T dQw4w9WgXcQ", "T 9bZkp7q19f0"]);
        // The page's "Open in Privacy Music" address.
        let data = &l[PAGE.len()..];
        assert_eq!(parse_link(&format!("privacymusic://playlist?d={data}")).unwrap().1.len(), 2);
        // Links sent by older versions still open.
        let (name, ids) = parse_link("https://www.youtube.com/watch_videos?video_ids=dQw4w9WgXcQ,9bZkp7q19f0&title=A%20B").unwrap();
        assert_eq!((name.as_str(), ids.len()), ("A B", 2));
        assert_eq!(parse_link("https://music.youtube.com/watch?v=dQw4w9WgXcQ&pmlist=dQw4w9WgXcQ,9bZkp7q19f0&pmtitle=X").unwrap().1.len(), 2);
        // A plain song link is not a playlist.
        assert!(parse_link("https://music.youtube.com/watch?v=dQw4w9WgXcQ").is_none());
    }
    #[test]
    fn long_playlists_fit_one_message() {
        // Realistic data: random ids and varied titles (they compress far less than numbered ones).
        let abc: Vec<char> = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_".chars().collect();
        let words = ["love", "night", "fire", "дорога", "серце", "dream", "city", "lights", "ocean", "summer", "ніч", "home", "storm", "gold"];
        let mut x: u64 = 0x2545F4914F6CDD1D;
        let mut rnd = move || { x ^= x << 13; x ^= x >> 7; x ^= x << 17; x };
        let many: Vec<Song> = (0..400).map(|_| {
            let id: String = (0..11).map(|_| abc[(rnd() % 64) as usize]).collect();
            let title = (0..3).map(|_| words[(rnd() % words.len() as u64) as usize]).collect::<Vec<_>>().join(" ");
            Song { id, title, artists: vec![crate::model::Ref { name: format!("Artist {}", rnd() % 997), id: None }], album: None, duration: None, thumbnail: None }
        }).collect();
        let l = link("Big", &many).unwrap();
        assert!(l.len() < 4000, "{}", l.len());
        let n = link_count(&many);
        assert!(n > 60 && n < 400, "{n}");
        assert_eq!(parse_link(&l).unwrap().1.len(), n);
    }
    /// Prints a link for real songs (to check the phone app and the page read it): `cargo test print_link -- --ignored --nocapture`.
    #[test]
    #[ignore]
    fn print_link() {
        let mk = |id: &str, t: &str, a: &str| Song { id: id.into(), title: t.into(), artists: vec![crate::model::Ref { name: a.into(), id: None }], album: None, duration: None, thumbnail: None };
        println!("LINK {}", link("Тест: «Лінкін» & друзі", &[mk("eVTXPUF4Oz4", "In the End", "Linkin Park"), mk("iB19IUDzsZg", "Червоний мак", "Kolibri, Zlata Ko"), mk("fRyhqobl0sk", "All I Want for Christmas Is You", "Mariah Carey")]).unwrap());
    }
    #[test]
    fn file_roundtrip() {
        let f = file_json("A", "d", &[song("dQw4w9WgXcQ")]);
        let (n, d, s) = parse_file(&f).unwrap();
        assert_eq!((n.as_str(), d.as_str(), s.len(), s[0].title.as_str()), ("A", "d", 1, "T dQw4w9WgXcQ"));
        assert!(parse_file("{\"x\":1}").is_none());
    }
}
