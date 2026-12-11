//! Sharing a playlist so it arrives as a playlist (same formats as the phone, app/.../data/PlaylistShare.kt):
//! - a link `https://music.youtube.com/watch?v=<first>&pmlist=<ids>&pmtitle=<name>`: Privacy Music (phone and
//!   computer) opens it as the whole playlist to save; YouTube Music ignores the extra fields and plays the first
//!   song, so even without the app the link works. (The old `youtube.com/watch_videos?video_ids=…` links made YouTube
//!   show every song as unavailable; they are still read when someone sends one.)
//! - a file `<name>.pmplaylist.json` with titles and artists, imported without asking YouTube.
use crate::model::Song;
use serde_json::{json, Value};

fn is_id(s: &str) -> bool { s.len() == 11 && s.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_') }

/// Songs in one link at most (a longer playlist goes as a file): ~3.6 KB of text, fine for any messenger.
pub const LINK_MAX: usize = 300;

pub fn link(name: &str, songs: &[Song]) -> Option<String> {
    let mut ids: Vec<&str> = Vec::new();
    for s in songs { if is_id(&s.id) && !ids.contains(&s.id.as_str()) { ids.push(&s.id) } if ids.len() >= LINK_MAX { break } }
    let first = *ids.first()?;
    Some(format!("https://music.youtube.com/watch?v={first}&pmlist={}&pmtitle={}", ids.join(","), urlencoding::encode(name)))
}

/// (name, video ids) from a shared link anywhere in the text (new `pmlist=` links and old `watch_videos` ones).
pub fn parse_link(text: &str) -> Option<(String, Vec<String>)> {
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
        assert!(l.starts_with("https://music.youtube.com/watch?v=dQw4w9WgXcQ&"));
        let (name, ids) = parse_link(&format!("look: {l} !")).unwrap();
        assert_eq!(name, "Мій мікс & друзі");
        assert_eq!(ids, vec!["dQw4w9WgXcQ", "9bZkp7q19f0"]);
        // Links sent by older versions still open.
        let (name, ids) = parse_link("https://www.youtube.com/watch_videos?video_ids=dQw4w9WgXcQ,9bZkp7q19f0&title=A%20B").unwrap();
        assert_eq!((name.as_str(), ids.len()), ("A B", 2));
        // A plain song link is not a playlist.
        assert!(parse_link("https://music.youtube.com/watch?v=dQw4w9WgXcQ").is_none());
    }
    #[test]
    fn file_roundtrip() {
        let f = file_json("A", "d", &[song("dQw4w9WgXcQ")]);
        let (n, d, s) = parse_file(&f).unwrap();
        assert_eq!((n.as_str(), d.as_str(), s.len(), s[0].title.as_str()), ("A", "d", 1, "T dQw4w9WgXcQ"));
        assert!(parse_file("{\"x\":1}").is_none());
    }
}
