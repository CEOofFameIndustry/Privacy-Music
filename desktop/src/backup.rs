//! Backups (.pmbackup), the same format as the phone's: opens a phone's or another computer's backup into this
//! library, and writes this computer's library (for another computer or the phone). Everything happens locally.
//! * plain (the default): "PMBACKUP0" + the gzip'd JSON — opens without a key;
//! * encrypted (if chosen): "PMBACKUP1" + AES-256-GCM, opened only with the 52-symbol recovery key.
use crate::model::{Item, Ref, Song};
use aes_gcm::{aead::{Aead, KeyInit, Payload}, Aes256Gcm, Nonce};
use anyhow::{anyhow, Result};
use rusqlite::params;
use serde_json::Value;
use std::io::Read;

const MAGIC: &[u8] = b"PMBACKUP1";
const PLAIN: &[u8] = b"PMBACKUP0";

/// True when the file needs the recovery key to be opened.
pub fn is_encrypted(bytes: &[u8]) -> bool { bytes.starts_with(MAGIC) }
const ALPHABET: &str = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";

fn parse_key(text: &str) -> Result<[u8; 32]> {
    let clean: Vec<usize> = text.to_uppercase().chars().filter_map(|c| ALPHABET.find(c)).collect();
    if clean.len() != 52 { return Err(anyhow!(crate::tr!("Ключ має містити 52 символи (зараз {0})", clean.len()))) }
    let (mut out, mut buf, mut bits) = (Vec::with_capacity(33), 0u32, 0u32);
    for v in clean { buf = (buf << 5) | v as u32; bits += 5; if bits >= 8 { out.push(((buf >> (bits - 8)) & 0xff) as u8); bits -= 8; buf &= (1 << bits) - 1 } }
    let mut key = [0u8; 32];
    key.copy_from_slice(&out[..32]);
    Ok(key)
}

fn format_key(raw: &[u8; 32]) -> String {
    let (mut s, mut buf, mut bits) = (String::new(), 0u32, 0u32);
    for b in raw { buf = (buf << 8) | *b as u32; bits += 8; while bits >= 5 { s.push(ALPHABET.as_bytes()[((buf >> (bits - 5)) & 31) as usize] as char); bits -= 5 } buf &= (1 << bits) - 1 }
    if bits > 0 { s.push(ALPHABET.as_bytes()[((buf << (5 - bits)) & 31) as usize] as char) }
    s.as_bytes().chunks(4).map(|c| String::from_utf8_lossy(c).to_string()).collect::<Vec<_>>().join("-")
}

/// The phone's song JSON for a song of this library.
fn song_json(s: &Song) -> Value {
    let r = |x: &Ref| serde_json::json!({ "n": x.name, "i": x.id });
    serde_json::json!({ "id": s.id, "title": s.title, "artists": s.artists.iter().map(r).collect::<Vec<_>>(),
        "album": s.album.as_ref().map(r), "duration": s.duration.unwrap_or(0), "thumb": s.thumbnail })
}

/// Writes this computer's whole library as a backup. Returns the file bytes and — if encrypted — the new recovery key.
/// Tables use the phone's column names, so the phone and other computers can open it.
pub fn create(encrypt: bool) -> Result<(Vec<u8>, Option<String>)> {
    let lib = crate::db::with(|db| -> rusqlite::Result<Value> {
        let rows = |sql: &str, f: &dyn Fn(&rusqlite::Row) -> rusqlite::Result<Value>| -> rusqlite::Result<Vec<Value>> {
            let mut st = db.prepare(sql)?; let v = st.query_map([], |r| f(r))?.filter_map(|x| x.ok()).collect(); Ok(v)
        };
        let songs = rows("SELECT s.id, s.json, l.at, (SELECT 1 FROM dislikes d WHERE d.song_id=s.id) FROM songs s LEFT JOIN likes l ON l.song_id=s.id", &|r| {
            let song: Option<Song> = serde_json::from_str(&r.get::<_, String>(1)?).ok();
            Ok(serde_json::json!({ "id": r.get::<_, String>(0)?, "json": song.as_ref().map(|s| song_json(s).to_string()).unwrap_or_default(),
                "liked_at": r.get::<_, Option<i64>>(2)?, "disliked": r.get::<_, Option<i64>>(3)?.unwrap_or(0), "play_count": 0, "local": 0 }))
        })?;
        let history = rows("SELECT song_id, at FROM history", &|r| Ok(serde_json::json!({ "song_id": r.get::<_, String>(0)?, "played_at": r.get::<_, i64>(1)? })))?;
        let playlists = rows("SELECT id, name, description, created, uid, modified FROM playlists", &|r| Ok(serde_json::json!({
            "id": r.get::<_, i64>(0)?, "name": r.get::<_, String>(1)?, "description": r.get::<_, String>(2)?, "created_at": r.get::<_, i64>(3)?,
            "uid": r.get::<_, Option<String>>(4)?, "modified": r.get::<_, i64>(5)? })))?;
        let pl_songs = rows("SELECT playlist_id, pos, song_id FROM playlist_songs", &|r| Ok(serde_json::json!({ "playlist_id": r.get::<_, i64>(0)?, "position": r.get::<_, i64>(1)?, "song_id": r.get::<_, String>(2)? })))?;
        let saved = rows("SELECT kind, id, json, at FROM saved", &|r| {
            let item: Option<Item> = serde_json::from_str(&r.get::<_, String>(2)?).ok();
            let (title, sub, thumb) = match &item {
                Some(Item::Album { title, artists, thumbnail, .. }) => (title.clone(), artists.iter().map(|a| a.name.clone()).collect::<Vec<_>>().join(", "), thumbnail.clone()),
                Some(Item::Playlist { title, subtitle, thumbnail, .. }) => (title.clone(), subtitle.clone(), thumbnail.clone()),
                Some(Item::Artist { name, subtitle, thumbnail, .. }) => (name.clone(), subtitle.clone(), thumbnail.clone()),
                _ => (String::new(), String::new(), None),
            };
            Ok(serde_json::json!({ "kind": r.get::<_, String>(0)?, "id": r.get::<_, String>(1)?, "title": title, "subtitle": sub, "thumbnail": thumb, "saved_at": r.get::<_, i64>(3)? }))
        })?;
        let searches = rows("SELECT q, at FROM searches", &|r| Ok(serde_json::json!({ "query": r.get::<_, String>(0)?, "at": r.get::<_, i64>(1)? })))?;
        let plays = rows("SELECT song_id, started, ms FROM plays", &|r| Ok(serde_json::json!({ "song_id": r.get::<_, String>(0)?, "started_at": r.get::<_, i64>(1)?, "listened_ms": r.get::<_, i64>(2)?, "skipped": 0 })))?;
        // Computer-only: where this computer's own music files and downloads are.
        let files = rows("SELECT song_id, path FROM downloads", &|r| Ok(serde_json::json!({ "song_id": r.get::<_, String>(0)?, "path": r.get::<_, String>(1)? })))?;
        Ok(serde_json::json!({ "songs": songs, "history": history, "playlists": playlists, "playlist_songs": pl_songs, "saved": saved,
            "searches": searches, "plays": plays, "pins": [], "artist_images": [], "desktop_files": files }))
    })?;
    // The phone writes each row's fields into its tables as they are, so a JSON null would become the text "null"
    // (a song would look liked): leave empty fields out instead.
    let mut lib = lib;
    if let Some(tables) = lib.as_object_mut() {
        for rows in tables.values_mut().filter_map(|t| t.as_array_mut()) {
            for row in rows.iter_mut().filter_map(|r| r.as_object_mut()) { row.retain(|_, v| !v.is_null()) }
        }
    }
    let st = crate::settings::get();
    let payload = serde_json::json!({ "format": 1, "source": "desktop", "created": crate::db::now_ms(), "library": lib,
        "settings": { "history_enabled": st.history, "search_history_enabled": st.search_history, "lrclib": st.lrclib, "word_lyrics": st.word_lyrics, "autoplay": st.autoplay,
            "stats_enabled": st.stats, "lyrics_flow": st.lyrics_flow, "search_suggestions": st.search_suggestions, "hl": st.hl, "gl": st.gl,
            "ui_lang": st.ui_language, "theme_bg": st.theme_bg, "theme_accent": st.theme_accent } });
    let mut gz = flate2::write::GzEncoder::new(Vec::new(), flate2::Compression::default());
    std::io::Write::write_all(&mut gz, payload.to_string().as_bytes())?;
    let plain = gz.finish()?;
    if !encrypt { let mut out = PLAIN.to_vec(); out.extend_from_slice(&plain); return Ok((out, None)) }
    let raw: [u8; 32] = rand::random();
    let cipher = Aes256Gcm::new_from_slice(&raw).map_err(|e| anyhow!("{e}"))?;
    let nonce_bytes: [u8; 12] = rand::random();
    let sealed = cipher.encrypt(Nonce::from_slice(&nonce_bytes), Payload { msg: &plain, aad: MAGIC }).map_err(|_| anyhow!("encrypt"))?;
    let mut out = MAGIC.to_vec(); out.extend_from_slice(&nonce_bytes); out.extend_from_slice(&sealed);
    Ok((out, Some(format_key(&raw))))
}

/// Opens a backup (decrypting it with the key if it is encrypted) into its JSON payload.
pub fn open(bytes: &[u8], key_text: &str) -> Result<Value> {
    if let Some(gz) = bytes.strip_prefix(PLAIN) {
        let mut json = String::new();
        flate2::read::GzDecoder::new(gz).read_to_string(&mut json).map_err(|_| anyhow!(crate::tr!("Файл резервної копії пошкоджено")))?;
        return Ok(serde_json::from_str(&json)?);
    }
    if bytes.len() < MAGIC.len() + 12 + 16 || &bytes[..MAGIC.len()] != MAGIC { return Err(anyhow!(crate::tr!("Це не файл резервної копії Privacy Music"))) }
    let key = parse_key(key_text)?;
    let cipher = Aes256Gcm::new_from_slice(&key).map_err(|e| anyhow!("{e}"))?;
    let nonce = Nonce::from_slice(&bytes[MAGIC.len()..MAGIC.len() + 12]);
    let plain = cipher.decrypt(nonce, Payload { msg: &bytes[MAGIC.len() + 12..], aad: MAGIC })
        .map_err(|_| anyhow!(crate::tr!("Неправильний ключ відновлення або файл пошкоджено")))?;
    let mut json = String::new();
    flate2::read::GzDecoder::new(&plain[..]).read_to_string(&mut json)?;
    Ok(serde_json::from_str(&json)?)
}

/// The phone's song JSON: {id,title,artists:[{n,i}],album:{n,i},duration,thumb}.
fn phone_song(j: &str) -> Option<Song> {
    let o: Value = serde_json::from_str(j).ok()?;
    let id = o["id"].as_str()?.to_string();
    if id.starts_with("content:") || id.starts_with("file:") { return None } // phone-only files
    let r = |x: &Value| Ref { name: x["n"].as_str().unwrap_or("").to_string(), id: x["i"].as_str().filter(|s| !s.is_empty() && *s != "null").map(String::from) };
    Some(Song {
        id, title: o["title"].as_str().unwrap_or("").to_string(),
        artists: o["artists"].as_array().map(|a| a.iter().map(r).collect()).unwrap_or_default(),
        album: o.get("album").filter(|a| a.is_object()).map(r),
        duration: o["duration"].as_i64().filter(|d| *d > 0).map(|d| d as u32),
        thumbnail: o["thumb"].as_str().filter(|s| !s.is_empty() && *s != "null").map(String::from),
    })
}

/// A computer backup's song: its own files are kept too.
fn any_song(j: &str) -> Option<Song> {
    let mut o: Value = serde_json::from_str(j).ok()?;
    let id = o["id"].as_str()?.to_string();
    if id.starts_with("file:") { o["id"] = Value::String("x".into()); let mut s = phone_song(&o.to_string())?; s.id = id; Some(s) } else { phone_song(j) }
}

/// The phone's pin JSON (ItemCodec).
fn phone_item(o: &Value) -> Option<Item> {
    let s = |k: &str| o[k].as_str().filter(|v| !v.is_empty() && *v != "null").map(String::from);
    let refs = |v: &Value| v.as_array().map(|a| a.iter().map(|x| Ref { name: x["n"].as_str().unwrap_or("").into(), id: x["i"].as_str().filter(|i| !i.is_empty() && *i != "null").map(String::from) }).collect()).unwrap_or_default();
    Some(match o["kind"].as_str()? {
        "song" => Item::Song(phone_song(&o.to_string())?),
        "album" => Item::Album { id: s("id")?, title: s("title").unwrap_or_default(), artists: refs(&o["artists"]), year: o["year"].as_u64().map(|y| y as u16), thumbnail: s("thumb") },
        "playlist" => Item::Playlist { id: s("id")?, title: s("title").unwrap_or_default(), subtitle: s("sub").unwrap_or_default(), thumbnail: s("thumb") },
        "artist" => Item::Artist { id: s("id")?, name: s("title").unwrap_or_default(), subtitle: s("sub").unwrap_or_default(), thumbnail: s("thumb") },
        _ => return None,
    })
}

#[derive(Debug, Default, Clone, PartialEq)]
pub struct Summary { pub songs: usize, pub liked: usize, pub playlists: usize, pub saved: usize, pub history: usize, pub plays: usize }

/// Replaces this computer's library with the phone's. Returns what was moved.
pub fn restore(payload: &Value) -> Result<Summary> {
    let lib = &payload["library"];
    let rows = |t: &str| lib[t].as_array().cloned().unwrap_or_default();
    let mut sum = Summary::default();
    let from_pc = payload["source"].as_str() == Some("desktop");
    crate::db::wipe_all();
    crate::db::with(|db| -> rusqlite::Result<()> {
        let tx = db.unchecked_transaction()?;
        for r in rows("songs") {
            let Some(song) = r["json"].as_str().and_then(|j| if from_pc { any_song(j) } else { phone_song(j) }) else { continue };
            tx.execute("INSERT OR REPLACE INTO songs(id,json) VALUES(?,?)", params![song.id, serde_json::to_string(&song).unwrap_or_default()])?;
            sum.songs += 1;
            if let Some(at) = r["liked_at"].as_i64() { tx.execute("INSERT OR REPLACE INTO likes(song_id,at) VALUES(?,?)", params![song.id, at])?; sum.liked += 1 }
            if r["disliked"].as_i64() == Some(1) { tx.execute("INSERT OR REPLACE INTO dislikes(song_id) VALUES(?)", params![song.id])?; }
        }
        let known = |tx: &rusqlite::Transaction, id: &str| tx.query_row("SELECT 1 FROM songs WHERE id=?", params![id], |_| Ok(())).is_ok();
        for r in rows("history") {
            let id = r["song_id"].as_str().unwrap_or("");
            if known(&tx, id) { tx.execute("INSERT INTO history(song_id,at) VALUES(?,?)", params![id, r["played_at"].as_i64().unwrap_or(0)])?; sum.history += 1 }
        }
        let mut map = std::collections::HashMap::new();
        for r in rows("playlists") {
            // Keeps the phone's sync id, so this playlist and the phone's copy stay one playlist when synced.
            let created = r["created_at"].as_i64().unwrap_or(0);
            let uid = r["uid"].as_str().filter(|u| !u.is_empty()).map(String::from).unwrap_or_else(|| hex::encode(rand::random::<[u8; 16]>()));
            tx.execute("INSERT INTO playlists(name,description,created,uid,modified) VALUES(?,?,?,?,?)",
                params![r["name"].as_str().unwrap_or("Playlist"), r["description"].as_str().unwrap_or(""), created, uid, r["modified"].as_i64().filter(|m| *m > 0).unwrap_or(created)])?;
            map.insert(r["id"].as_i64().unwrap_or(-1), tx.last_insert_rowid());
            sum.playlists += 1;
        }
        for r in rows("playlist_songs") {
            let id = r["song_id"].as_str().unwrap_or("");
            if let (Some(pid), true) = (map.get(&r["playlist_id"].as_i64().unwrap_or(-2)), known(&tx, id)) {
                tx.execute("INSERT INTO playlist_songs(playlist_id,pos,song_id) VALUES(?,?,?)", params![pid, r["position"].as_i64().unwrap_or(0), id])?;
            }
        }
        for r in rows("saved") {
            let s = |k: &str| r[k].as_str().unwrap_or("").to_string();
            let thumb = r["thumbnail"].as_str().filter(|t| !t.is_empty()).map(String::from);
            let item = match s("kind").as_str() {
                "album" => Item::Album { id: s("id"), title: s("title"), artists: vec![Ref { name: s("subtitle"), id: None }], year: None, thumbnail: thumb },
                "playlist" => Item::Playlist { id: s("id"), title: s("title"), subtitle: s("subtitle"), thumbnail: thumb },
                "artist" => Item::Artist { id: s("id"), name: s("title"), subtitle: s("subtitle"), thumbnail: thumb },
                _ => continue,
            };
            tx.execute("INSERT OR REPLACE INTO saved(kind,id,json,at) VALUES(?,?,?,?)", params![s("kind"), s("id"), serde_json::to_string(&item).unwrap_or_default(), r["saved_at"].as_i64().unwrap_or(0)])?;
            sum.saved += 1;
        }
        for r in rows("searches") { tx.execute("INSERT OR REPLACE INTO searches(q,at) VALUES(?,?)", params![r["query"].as_str().unwrap_or(""), r["at"].as_i64().unwrap_or(0)])?; }
        for r in rows("plays") {
            let id = r["song_id"].as_str().unwrap_or("");
            if known(&tx, id) { tx.execute("INSERT INTO plays(song_id,started,ms) VALUES(?,?,?)", params![id, r["started_at"].as_i64().unwrap_or(0), r["listened_ms"].as_i64().unwrap_or(0)])?; sum.plays += 1 }
        }
        // Music files of the other computer: kept in playlists and likes; they play once the same file exists here.
        for r in rows("desktop_files") {
            let (id, path) = (r["song_id"].as_str().unwrap_or(""), r["path"].as_str().unwrap_or(""));
            if !id.is_empty() && std::path::Path::new(path).exists() { tx.execute("INSERT OR REPLACE INTO downloads(song_id,path) VALUES(?,?)", params![id, path])?; }
        }
        for r in rows("pins") {
            let Some(item) = r["json"].as_str().and_then(|j| serde_json::from_str::<Value>(j).ok()).as_ref().and_then(phone_item) else { continue };
            tx.execute("INSERT OR REPLACE INTO pins(key,json,at) VALUES(?,?,?)", params![item.key(), serde_json::to_string(&item).unwrap_or_default(), r["at"].as_i64().unwrap_or(0)])?;
        }
        tx.commit()
    })?;
    // Preferences that mean the same on both: privacy choices, lyrics, content language/region, colours.
    let st = &payload["settings"];
    crate::settings::update(|s| {
        let b = |k: &str, d: bool| st[k].as_bool().unwrap_or(d);
        s.history = b("history_enabled", s.history); s.search_history = b("search_history_enabled", s.search_history);
        s.lrclib = b("lrclib", s.lrclib); s.word_lyrics = b("word_lyrics", s.word_lyrics); s.autoplay = b("autoplay", s.autoplay); s.stats = b("stats_enabled", s.stats);
        s.lyrics_flow = b("lyrics_flow", s.lyrics_flow); s.search_suggestions = b("search_suggestions", s.search_suggestions);
        if let Some(v) = st["hl"].as_str() { s.hl = v.into() }
        if let Some(v) = st["gl"].as_str() { s.gl = v.into() }
        if let Some(v) = st["ui_lang"].as_str() { s.ui_language = v.into() }
        if let Some(v) = st["theme_bg"].as_i64() { s.theme_bg = (v as u32) & 0xffffff }
        if let Some(v) = st["theme_accent"].as_i64() { let a = (v as u32) & 0xffffff; if a != 0xffffff { s.theme_accent = a } }
        if let Some(v) = st["layout_home"].as_str() { s.layout_home = v.into() }
    });
    crate::db::bump();
    Ok(sum)
}

#[cfg(test)]
mod tests {
    #[test]
    fn plain_opens_without_key() {
        let mut gz = flate2::write::GzEncoder::new(Vec::new(), flate2::Compression::default());
        std::io::Write::write_all(&mut gz, br#"{"format":1,"library":{}}"#).unwrap();
        let mut file = super::PLAIN.to_vec(); file.extend_from_slice(&gz.finish().unwrap());
        assert!(!super::is_encrypted(&file));
        assert_eq!(super::open(&file, "").unwrap()["format"], 1);
        assert!(super::open(b"PMBACKUP0garbage", "").is_err());
    }
    #[test]
    fn key_roundtrip() {
        // Same Base32 alphabet and bit order as the phone (Backup.kt format()/parse()).
        let raw: [u8; 32] = std::array::from_fn(|i| (i * 37 + 11) as u8);
        let (mut s, mut buf, mut bits) = (String::new(), 0u32, 0u32);
        for b in raw { buf = (buf << 8) | b as u32; bits += 8; while bits >= 5 { s.push(super::ALPHABET.as_bytes()[((buf >> (bits - 5)) & 31) as usize] as char); bits -= 5 } buf &= (1 << bits) - 1 }
        if bits > 0 { s.push(super::ALPHABET.as_bytes()[((buf << (5 - bits)) & 31) as usize] as char) }
        let grouped: Vec<String> = s.as_bytes().chunks(4).map(|c| String::from_utf8(c.to_vec()).unwrap()).collect();
        assert_eq!(super::parse_key(&grouped.join("-").to_lowercase()).unwrap(), raw);
        assert_eq!(super::format_key(&raw), grouped.join("-"));
    }
}
