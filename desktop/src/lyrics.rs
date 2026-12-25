//! Lyrics from every source at once, best first (all()):
//!  - YouTube Music itself: each line's time (Musixmatch's, for this very recording) as its app gets them, else plain
//!    text — always, YouTube already knows what plays;
//!  - word by word: Better Lyrics (api.betterlyrics.org, Apple Music's timing for every word; free for apps to use)
//!    and NetEase Cloud Music (its "yrc" word timing) — the "word_lyrics" switch;
//!  - line by line: LRCLIB (lrclib.net) — the "lrclib" switch.
//! Same rules as the phone: only title, artist, album and length are ever sent to the opt-in ones.
use crate::model::Song;
use once_cell::sync::Lazy;
use parking_lot::Mutex;
use regex::Regex;
use std::collections::HashMap;

#[derive(Clone, Debug, PartialEq)]
pub struct SyncedLine { pub time: i64, pub text: String, pub marks: Vec<(i64, usize)> }

#[derive(Clone, Debug, PartialEq)]
pub struct Lyrics { pub text: String, pub source: String, pub synced: Option<Vec<SyncedLine>> }

static CACHE: Lazy<Mutex<HashMap<(String, bool, bool), Vec<Lyrics>>>> = Lazy::new(|| Mutex::new(HashMap::new()));
pub fn clear() { CACHE.lock().clear() }

/// The best lyrics of the song (the first of all()).
pub async fn get(song: &Song) -> anyhow::Result<Option<Lyrics>> { Ok(all(song).await?.into_iter().next()) }

/// Every source that has the song's lyrics, all asked at once, best first: word by word, then timed lines, then
/// plain text — and within each, Better Lyrics, NetEase, YouTube Music, LRCLIB.
pub async fn all(song: &Song) -> anyhow::Result<Vec<Lyrics>> {
    let s = crate::settings::get();
    let key = (song.id.clone(), s.lrclib, s.word_lyrics);
    if let Some(l) = CACHE.lock().get(&key) { return Ok(l.clone()) }
    let ((bl, ne), lr, yt) = tokio::join!(
        async { if s.word_lyrics { tokio::join!(better_lyrics(song), netease(song)) } else { (None, None) } },
        async { if s.lrclib { lrclib(song).await } else { None } },
        youtube(song),
    );
    let (timed, plain) = match yt {
        Ok(y) => y,
        Err(e) if bl.is_none() && ne.is_none() && lr.is_none() => return Err(e),
        Err(_) => (None, None),
    };
    let out = together([bl, ne, timed, lr, plain].into_iter().flatten().collect(), song.duration);
    CACHE.lock().insert(key, out.clone());
    Ok(out)
}

// ---------- several sources know more than one ----------
/// Letters and digits of every word, lower case.
fn plain_words(s: &str) -> Vec<String> {
    s.split_whitespace().map(|w| w.chars().filter(|c| c.is_alphanumeric()).flat_map(char::to_lowercase).collect::<String>()).filter(|w| !w.is_empty()).collect()
}
fn sung(l: &[SyncedLine]) -> impl Iterator<Item = &SyncedLine> { l.iter().filter(|x| x.text.chars().any(char::is_alphanumeric)) }
fn middle(v: &mut [i64]) -> i64 { v.sort_unstable(); v.get(v.len() / 2).copied().unwrap_or(0) }

/// What the sources say, best first, each made whole by the others:
///  * times that cannot be right (all the words are over long before the song is, or before they are elsewhere) are dropped,
///    so such a source is only text;
///  * silences are filled with the lines another source has there (fill());
///  * word by word before line by line, but never a source that leaves out a tenth of the words before one that has them.
fn together(mut all: Vec<Lyrics>, seconds: Option<u32>) -> Vec<Lyrics> {
    let last = |l: &Lyrics| l.synced.as_ref().and_then(|s| sung(s).map(|x| x.time).max());
    let end = all.iter().filter_map(last).max().unwrap_or(0);
    for l in &mut all {
        let Some(e) = last(l) else { continue };
        let lines = l.synced.as_deref().unwrap_or_default();
        let first = sung(lines).map(|x| x.time).min().unwrap_or(0);
        let words: usize = sung(lines).map(|x| plain_words(&x.text).len()).sum();
        let hurried = words as f64 / ((e - first) as f64 / 1000.0).max(1.0) > 4.5 && seconds.is_some_and(|s| (e as f64) < s as f64 * 600.0);
        if (e as f64) < end as f64 * 0.7 || (words > 60 && hurried) { l.synced = None }
    }
    let given: Vec<Option<Vec<SyncedLine>>> = all.iter().map(|l| l.synced.clone()).collect();
    for (i, l) in all.iter_mut().enumerate() {
        let Some(lines) = l.synced.as_mut() else { continue };
        for other in given.iter().enumerate().filter(|(k, _)| *k != i).filter_map(|(_, o)| o.as_ref()) { unmask(lines, other); fill(lines, other) }
        l.text = lines.iter().map(|x| x.text.as_str()).filter(|t| !t.is_empty()).collect::<Vec<_>>().join("\n");
    }
    let count = |l: &Lyrics| plain_words(&l.text).len();
    let most = all.iter().filter(|l| l.synced.is_some()).map(count).max().unwrap_or(0);
    all.sort_by_key(|l| {
        let whole = count(l) * 10 >= most * 9;
        match (by_word(l), l.synced.is_some()) { (true, _) if whole => 0, (_, true) if whole => 1, (true, _) => 2, (_, true) => 3, _ => 4 }
    });
    all
}

/// A word hidden behind asterisks is taken from a source that has the same line with the word in it.
fn unmask(a: &mut [SyncedLine], b: &[SyncedLine]) {
    let hidden = |w: &str| w.contains("**") || (w.len() > 2 && w.contains('*') && w.chars().filter(|c| c.is_alphabetic()).count() < 4);
    for x in a.iter_mut().filter(|x| x.text.contains('*')) {
        let own: Vec<&str> = x.text.split(' ').collect();
        let same = |t: &str| {
            let w: Vec<&str> = t.split(' ').collect();
            w.len() == own.len() && !t.contains('*') && own.iter().zip(&w).all(|(p, q)| hidden(p) || plain_words(p) == plain_words(q))
        };
        let Some(z) = b.iter().filter(|z| (z.time - x.time).abs() < 6000 && same(&z.text)).min_by_key(|z| (z.time - x.time).abs()) else { continue };
        // Word times say at which letter a word begins: that moves with the length of the words before it.
        let begins = |w: &[&str]| { let mut at = 0; w.iter().map(|x| { let b = at; at += x.chars().count() + 1; b }).collect::<Vec<_>>() };
        let new: Vec<&str> = z.text.split(' ').collect();
        let (was, is) = (begins(&own), begins(&new));
        let len = z.text.chars().count();
        for m in &mut x.marks { let k = was.partition_point(|b| *b <= m.1).max(1) - 1; m.1 = (is[k] + (m.1 - was[k]).min(new[k].chars().count())).min(len) }
        x.text = z.text.clone();
    }
}

/// Puts into the silences of `a` the lines `b` has there. Sources often leave out what is sung again or what a second voice sings:
/// then nothing is on the screen while somebody sings.
fn fill(a: &mut Vec<SyncedLine>, b: &[SyncedLine]) {
    let own: Vec<&SyncedLine> = sung(a).collect();
    let theirs: Vec<(&SyncedLine, Vec<String>)> = sung(b).map(|x| (x, plain_words(&x.text))).collect();
    if own.len() < 3 || theirs.len() < 3 { return }
    // Their times may be of another edition: how far apart the lines both have are.
    let mut off: Vec<i64> = own.iter().filter_map(|x| {
        let w = plain_words(&x.text);
        theirs.iter().filter(|(_, t)| t.iter().take(3).eq(w.iter().take(3))).map(|(y, _)| y.time - x.time).filter(|d| d.abs() < 4000).min_by_key(|d| d.abs())
    }).collect();
    if off.len() < 3 { return }
    let off = middle(&mut off);
    let pace = karaoke::pace(&own.iter().map(|x| (*x).clone()).collect::<Vec<_>>());
    let long = |t: &str| karaoke::weights(t).iter().sum::<f64>() * pace;
    let end = |x: &SyncedLine| x.marks.last().map_or(x.time + (long(&x.text) * 1.1).max(700.0) as i64, |m| m.0);
    let mut add: Vec<SyncedLine> = vec![];
    for k in 0..=own.len() {
        let (before, after) = (k.checked_sub(1).map(|i| own[i]), own.get(k).copied());
        let (from, until) = (before.map_or(0, |x| end(x) + 300), after.map_or(i64::MAX - 2000, |x| x.time - 600));
        if until - from < 2500 { continue }
        for (z, w) in &theirs {
            let t = z.time - off;
            if t < from || t > until || t + (long(&z.text) * 0.6) as i64 > until + 900 { continue }
            // The same words told otherwise: a part of the line that is being sung, or of the next one.
            let part = |x: Option<&SyncedLine>, near: i64| x.is_some_and(|x| (x.time - t).abs() < near && { let l = plain_words(&x.text); l.windows(w.len()).any(|v| v == &w[..]) });
            if part(before, 8000) || part(after, 2500) { continue }
            add.push(SyncedLine { time: t.max(0), text: z.text.clone(), marks: z.marks.iter().map(|m| ((m.0 - off).max(0), m.1)).collect() });
        }
    }
    if add.is_empty() { return }
    a.extend(add);
    a.sort_by_key(|x| x.time);
}

/// "Source: Musixmatch" (in any language) -> "YouTube Music (Musixmatch)".
fn youtube_source(footer: &str) -> String {
    let p = footer.rsplit([':', '：']).next().unwrap_or("").trim();
    if p.is_empty() || p == "YouTube Music" { "YouTube Music".into() } else { format!("YouTube Music ({p})") }
}

/// YouTube Music's lyrics of this recording: timed lines when it has them, else the plain text.
async fn youtube(song: &Song) -> anyhow::Result<(Option<Lyrics>, Option<Lyrics>)> {
    let Some(id) = crate::yt::lyrics_id(&song.id).await? else { return Ok((None, None)) };
    if let Some(l) = youtube_timed(&id).await { return Ok((Some(l), None)) }
    let Some((text, footer)) = crate::yt::lyrics_by_id(&id).await? else { return Ok((None, None)) };
    Ok((None, Some(Lyrics { text, source: youtube_source(&footer), synced: None })))
}

/// The lyrics tab as the YouTube Music app asks for it: its answer has each line's time. No session or account.
async fn youtube_timed(lyrics_id: &str) -> Option<Lyrics> {
    let body = serde_json::json!({ "context": { "client": { "clientName": "ANDROID_MUSIC", "clientVersion": "7.21.50", "hl": "en" } }, "browseId": lyrics_id });
    let o: serde_json::Value = crate::firewall::HTTP.post("https://music.youtube.com/youtubei/v1/browse?prettyPrint=false")
        .json(&body).timeout(WAIT).send().await.ok()?.json().await.ok()?;
    youtube_lines(&o)
}

fn find<'a>(v: &'a serde_json::Value, key: &str) -> Option<&'a serde_json::Value> {
    match v {
        serde_json::Value::Object(m) => m.get(key).or_else(|| m.values().find_map(|x| find(x, key))),
        serde_json::Value::Array(a) => a.iter().find_map(|x| find(x, key)),
        _ => None,
    }
}

/// timedLyricsData: [{ lyricLine, cueRange: { startTimeMilliseconds } }]; "♪" marks a part with no singing.
fn youtube_lines(o: &serde_json::Value) -> Option<Lyrics> {
    let lines: Vec<SyncedLine> = find(o, "timedLyricsData")?.as_array()?.iter().filter_map(|l| {
        let time = l["cueRange"]["startTimeMilliseconds"].as_str()?.parse().ok()?;
        let text = l["lyricLine"].as_str()?.split_whitespace().collect::<Vec<_>>().join(" ");
        Some(SyncedLine { time, text: if text == "♪" { String::new() } else { text }, marks: Vec::new() })
    }).collect();
    let text = lines.iter().map(|l| l.text.as_str()).filter(|t| !t.is_empty()).collect::<Vec<_>>().join("\n");
    if text.lines().count() < 3 { return None }
    let source = youtube_source(find(o, "sourceMessage").and_then(|v| v.as_str()).unwrap_or(""));
    Some(Lyrics { text, source, synced: Some(lines) })
}

fn clean(s: &str) -> String {
    static NOISE: Lazy<Regex> = Lazy::new(|| Regex::new(r"(?i)\(.*?\)|\[.*?]|\s-\s.*(remaster|version|live|edit|mix).*").unwrap());
    static WS: Lazy<Regex> = Lazy::new(|| Regex::new(r"\s+").unwrap());
    WS.replace_all(&NOISE.replace_all(s, " "), " ").trim().to_string()
}

fn to_lyrics(o: &serde_json::Value) -> Option<Lyrics> {
    let synced = o["syncedLyrics"].as_str().filter(|s| !s.trim().is_empty()).map(parse_lrc).filter(|l| l.len() >= 2);
    let plain = o["plainLyrics"].as_str().filter(|s| !s.trim().is_empty()).map(String::from)
        .or_else(|| synced.as_ref().map(|l| l.iter().map(|x| x.text.clone()).collect::<Vec<_>>().join("\n")))?;
    Some(Lyrics { text: plain, source: "LRCLIB".into(), synced })
}

async fn lrclib(song: &Song) -> Option<Lyrics> {
    let artist = song.artists.first()?.name.clone();
    let title = clean(&song.title);
    let http = &*crate::firewall::HTTP;
    let mut q = vec![("track_name", title.clone()), ("artist_name", artist.clone())];
    if let Some(a) = &song.album { q.push(("album_name", a.name.clone())) }
    if let Some(d) = song.duration { q.push(("duration", d.to_string())) }
    if let Ok(r) = http.get("https://lrclib.net/api/get").query(&q).send().await {
        if r.status().is_success() {
            if let Some(l) = r.json::<serde_json::Value>().await.ok().as_ref().and_then(to_lyrics) { if l.synced.is_some() { return Some(l) } }
        }
    }
    let hits: Vec<serde_json::Value> = http.get("https://lrclib.net/api/search").query(&[("q", format!("{artist} {title}"))]).send().await.ok()?
        .json().await.ok()?;
    let dur = song.duration.map(|d| d as f64);
    let close = |o: &serde_json::Value| dur.map(|d| (o["duration"].as_f64().unwrap_or(0.0) - d).abs() <= 6.0).unwrap_or(true);
    let best = hits.iter().filter(|o| o["syncedLyrics"].as_str().is_some_and(|s| !s.is_empty()) && close(o))
        .min_by(|a, b| {
            let da = dur.map(|d| (a["duration"].as_f64().unwrap_or(0.0) - d).abs()).unwrap_or(0.0);
            let db = dur.map(|d| (b["duration"].as_f64().unwrap_or(0.0) - d).abs()).unwrap_or(0.0);
            da.partial_cmp(&db).unwrap_or(std::cmp::Ordering::Equal)
        })
        .or_else(|| hits.iter().find(|o| o["plainLyrics"].as_str().is_some_and(|s| !s.is_empty()) && close(o)))?;
    to_lyrics(best)
}

const WAIT: std::time::Duration = std::time::Duration::from_secs(10);

/// Timed rows (word by word where the service has it).
fn word_timed(lrc: &str, source: &str) -> Option<Lyrics> {
    let lines: Vec<SyncedLine> = parse_lrc(lrc).into_iter().filter(|l| !l.text.is_empty()).collect();
    if lines.len() < 3 { return None }
    let text = lines.iter().map(|l| l.text.as_str()).collect::<Vec<_>>().join("\n");
    Some(Lyrics { text, source: source.into(), synced: Some(lines) })
}

/// Most lines are timed word by word.
pub fn by_word(l: &Lyrics) -> bool {
    l.synced.as_ref().is_some_and(|s| s.iter().filter(|x| !x.marks.is_empty()).count() * 2 >= s.len())
}

/// Better Lyrics keeps what its YouTube Music extension has played, under the title, artist, album and length
/// YouTube Music shows — which is what we have, so the first question usually hits.
async fn better_lyrics(song: &Song) -> Option<Lyrics> {
    let http = &*crate::firewall::HTTP;
    let title = song.title.trim().to_string();
    let artists = song.artist_text();
    let first = song.artists.first()?.name.clone();
    let album = song.album.as_ref().map(|a| a.name.clone()).unwrap_or_default();
    let mut asks = vec![(artists.clone(), album.clone())];
    if !album.is_empty() { asks.push((artists.clone(), String::new())) }
    if first != artists { asks.push((first, album)) }
    for (artist, album) in asks {
        let mut q = vec![("s", title.clone()), ("a", artist), ("al", album)];
        if let Some(d) = song.duration { q.push(("d", d.to_string())) }
        let r = http.get("https://api.betterlyrics.org/getLyrics").query(&q).timeout(WAIT).send().await.ok()?;
        match r.status().as_u16() {
            200 => {}
            401 | 404 => continue, // not kept under this name
            _ => return None,       // busy or down: the next service
        }
        let o: serde_json::Value = r.json().await.ok()?;
        if o["score"].as_f64().is_some_and(|s| s < 0.6) { continue }
        if let Some(l) = o["ttml"].as_str().and_then(|t| word_timed(&ttml_to_lrc(t), "Better Lyrics")) { return Some(l) }
    }
    None
}

/// Letters and digits only, lower case: "Don't Stop (Remastered)" and "dont stop" compare equal after clean().
fn squash(s: &str) -> String { clean(s).chars().filter(|c| c.is_alphanumeric()).flat_map(char::to_lowercase).collect() }

/// NetEase Cloud Music: the song with this title, by this artist, of this length (±3 s), and its word timing.
async fn netease(song: &Song) -> Option<Lyrics> {
    let http = &*crate::firewall::HTTP;
    let artist = song.artists.first()?.name.clone();
    let title = clean(&song.title);
    let o: serde_json::Value = http.get("https://music.163.com/api/cloudsearch/pc")
        .query(&[("type", "1"), ("offset", "0"), ("limit", "10"), ("s", &format!("{artist} {title}"))])
        .header("Referer", "https://music.163.com/").timeout(WAIT).send().await.ok()?.json().await.ok()?;
    let (want, who) = (squash(&title), squash(&artist));
    let off = |s: &serde_json::Value| song.duration.map(|d| (s["dt"].as_f64().unwrap_or(0.0) / 1000.0 - d as f64).abs()).unwrap_or(0.0);
    let best = o["result"]["songs"].as_array()?.iter()
        .filter(|s| squash(s["name"].as_str().unwrap_or("")) == want && off(s) <= 3.0)
        .filter(|s| s["ar"].as_array().is_some_and(|a| a.iter().any(|x| squash(x["name"].as_str().unwrap_or("")) == who)))
        .min_by(|a, b| off(a).total_cmp(&off(b)))?;
    let id = best["id"].as_i64()?.to_string();
    let l: serde_json::Value = http.get("https://music.163.com/api/song/lyric/v1")
        .query(&[("id", id.as_str()), ("lv", "-1"), ("kv", "-1"), ("tv", "-1"), ("rv", "-1"), ("yv", "-1"), ("ytv", "-1"), ("yrv", "-1")])
        .header("Referer", "https://music.163.com/").timeout(WAIT).send().await.ok()?.json().await.ok()?;
    let yrc = l["yrc"]["lyric"].as_str()?;
    if rushed(yrc) { return None }
    let mut out = word_timed(&yrc_to_lrc(yrc), "NetEase")?;
    // A row that only names the song ("Обійми - Океан Ельзи") is not sung.
    let names = [format!("{want}{who}"), format!("{who}{want}")];
    let lines = out.synced.as_mut()?;
    // Nor one that says who wrote it ("作曲 : …").
    lines.retain(|x| !names.contains(&squash(&x.text)) && !(x.time < 30_000 && x.text.contains([':', '：']) && x.text.chars().any(|c| "作词曲编制监唱".contains(c))));
    out.text = lines.iter().map(|x| x.text.as_str()).collect::<Vec<_>>().join("\n");
    Some(out)
}

/// NetEase times some songs it has no real timing for by giving letters a few hundredths of a second each — worse
/// than no word timing at all. Real timing has almost no pieces that short.
fn rushed(yrc: &str) -> bool {
    static PIECE: Lazy<Regex> = Lazy::new(|| Regex::new(r"\((\d+),(\d+),-?\d+\)([^(]*)").unwrap());
    let d: Vec<u64> = PIECE.captures_iter(yrc).filter(|c| !c[3].trim().is_empty()).filter_map(|c| c[2].parse().ok()).collect();
    d.iter().filter(|&&x| x < 60).count() * 5 > d.len()
}

fn stamp(ms: i64) -> String {
    let ms = ms.max(0);
    format!("{:02}:{:02}.{:03}", ms / 60_000, ms / 1000 % 60, ms % 1000)
}

/// Timed pieces of one line — (start ms, end ms, text), where a piece that is only a space is the space between
/// two words — as an enhanced-LRC row: "[start]<t>word <t>word<end>". A word sung to its end before the next one
/// starts gets an end tag too, so the fill waits in the space instead of creeping through the word.
fn word_row(pieces: &[(i64, i64, String)]) -> Option<String> {
    let mut out = String::new();
    let mut last_end: Option<i64> = None;
    let mut first = None;
    let mut space = false;
    for (t, e, text) in pieces {
        let text = text.replace(['\r', '\n'], " ");
        let word = text.trim();
        if word.is_empty() { space |= !text.is_empty(); continue }
        space |= text.starts_with(char::is_whitespace);
        if let Some(le) = last_end {
            if space {
                if le < *t { out += &format!("<{}>", stamp(le)) }
                out.push(' ');
            }
        }
        first.get_or_insert(*t);
        out += &format!("<{}>{}", stamp(*t), word);
        space = text.ends_with(char::is_whitespace);
        last_end = Some((*e).max(*t));
    }
    Some(format!("[{}]{}<{}>", stamp(first?), out, stamp(last_end?)))
}

/// NetEase "yrc": "[line start,length](start,length,0)word(start,length,0)word …" (ms). Its credit lines are JSON
/// and are left out.
pub fn yrc_to_lrc(yrc: &str) -> String {
    static HEAD: Lazy<Regex> = Lazy::new(|| Regex::new(r"^\s*\[(\d+),(\d+)](.*)$").unwrap());
    static PIECE: Lazy<Regex> = Lazy::new(|| Regex::new(r"\((\d+),(\d+),-?\d+\)").unwrap());
    yrc.lines().filter_map(|line| {
        let body = HEAD.captures(line)?.get(3)?.as_str().to_string();
        let tags: Vec<_> = PIECE.captures_iter(&body).map(|c| {
            let m = c.get(0).unwrap();
            (m.start(), m.end(), c[1].parse::<i64>().unwrap_or(0), c[2].parse::<i64>().unwrap_or(0))
        }).collect();
        let pieces: Vec<_> = tags.iter().enumerate().map(|(k, &(_, end, t, d))| {
            let to = tags.get(k + 1).map(|n| n.0).unwrap_or(body.len());
            (t, t + d, body[end..to].to_string())
        }).collect();
        word_row(&pieces)
    }).collect::<Vec<_>>().join("\n")
}

fn ttml_time(s: &str) -> Option<i64> {
    let s = s.trim();
    if let Some(sec) = s.strip_suffix('s') { return sec.parse::<f64>().ok().map(|v| (v * 1000.0).round() as i64) }
    let mut v = 0.0;
    for part in s.split(':') { v = v * 60.0 + part.parse::<f64>().ok().filter(|n| *n >= 0.0)? }
    Some((v * 1000.0).round() as i64)
}

fn attr(tag: &str, name: &str) -> Option<String> {
    static ATTR: Lazy<Regex> = Lazy::new(|| Regex::new(r#"([\w:.\-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')"#).unwrap());
    ATTR.captures_iter(tag).find(|c| &c[1] == name).and_then(|c| Some(c.get(2).or(c.get(3))?.as_str().to_string()))
}

fn unescape(s: &str) -> String {
    static ENT: Lazy<Regex> = Lazy::new(|| Regex::new(r"&(#x[0-9a-fA-F]+|#\d+|amp|lt|gt|quot|apos);").unwrap());
    ENT.replace_all(s, |c: &regex::Captures| match &c[1] {
        "amp" => "&".into(), "lt" => "<".into(), "gt" => ">".into(), "quot" => "\"".into(), "apos" => "'".into(),
        n if n.starts_with("#x") => u32::from_str_radix(&n[2..], 16).ok().and_then(char::from_u32).map(String::from).unwrap_or_default(),
        n => n[1..].parse::<u32>().ok().and_then(char::from_u32).map(String::from).unwrap_or_default(),
    }).into_owned()
}

/// Better Lyrics answers with TTML, Apple Music's format: a <p begin end> is a line, a <span begin end> inside it
/// a word or a syllable, and the text between two spans is the space between them. Spans with a role (backing
/// voices, translations, romanizations) are left out. A line with no timed spans keeps its line timing.
pub fn ttml_to_lrc(ttml: &str) -> String {
    static P: Lazy<Regex> = Lazy::new(|| Regex::new(r"(?s)<p\b([^>]*)>(.*?)</p>").unwrap());
    static TAG: Lazy<Regex> = Lazy::new(|| Regex::new(r"<(/?)([A-Za-z][\w:.\-]*)([^>]*?)(/?)>|([^<]+)").unwrap());
    struct Span { skip: bool, time: Option<(i64, i64)>, text: String }
    let mut rows = Vec::new();
    for p in P.captures_iter(ttml) {
        let mut stack: Vec<Span> = Vec::new();
        let mut pieces: Vec<(i64, i64, String)> = Vec::new();
        let mut plain = String::new();
        for t in TAG.captures_iter(&p[2]) {
            if let Some(text) = t.get(5) {
                if stack.iter().any(|s| s.skip) { continue }
                let text = unescape(text.as_str());
                if let Some(s) = stack.iter_mut().rev().find(|s| s.time.is_some()) { s.text += &text }
                else if text.trim().is_empty() { pieces.push((0, 0, " ".into())) }
                else { plain += &text }
                continue;
            }
            let name = t[2].to_ascii_lowercase();
            if name == "br" { pieces.push((0, 0, " ".into())); continue }
            if name != "span" || &t[4] == "/" { continue }
            if &t[1] == "/" {
                if let Some(Span { skip: false, time: Some((b, e)), text }) = stack.pop() { pieces.push((b, e, text)) }
                continue;
            }
            let skip = attr(&t[3], "ttm:role").is_some() || stack.last().is_some_and(|s| s.skip);
            let time = attr(&t[3], "begin").and_then(|b| ttml_time(&b))
                .map(|b| (b, attr(&t[3], "end").and_then(|e| ttml_time(&e)).unwrap_or(b).max(b)));
            stack.push(Span { skip, time, text: String::new() });
        }
        if let Some(row) = word_row(&pieces) { rows.push(row) }
        else if let Some(b) = attr(&p[1], "begin").and_then(|b| ttml_time(&b)) {
            let words = plain.split_whitespace().collect::<Vec<_>>().join(" ");
            if !words.is_empty() { rows.push(format!("[{}]{}", stamp(b), words)) }
        }
    }
    rows.join("\n")
}

fn ms(min: &str, sec: &str, frac: &str) -> i64 {
    let f = if frac.is_empty() { 0 } else { format!("{frac}00")[..3].parse::<i64>().unwrap_or(0) };
    min.parse::<i64>().unwrap_or(0) * 60_000 + sec.parse::<i64>().unwrap_or(0) * 1000 + f
}

/// [mm:ss.xx] lines (several stamps per line allowed); enhanced-LRC <mm:ss.xx> word stamps become karaoke marks.
pub fn parse_lrc(text: &str) -> Vec<SyncedLine> {
    static LINE: Lazy<Regex> = Lazy::new(|| Regex::new(r"^((?:\[\d+:\d+(?:[.:]\d+)?])+)\s*(.*)$").unwrap());
    static STAMP: Lazy<Regex> = Lazy::new(|| Regex::new(r"\[(\d+):(\d+)(?:[.:](\d+))?]").unwrap());
    static WORD: Lazy<Regex> = Lazy::new(|| Regex::new(r"<(\d+):(\d+)(?:[.:](\d+))?>").unwrap());
    static WS: Lazy<Regex> = Lazy::new(|| Regex::new(r"\s+").unwrap());
    let mut out = Vec::new();
    for line in text.lines() {
        let Some(m) = LINE.captures(line.trim()) else { continue };
        let raw = m[2].trim().to_string();
        let mut marks = Vec::new();
        let mut clean = String::new();
        let mut last = 0;
        for w in WORD.captures_iter(&raw) {
            let whole = w.get(0).unwrap();
            clean.push_str(&raw[last..whole.start()]);
            last = whole.end();
            marks.push((ms(&w[1], &w[2], w.get(3).map(|x| x.as_str()).unwrap_or("")), WS.replace_all(clean.trim_start(), " ").chars().count()));
        }
        clean.push_str(&raw[last..]);
        let words = WS.replace_all(&clean, " ").trim().to_string();
        let len = words.chars().count();
        for s in STAMP.captures_iter(&m[1]) {
            let t = ms(&s[1], &s[2], s.get(3).map(|x| x.as_str()).unwrap_or(""));
            out.push(SyncedLine { time: t, text: words.clone(), marks: marks.iter().copied().filter(|m| m.1 <= len).collect() });
        }
    }
    out.sort_by_key(|l| l.time);
    out
}

/// Karaoke fill — identical to the phone (data/Models.kt Karaoke).
pub mod karaoke {
    use super::SyncedLine;
    const VOWELS: &str = "aeiouyáéíóúàèìòùäëïöüâêîôûåæøœąęаеєиіїоуюяыэё";

    fn words_end(lines: &[SyncedLine], i: usize) -> i64 {
        let line = &lines[i];
        let len = line.text.chars().count();
        let last = *line.marks.last().unwrap();
        if last.1 >= len { return last.0 }
        let next = lines.get(i + 1).map(|l| l.time).unwrap_or(i64::MAX);
        next.min(last.0 + (len - last.1) as i64 * 90 + 300)
    }

    pub fn weights(text: &str) -> Vec<f64> {
        text.chars().map(|ch| {
            let c = ch.to_lowercase().next().unwrap_or(ch);
            if VOWELS.contains(c) { 1.0 }
            else if c as u32 >= 0x2E80 && c.is_alphabetic() { 1.0 }
            else if c.is_alphanumeric() { 0.25 }
            else if matches!(c, ',' | ';' | ':' | '—' | '–') { 0.8 }
            else { 0.0 }
        }).collect()
    }

    pub fn pace(lines: &[SyncedLine]) -> f64 {
        let mut r: Vec<f64> = (0..lines.len()).filter_map(|i| {
            let units: f64 = weights(&lines[i].text).iter().sum();
            let next = lines.get(i + 1)?.time;
            if units < 2.0 { None } else { Some((next - lines[i].time) as f64 / units) }
        }).collect();
        r.sort_by(|a, b| a.partial_cmp(b).unwrap());
        r.get((r.len() as f64 * 0.35) as usize).copied().unwrap_or(260.0).clamp(110.0, 700.0)
    }

    /// Time and character offset at each change of speed. Equal times skip silent characters.
    pub fn timeline(lines: &[SyncedLine], i: usize, pace: f64) -> Vec<(i64, usize)> {
        let line = &lines[i];
        let weights = weights(&line.text);
        let len = weights.len();
        if !line.marks.is_empty() {
            let mut marks = line.marks.clone();
            marks.push((words_end(lines, i), len));
            let mut seen = std::collections::HashSet::new();
            marks.retain(|m| seen.insert(m.1));
            marks.sort_by_key(|m| m.0);
            return marks;
        }
        let units: f64 = weights.iter().sum();
        let gap = (lines.get(i + 1).map(|l| l.time).unwrap_or(line.time + 6000) - line.time) as f64;
        if units == 0.0 {
            return vec![(line.time, 0), (line.time + (gap * 0.9).max(300.0).round() as i64, len)];
        }
        let est = units * pace;
        let duration = (if gap <= est * 1.4 { gap * 0.92 } else { est }).clamp(300.0, (gap * 0.95).max(300.0));
        let mut points = vec![(line.time, 0)];
        let mut elapsed = 0.0;
        for (index, weight) in weights.iter().enumerate() {
            elapsed += weight;
            let time = line.time + (duration * elapsed / units).round() as i64;
            points.push((time, index + 1));
        }
        points
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    fn position(points: &[(i64, usize)], time: i64) -> f64 {
        let next = points.partition_point(|p| p.0 <= time);
        if next == 0 { return 0.0 }
        let (t, offset) = points[next - 1];
        let Some(&(end, target)) = points.get(next) else { return offset as f64 };
        offset as f64 + (target as f64 - offset as f64) * (time - t) as f64 / (end - t) as f64
    }

    #[test] fn syllables() {
        let l = parse_lrc("[00:00.00]la la la la\n[00:01.00]la la la la\n[00:02.00]la la la la\n[00:10.00]la la la la\n[00:11.00]x");
        let pace = karaoke::pace(&l);
        assert!((pace - 200.0).abs() < 0.01);
        assert!((position(&karaoke::timeline(&l, 2, pace), 2_500) - 6.0).abs() < 0.01);
        assert!((position(&karaoke::timeline(&l, 2, pace), 3_000) - 11.0).abs() < 0.01);
        assert!((position(&karaoke::timeline(&l, 0, pace), 460) - 6.0).abs() < 0.01);
    }
    #[test] fn better_lyrics_ttml() {
        let ttml = r#"<tt><head><metadata><ttm:agent xml:id="v1"/></metadata></head><body><div>
<p begin="7.926" end="9.318"><span begin="7.926" end="8.342">First</span> <span begin="8.342" end="8.826">things</span> <span begin="9.0" end="9.318">first</span></p>
<p begin="00:01:02.500" end="00:01:04.000"><span begin="1:02.500" end="1:03.000">Be</span><span begin="1:03.000" end="1:03.400">liev</span><span begin="1:03.400" end="1:04.000">er&apos;s</span><span ttm:role="x-bg" begin="1:03.5" end="1:04"><span begin="1:03.5" end="1:04">(ooh)</span></span></p>
<p begin="70.0" end="72.0">Just a line</p></div></body></tt>"#;
        let lrc = ttml_to_lrc(ttml);
        assert_eq!(lrc, "[00:07.926]<00:07.926>First <00:08.342>things<00:08.826> <00:09.000>first<00:09.318>\n[01:02.500]<01:02.500>Be<01:03.000>liev<01:03.400>er's<01:04.000>\n[01:10.000]Just a line");
        let l = parse_lrc(&lrc);
        assert_eq!(l[0].text, "First things first");
        assert_eq!(l[0].marks, vec![(7926, 0), (8342, 6), (8826, 12), (9000, 13), (9318, 18)]);
        assert_eq!(l[1].text, "Believer's");
        assert!(l[2].marks.is_empty());
    }
    #[test] fn youtube_timed_lines() {
        let o: serde_json::Value = serde_json::from_str(r#"{"contents":{"x":[{"timedLyricsModel":{"lyricsData":{"timedLyricsData":[
            {"lyricLine":"♪","cueRange":{"startTimeMilliseconds":"0","endTimeMilliseconds":"14550"}},
            {"lyricLine":"Коли настане  день","cueRange":{"startTimeMilliseconds":"14550","endTimeMilliseconds":"21110"}},
            {"lyricLine":"Закінчиться війна","cueRange":{"startTimeMilliseconds":"21110"}},
            {"lyricLine":"Там загубив себе","cueRange":{"startTimeMilliseconds":"27470"}}],
            "sourceMessage":"Source: Musixmatch"}}}]}}"#).unwrap();
        let l = youtube_lines(&o).unwrap();
        assert_eq!(l.source, "YouTube Music (Musixmatch)");
        assert_eq!(l.text, "Коли настане день\nЗакінчиться війна\nТам загубив себе");
        let s = l.synced.unwrap();
        assert_eq!((s[0].time, s[0].text.as_str()), (0, ""));
        assert_eq!((s[1].time, s[1].text.as_str()), (14550, "Коли настане день"));
        assert_eq!(youtube_source("Джерело: LyricFind"), "YouTube Music (LyricFind)");
    }
    fn lines(v: &[(i64, &str)]) -> Vec<SyncedLine> { v.iter().map(|(t, s)| SyncedLine { time: t * 1000, text: (*s).into(), marks: vec![] }).collect() }
    fn of(source: &str, v: &[(i64, &str)]) -> Lyrics { let s = lines(v); Lyrics { text: s.iter().map(|x| x.text.clone()).collect::<Vec<_>>().join("\n"), source: source.into(), synced: Some(s) } }

    #[test] fn silences_are_filled_from_another_source() {
        // The first source leaves out the chorus that is sung again at 40 s; the second one is a second late.
        let song = [(10, "One two three four"), (14, "Five six seven eight"), (18, "Run run run away"), (60, "Nine ten eleven twelve"), (64, "And so it ends")];
        let mut a = lines(&song);
        let b = lines(&[(11, "One two three four"), (15, "Five six seven eight"), (19, "Run run run away"), (41, "Run run run away"), (45, "Run run"), (61, "Nine ten eleven twelve"), (65, "And so it ends")]);
        fill(&mut a, &b);
        assert_eq!(a.iter().map(|x| (x.time / 1000, x.text.as_str())).collect::<Vec<_>>()[3..5], [(40, "Run run run away"), (44, "Run run")]);
        assert_eq!(a.len(), 7);
        // Once filled, again nothing.
        let n = a.clone(); fill(&mut a, &b); assert_eq!(a, n);
        // A line that is told in two is not told again.
        let mut a = lines(&[(5, "Mama just killed a man"), (12, "Put a gun against his head"), (20, "Pulled my trigger now he's dead"), (28, "Mama life had just begun")]);
        let n = a.clone();
        fill(&mut a, &lines(&[(5, "Mama"), (8, "just killed a man"), (12, "Put a gun against his head"), (20, "Pulled my trigger now he's dead"), (28, "Mama life had just begun")]));
        assert_eq!(a, n);
    }
    #[test] fn hidden_words_come_back() {
        let mut a = vec![SyncedLine { time: 5000, text: "I wanna **** you slow".into(), marks: vec![(5000, 0), (5200, 2), (5500, 8), (6000, 13), (6300, 17), (6900, 21)] }];
        unmask(&mut a, &lines(&[(3, "I wanna be with you"), (5, "I wanna love you slow")]));
        assert_eq!((a[0].text.as_str(), &a[0].marks[2..4]), ("I wanna love you slow", &[(5500, 8), (6000, 13)][..]));
        let mut a = vec![SyncedLine { time: 5000, text: "Oh *** it all".into(), marks: vec![(5000, 0), (5200, 3), (5500, 7), (6000, 13)] }];
        unmask(&mut a, &lines(&[(6, "Oh forget it all")]));
        assert_eq!((a[0].text.as_str(), a[0].marks.clone()), ("Oh forget it all", vec![(5000, 0), (5200, 3), (5500, 10), (6000, 16)]));
        // Another line is not put in its place.
        let mut a = lines(&[(5, "Type of *** you could never")]); let n = a.clone();
        unmask(&mut a, &lines(&[(5, "Type of song you should never")])); assert_eq!(a, n);
    }
    #[test] fn wrong_times_are_only_text() {
        let good: Vec<(i64, String)> = (0..30).map(|i| (10 + i * 6, format!("line number {i} of the song here"))).collect();
        let bad: Vec<(i64, String)> = (0..30).map(|i| (10 + i * 2, format!("line number {i} of the song here"))).collect();
        let l = |s: &str, v: &[(i64, String)]| of(s, &v.iter().map(|(t, x)| (*t, x.as_str())).collect::<Vec<_>>());
        let out = together(vec![l("bad", &bad), l("good", &good)], Some(200));
        assert_eq!((out[0].source.as_str(), out[0].synced.is_some(), out[1].synced.is_some()), ("good", true, false));
        // Alone it is caught by the length of the song: 7 words every second and a half, and then two minutes of nothing.
        let hasty: Vec<(i64, String)> = (0..40).map(|i| (10 + i, format!("line number {i} of the song here"))).collect();
        assert!(together(vec![l("bad", &hasty)], Some(200))[0].synced.is_none());
        assert!(together(vec![l("rap", &hasty)], Some(60))[0].synced.is_some(), "a fast song that is over");
    }
    #[test] fn the_whole_song_comes_before_word_times() {
        let mut short = of("words", &[(10, "a b c d"), (14, "e f g h"), (18, "i j k l")]);
        for x in short.synced.as_mut().unwrap() { x.marks = vec![(x.time, 0), (x.time + 1500, 7)] }
        let full = of("lines", &[(11, "a b c d"), (15, "e f g h"), (17, "i j k l"), (17, "m n o p"), (18, "q r s t"), (19, "u v w x")]);
        let out = together(vec![short.clone(), full.clone()], None);
        assert_eq!(out[0].source, "lines", "{out:?}");
        let out = together(vec![of("lines", &[(10, "a b c d"), (14, "e f g h"), (18, "i j k l")]), short], None);
        assert_eq!(out[0].source, "words");
    }
    #[test] fn netease_yrc() {
        let yrc = "{\"t\":0,\"c\":[{\"tx\":\"作词: \"}]}\n[7850,1560](7850,510,0)First (8360,450,0)things (8810,600,0)first";
        assert_eq!(yrc_to_lrc(yrc), "[00:07.850]<00:07.850>First <00:08.360>things <00:08.810>first<00:09.410>");
        assert!(!rushed(yrc));
        assert!(rushed("[21469,1637](21469,500,0)З(21969,34,0)а(22003,34,0)к(22037,33,0)і(22070,34,0)н"));
    }
    #[test] fn word_timings() {
        let l = parse_lrc("[00:01.00]<00:01.00>Hello <00:01.50>bright <00:03.50>world<00:04.00>\n[00:06.00]x");
        assert_eq!(l[0].text, "Hello bright world");
        assert!((position(&karaoke::timeline(&l, 0, 260.0), 2_500) - 9.5).abs() < 0.01);
        assert!((position(&karaoke::timeline(&l, 0, 260.0), 4_000) - 18.0).abs() < 0.01);
    }
}
