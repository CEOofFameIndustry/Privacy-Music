//! YouTube Music catalogue + streams through RustyPipe, with all of its traffic sent through the firewall proxy.
//! No cookies, no account, no on-disk cache of YouTube session data (visitor data lives in memory only).
use crate::model::{Item, Ref, Shelf, Song};
use crate::tr;
use anyhow::{anyhow, Result};
use once_cell::sync::OnceCell;
use rustypipe::client::RustyPipe;
use rustypipe::model::richtext::ToPlaintext;
use rustypipe::model::{AlbumItem, ArtistId, ArtistItem, MusicItem, MusicPlaylistItem, Thumbnail, TrackItem};

static RP: OnceCell<RustyPipe> = OnceCell::new();

pub fn init() -> Result<()> {
    let rp = RustyPipe::builder()
        .no_storage()     // nothing about the YouTube session is written to disk
        .no_reporter()    // no error reports
        .no_botguard()
        .unauthenticated()
        .build_with_client(crate::firewall::client_builder())?;
    let _ = RP.set(rp);
    Ok(())
}

fn rp() -> rustypipe::client::RustyPipeQuery {
    let q = RP.get().expect("yt not initialised").query();
    let s = crate::settings::get();
    let q = match s.hl.parse() { Ok(l) => q.lang(l), Err(_) => q };
    match s.gl.parse() { Ok(c) => q.country(c), Err(_) => q }
}

/// rustypipe can panic instead of returning an error (with no network at all it unwraps the failed fetch of its
/// session token). Each call runs as its own task, so that becomes an ordinary error here: the page says
/// "no connection" and the background loops (next song, radio) keep running, instead of the window closing.
async fn guarded<T: Send + 'static>(f: impl std::future::Future<Output = Result<T>> + Send + 'static) -> Result<T> {
    match tokio::spawn(f).await {
        Ok(r) => r,
        Err(e) if e.is_panic() => Err(anyhow!(tr!("Немає з'єднання з YouTube. Перевірте інтернет."))),
        Err(e) => Err(anyhow!("{e}")),
    }
}

fn offline() -> Result<()> {
    if crate::settings::get().offline { Err(anyhow!(tr!("Офлайн-режим: мережу вимкнено в налаштуваннях приватності"))) } else { Ok(()) }
}

/// Largest thumbnail, resized on Google's image servers to `size` px where the URL allows it.
pub fn thumb(t: &[Thumbnail], size: u32) -> Option<String> {
    let best = t.iter().max_by_key(|t| t.width)?;
    Some(resize(&best.url, size))
}

/// Artwork in full quality for big views (YouTube Music covers come resizable from Google's image server).
pub fn hq(url: Option<&str>) -> Option<String> {
    let u = url?;
    Some(if u.contains("i.ytimg.com/vi/") {
        // Video thumbnails: the 720p frame instead of the small default one.
        let id = u.split("/vi/").nth(1).and_then(|r| r.split('/').next()).unwrap_or("");
        format!("https://i.ytimg.com/vi/{id}/hq720.jpg")
    } else { resize(u, 1200) })
}

pub fn resize(url: &str, size: u32) -> String {
    if (url.contains("googleusercontent.com") || url.contains("ggpht.com")) && url.contains("=w") {
        let base = url.split("=w").next().unwrap_or(url);
        format!("{base}=w{size}-h{size}-l90-rj")
    } else { url.to_string() }
}

fn refs(a: &[ArtistId]) -> Vec<Ref> { a.iter().map(|a| Ref { name: a.name.clone(), id: a.id.clone() }).collect() }

pub fn song(t: &TrackItem) -> Song {
    Song {
        id: t.id.clone(), title: t.name.clone(), artists: refs(&t.artists),
        album: t.album.as_ref().map(|a| Ref { name: a.name.clone(), id: Some(a.id.clone()) }),
        duration: t.duration, thumbnail: thumb(&t.cover, 544),
    }
}

fn album(a: &AlbumItem) -> Item {
    Item::Album { id: a.id.clone(), title: a.name.clone(), artists: refs(&a.artists), year: a.year, thumbnail: thumb(&a.cover, 400) }
}

fn artist(a: &ArtistItem) -> Item {
    let sub = a.subscriber_count.map(|n| tr!("{0} підписників", compact(n))).unwrap_or_else(|| tr!("Виконавець"));
    Item::Artist { id: a.id.clone(), name: a.name.clone(), subtitle: sub, thumbnail: thumb(&a.avatar, 400) }
}

fn playlist(p: &MusicPlaylistItem) -> Item {
    let mut sub = Vec::new();
    if let Some(c) = &p.channel { sub.push(c.name.clone()) }
    if let Some(n) = p.track_count { sub.push(tr!("{0} треків", n)) }
    Item::Playlist { id: p.id.clone(), title: p.name.clone(), subtitle: sub.join(" • "), thumbnail: thumb(&p.thumbnail, 400) }
}

fn music_item(m: &MusicItem) -> Option<Item> {
    Some(match m {
        MusicItem::Track(t) => Item::Song(song(t)),
        MusicItem::Album(a) => album(a),
        MusicItem::Artist(a) => artist(a),
        MusicItem::Playlist(p) => playlist(p),
        _ => return None,
    })
}

/// Keeps the first of every group with the same key. Lists are drawn keyed, and Dioxus panics ("invalid key") when a
/// keyed list with a repeated key changes, so nothing from YouTube may reach the UI with repeats.
fn unique<T, K: std::hash::Hash + Eq>(items: impl IntoIterator<Item = T>, key: impl Fn(&T) -> K) -> Vec<T> {
    let mut seen = std::collections::HashSet::new();
    items.into_iter().filter(|x| seen.insert(key(x))).collect()
}
fn unique_items(items: impl IntoIterator<Item = Item>) -> Vec<Item> { unique(items, Item::key) }

pub fn compact(n: u64) -> String {
    match n { n if n >= 1_000_000 => format!("{:.1}M", n as f64 / 1e6), n if n >= 1_000 => format!("{:.0}K", n as f64 / 1e3), n => n.to_string() }
}

pub async fn search(q: &str) -> Result<Vec<Item>> { let q = q.to_string(); guarded(async move { search_raw(&q).await }).await }
async fn search_raw(q: &str) -> Result<Vec<Item>> {
    offline()?;
    let r = rp().music_search_main(q).await?;
    Ok(r.items.items.iter().filter_map(music_item).collect())
}

/// Search like YouTube Music's results page: songs, artists, albums and playlists sections (fetched in parallel).
pub async fn search_all(q: &str) -> Result<Vec<Shelf>> { let q = q.to_string(); guarded(async move { search_all_raw(&q).await }).await }
async fn search_all_raw(q: &str) -> Result<Vec<Shelf>> {
    offline()?;
    let r = rp();
    let (t, ar, al, pl) = tokio::join!(r.music_search_tracks(q), r.music_search_artists(q), r.music_search_albums(q), r.music_search_playlists(q, false));
    let mut out = Vec::new();
    if let Ok(t) = t { if !t.items.items.is_empty() { out.push(Shelf { id: Some("songs".into()), title: tr!("Пісні"), items: unique_items(t.items.items.iter().map(|x| Item::Song(song(x)))), list: true }) } }
    if let Ok(a) = ar { if !a.items.items.is_empty() { out.push(Shelf { id: Some("artists".into()), title: tr!("Виконавці"), items: unique_items(a.items.items.iter().map(artist)), list: false }) } }
    if let Ok(a) = al { if !a.items.items.is_empty() { out.push(Shelf { id: Some("albums".into()), title: tr!("Альбоми"), items: unique_items(a.items.items.iter().map(album)), list: false }) } }
    if let Ok(p) = pl { if !p.items.items.is_empty() { out.push(Shelf { id: Some("playlists".into()), title: tr!("Плейлисти"), items: unique_items(p.items.items.iter().map(playlist)), list: false }) } }
    if out.is_empty() { return Err(anyhow!(tr!("Нічого не знайдено"))) }
    Ok(out)
}

pub async fn search_songs(q: &str) -> Result<Vec<Song>> { let q = q.to_string(); guarded(async move { search_songs_raw(&q).await }).await }
async fn search_songs_raw(q: &str) -> Result<Vec<Song>> {
    offline()?;
    let r = rp().music_search_tracks(q).await?;
    Ok(unique(r.items.items.iter().map(song), |s| s.id.clone()))
}

pub async fn suggestions(q: &str) -> Result<(Vec<String>, Vec<Item>)> { let q = q.to_string(); guarded(async move { suggestions_raw(&q).await }).await }
async fn suggestions_raw(q: &str) -> Result<(Vec<String>, Vec<Item>)> {
    offline()?;
    let s = rp().music_search_suggestion(q).await?;
    Ok((unique(s.terms, String::clone), unique_items(s.items.iter().filter_map(music_item))))
}

/// "Explore": new releases, charts, moods & genres.
pub async fn explore() -> Result<Vec<Shelf>> {  guarded(async move { explore_raw().await }).await }
async fn explore_raw() -> Result<Vec<Shelf>> {
    offline()?;
    let q = rp();
    let mut shelves = Vec::new();
    if let Ok(albums) = q.music_new_albums().await {
        shelves.push(Shelf { id: Some("new".into()), title: tr!("Нові альбоми й сингли"), items: albums.iter().map(album).collect(), list: false });
    }
    if let Ok(c) = q.music_charts(None).await {
        if !c.top_tracks.is_empty() { shelves.push(Shelf { id: Some("top_tracks".into()), title: tr!("Топ треків"), items: unique_items(c.top_tracks.iter().take(20).map(|t| Item::Song(song(t)))), list: true }) }
        if !c.artists.is_empty() { shelves.push(Shelf { id: Some("top_artists".into()), title: tr!("Топ виконавців"), items: c.artists.iter().map(artist).collect(), list: false }) }
        if !c.playlists.is_empty() { shelves.push(Shelf { id: Some("charts".into()), title: tr!("Чарти"), items: c.playlists.iter().map(playlist).collect(), list: false }) }
    }
    Ok(shelves)
}

pub struct AlbumPage { pub title: String, pub artists: Vec<Ref>, pub subtitle: String, pub thumbnail: Option<String>, pub description: Option<String>, pub songs: Vec<Song> }

pub async fn album_page(id: &str) -> Result<AlbumPage> { let id = id.to_string(); guarded(async move { album_page_raw(&id).await }).await }
async fn album_page_raw(id: &str) -> Result<AlbumPage> {
    offline()?;
    let a = rp().music_album(id).await?;
    let cover = thumb(&a.cover, 720);
    let songs = a.tracks.iter().map(|t| { let mut s = song(t); if s.thumbnail.is_none() { s.thumbnail = cover.clone() } s }).collect();
    Ok(AlbumPage {
        title: a.name.clone(), artists: refs(&a.artists), thumbnail: cover,
        subtitle: [Some(format!("{:?}", a.album_type)), a.year.map(|y| y.to_string())].into_iter().flatten().collect::<Vec<_>>().join(" • "),
        description: a.description.as_ref().map(|d| d.to_plaintext()), songs,
    })
}

pub async fn playlist_page(id: &str) -> Result<AlbumPage> { let id = id.to_string(); guarded(async move { playlist_page_raw(&id).await }).await }
async fn playlist_page_raw(id: &str) -> Result<AlbumPage> {
    offline()?;
    let q = rp();
    let mut p = q.music_playlist(id).await?;
    let _ = p.tracks.extend_limit(&q, 300).await;
    Ok(AlbumPage {
        title: p.name.clone(), artists: p.channel.as_ref().map(|c| vec![Ref { name: c.name.clone(), id: Some(c.id.clone()) }]).unwrap_or_default(),
        subtitle: p.track_count.map(|n| tr!("{0} треків", n)).unwrap_or_default(), thumbnail: thumb(&p.thumbnail, 720),
        description: p.description.as_ref().map(|d| d.to_plaintext()), songs: p.tracks.items.iter().map(song).collect(),
    })
}

pub struct ArtistPage { pub name: String, pub image: Option<String>, pub description: Option<String>, pub subscribers: Option<String>, pub radio: Option<String>, pub shelves: Vec<Shelf> }

pub async fn artist_page(id: &str) -> Result<ArtistPage> { let id = id.to_string(); guarded(async move { artist_page_raw(&id).await }).await }
async fn artist_page_raw(id: &str) -> Result<ArtistPage> {
    offline()?;
    // The whole discography (all albums and singles, not only the first row YouTube shows); the short page if that fails.
    let a = match rp().music_artist(id, true).await { Ok(a) => a, Err(_) => rp().music_artist(id, false).await? };
    let mut shelves = Vec::new();
    if !a.tracks.is_empty() { shelves.push(Shelf { id: None, title: tr!("Популярні пісні"), items: a.tracks.iter().map(|t| Item::Song(song(t))).collect(), list: true }) }
    use rustypipe::model::AlbumType;
    let (singles, albums): (Vec<_>, Vec<_>) = a.albums.iter().partition(|x| matches!(x.album_type, AlbumType::Single | AlbumType::Ep));
    if !albums.is_empty() { shelves.push(Shelf { id: Some("albums".into()), title: tr!("Альбоми"), items: albums.into_iter().map(album).collect(), list: false }) }
    if !singles.is_empty() { shelves.push(Shelf { id: Some("singles".into()), title: tr!("Сингли й EP"), items: singles.into_iter().map(album).collect(), list: false }) }
    if !a.playlists.is_empty() { shelves.push(Shelf { id: None, title: tr!("Плейлисти"), items: a.playlists.iter().map(playlist).collect(), list: false }) }
    if !a.similar_artists.is_empty() { shelves.push(Shelf { id: None, title: tr!("Схожі виконавці"), items: a.similar_artists.iter().map(artist).collect(), list: false }) }
    Ok(ArtistPage {
        name: a.name.clone(), image: thumb(&a.header_image, 1080), description: a.description.clone(),
        subscribers: a.subscriber_count.map(|n| tr!("{0} підписників", compact(n))), radio: a.radio_id.clone(), shelves,
    })
}

/// Endless "radio" for a song (what YouTube Music plays after it).
pub async fn radio(video_id: &str) -> Result<Vec<Song>> { let video_id = video_id.to_string(); guarded(async move { radio_raw(&video_id).await }).await }
async fn radio_raw(video_id: &str) -> Result<Vec<Song>> {
    offline()?;
    Ok(rp().music_radio_track(video_id).await?.items.iter().map(song).collect())
}

pub async fn radio_playlist(id: &str) -> Result<Vec<Song>> { let id = id.to_string(); guarded(async move { radio_playlist_raw(&id).await }).await }
async fn radio_playlist_raw(id: &str) -> Result<Vec<Song>> {
    offline()?;
    Ok(rp().music_radio(id).await?.items.iter().map(song).collect())
}

pub async fn related(video_id: &str) -> Result<Vec<Shelf>> { let video_id = video_id.to_string(); guarded(async move { related_raw(&video_id).await }).await }
async fn related_raw(video_id: &str) -> Result<Vec<Shelf>> {
    offline()?;
    let q = rp();
    let d = q.music_details(video_id).await?;
    // Some tracks have no "related" page (YouTube answers "No extra content available"): use their radio instead.
    let r = match d.related_id { Some(rid) => q.music_related(&rid).await.ok(), None => None };
    let Some(r) = r else {
        let songs: Vec<Item> = radio(video_id).await.unwrap_or_default().into_iter().filter(|x| x.id != video_id).take(25).map(Item::Song).collect();
        return Ok(if songs.is_empty() { vec![] } else { vec![Shelf { id: None, title: tr!("Вам також може сподобатися"), items: songs, list: true }] });
    };
    let mut s = Vec::new();
    if !r.tracks.is_empty() { s.push(Shelf { id: None, title: tr!("Вам також може сподобатися"), items: r.tracks.iter().map(|t| Item::Song(song(t))).collect(), list: true }) }
    if !r.artists.is_empty() { s.push(Shelf { id: None, title: tr!("Схожі виконавці"), items: r.artists.iter().map(artist).collect(), list: false }) }
    if !r.albums.is_empty() { s.push(Shelf { id: None, title: tr!("Альбоми"), items: r.albums.iter().map(album).collect(), list: false }) }
    if !r.playlists.is_empty() { s.push(Shelf { id: None, title: tr!("Плейлисти"), items: r.playlists.iter().map(playlist).collect(), list: false }) }
    Ok(s)
}

/// Plain lyrics from YouTube Music (with the "Source: …" footer).
/// The id of the song's lyrics tab (None: YouTube Music has no lyrics for it).
pub async fn lyrics_id(video_id: &str) -> Result<Option<String>> {
    let video_id = video_id.to_string();
    guarded(async move { offline()?; Ok(rp().music_details(&video_id).await?.lyrics_id) }).await
}
/// The lyrics tab as plain text and its footer ("Source: Musixmatch"). None: the tab is there, but says that there are none.
pub async fn lyrics_by_id(lyrics_id: &str) -> Result<Option<(String, String)>> {
    let id = lyrics_id.to_string();
    guarded(async move {
        offline()?;
        match rp().music_lyrics(&id).await {
            Ok(l) => Ok(Some((l.body, l.footer))),
            Err(rustypipe::error::Error::Extraction(rustypipe::error::ExtractionError::NotFound { .. })) => Ok(None),
            Err(e) => Err(e.into()),
        }
    }).await
}

/// Full song info (for opening a youtube link).
pub async fn track(video_id: &str) -> Result<Song> { let video_id = video_id.to_string(); guarded(async move { track_raw(&video_id).await }).await }
async fn track_raw(video_id: &str) -> Result<Song> {
    offline()?;
    Ok(song(&rp().music_details(video_id).await?.track))
}

/// Parses a music.youtube.com / youtu.be / youtube.com link.
pub fn parse_link(text: &str) -> Option<(char, String)> {
    let re_v = regex::Regex::new(r"(?:v=|youtu\.be/)([A-Za-z0-9_-]{11})").ok()?;
    let re_l = regex::Regex::new(r"list=([A-Za-z0-9_-]+)").ok()?;
    let re_b = regex::Regex::new(r"browse/((?:MPREb|UC)[A-Za-z0-9_-]+)").ok()?;
    let re_c = regex::Regex::new(r"channel/(UC[A-Za-z0-9_-]+)").ok()?;
    if let Some(c) = re_v.captures(text) { return Some(('v', c[1].to_string())) }
    if let Some(c) = re_l.captures(text) { return Some(('p', c[1].to_string())) }
    if let Some(c) = re_b.captures(text) { let id = c[1].to_string(); return Some((if id.starts_with("UC") { 'r' } else { 'a' }, id)) }
    re_c.captures(text).map(|c| ('r', c[1].to_string()))
}


/// Genres and moods for the Search page (id, name, tile colour).
pub async fn genres() -> Result<Vec<(String, String, u32)>> {  guarded(async move { genres_raw().await }).await }
async fn genres_raw() -> Result<Vec<(String, String, u32)>> {
    offline()?;
    Ok(unique(rp().music_genres().await?.into_iter().map(|g| (g.id, g.name, g.color)), |g| g.0.clone()))
}
/// A genre's page: its sections of playlists.
pub async fn genre(id: &str) -> Result<Vec<Shelf>> { let id = id.to_string(); guarded(async move { genre_raw(&id).await }).await }
async fn genre_raw(id: &str) -> Result<Vec<Shelf>> {
    offline()?;
    let g = rp().music_genre(id).await?;
    Ok(g.sections.iter().filter(|s| !s.playlists.is_empty()).map(|s| Shelf { id: None, title: s.name.clone(), items: s.playlists.iter().map(playlist).collect(), list: false }).collect())
}

// ---------- about the song: views, likes, date, description, comments (like YouTube Music) ----------
#[derive(Clone, Debug, PartialEq, Default)]
pub struct CommentItem { pub author: String, pub avatar: Option<String>, pub text: String, pub likes: u32, pub date: String, pub replies: u32, pub pinned: bool, pub hearted: bool, pub by_owner: bool,
    /// Continuation for this comment's replies (open the thread with more_comments()).
    pub reply_token: Option<String> }
#[derive(Clone, Debug, PartialEq, Default)]
pub struct SongInfo { pub views: u64, pub likes: Option<u32>, pub date: Option<String>, pub channel: String, pub description: String,
    pub comment_count: Option<u64>, pub comments: Vec<CommentItem>, pub more: Option<String>, pub visitor: Option<String> }

fn comment(c: &rustypipe::model::Comment) -> CommentItem {
    // Avatars can come without the scheme ("//yt3.ggpht.com/…").
    let avatar = c.author.as_ref().and_then(|a| thumb(&a.avatar, 88)).map(|u| if u.starts_with("//") { format!("https:{u}") } else { u });
    CommentItem { author: c.author.as_ref().map(|a| a.name.clone()).unwrap_or_default(), avatar,
        text: c.text.to_plaintext(), likes: c.like_count.unwrap_or(0), date: c.publish_date_txt.clone(), replies: c.reply_count,
        pinned: c.pinned, hearted: c.hearted, by_owner: c.by_owner, reply_token: c.replies.ctoken.clone() }
}

/// The same guest request YouTube's own page makes for a video; the first comments come with it.
pub async fn song_info(video_id: &str) -> Result<SongInfo> { let video_id = video_id.to_string(); guarded(async move { song_info_raw(&video_id).await }).await }
async fn song_info_raw(video_id: &str) -> Result<SongInfo> {
    offline()?;
    let q = rp();
    let d = q.video_details(video_id).await?;
    let mut top = d.top_comments.clone();
    if top.items.is_empty() && top.ctoken.is_some() { if let Ok(Some(p)) = top.next(&q).await { top = p } }
    Ok(SongInfo { views: d.view_count, likes: d.like_count, date: d.publish_date_txt.clone(), channel: d.channel.name.clone(),
        description: d.description.to_plaintext(), comment_count: top.count.or(d.top_comments.count),
        comments: top.items.iter().map(comment).collect(), more: top.ctoken.clone(), visitor: d.visitor_data.clone() })
}

/// The next page of comments.
pub async fn more_comments(ctoken: &str, visitor: Option<&str>) -> Result<(Vec<CommentItem>, Option<String>)> { let ctoken = ctoken.to_string(); let visitor = visitor.map(str::to_string); guarded(async move { more_comments_raw(&ctoken, visitor.as_deref()).await }).await }
async fn more_comments_raw(ctoken: &str, visitor: Option<&str>) -> Result<(Vec<CommentItem>, Option<String>)> {
    offline()?;
    let p = rp().video_comments(ctoken, visitor).await?;
    Ok((p.items.iter().map(comment).collect(), p.ctoken.clone()))
}

/// An artist's photo (the header only, not the discography).
pub async fn artist_image(id: &str) -> Result<Option<String>> { let id = id.to_string(); guarded(async move { artist_image_raw(&id).await }).await }
async fn artist_image_raw(id: &str) -> Result<Option<String>> {
    offline()?;
    Ok(thumb(&rp().music_artist(id, false).await?.header_image, 544))
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn repeated_results_are_dropped() {
        assert_eq!(unique(["numb", "numb encore", "numb"].map(String::from), String::clone), ["numb", "numb encore"]);
        let s = |id: &str, title: &str| Item::Song(Song { id: id.into(), title: title.into(), artists: vec![], album: None, duration: None, thumbnail: None });
        let out = unique_items([s("a", "first"), s("b", "x"), s("a", "again")]);
        assert_eq!(out.iter().map(|i| i.title()).collect::<Vec<_>>(), ["first", "x"]);
    }
}
