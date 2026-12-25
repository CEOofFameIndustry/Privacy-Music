//! Statistics as a full-window story in the spirit of a year in review: minutes, song and artist №1, the tops, your kind
//! of listener, discoveries, a summary — each card lit by a cover it is about. Computed on this computer; the page they
//! are opened from is stats.rs.
use super::components::*;
use super::*;
use crate::model::Song;
use std::collections::HashMap;

#[derive(Clone, PartialEq, Default)]
pub struct Artist { pub name: String, pub id: Option<String>, pub ms: i64, pub plays: usize, pub thumb: Option<String> }
#[derive(Clone, PartialEq, Default)]
pub struct Wrap {
    pub total_ms: i64, pub streams: usize, pub tracks: usize, pub artists_n: usize, pub skips: usize,
    pub songs: Vec<(Song, usize, i64)>, pub artists: Vec<Artist>,
    pub hours: [i64; 24], pub weekdays: [i64; 7], pub streak: usize, pub best_day: Option<(i64, i64)>, pub new_artists: usize,
    /// When the first play counted here began.
    pub first: Option<i64>,
}

/// Heard for 30 seconds (or nearly to the end, if the song is shorter than that).
pub fn is_stream(r: &(Song, i64, i64)) -> bool { let d = r.0.duration.map(|d| d as i64 * 1000).unwrap_or(0); r.2 >= 30_000 || (d > 0 && d < 30_000 && r.2 >= d * 9 / 10) }

/// Spotify's rules: a stream after 30 s; songs ranked by streams, artists by minutes.
pub fn compute(plays: &[(Song, i64, i64)], from: i64) -> Wrap {
    use chrono::{Datelike, TimeZone, Timelike};
    let rows: Vec<&(Song, i64, i64)> = plays.iter().filter(|p| p.1 >= from && p.2 > 0).collect();
    let mut w = Wrap::default();
    let mut songs: HashMap<String, (Song, usize, i64)> = HashMap::new();
    let mut artists: HashMap<String, Artist> = HashMap::new();
    let mut days: HashMap<i64, i64> = HashMap::new();
    let day_of = |t: i64| chrono::Local.timestamp_millis_opt(t).single().map(|d| d.date_naive());
    for r in &rows {
        let st = is_stream(r);
        w.total_ms += r.2;
        if st { w.streams += 1 } else { w.skips += 1 }
        let e = songs.entry(r.0.id.clone()).or_insert((r.0.clone(), 0, 0));
        if st { e.1 += 1 } e.2 += r.2;
        for a in &r.0.artists {
            let k = a.id.clone().unwrap_or_else(|| a.name.clone());
            let x = artists.entry(k).or_insert(Artist { name: a.name.clone(), id: a.id.clone(), thumb: r.0.thumbnail.clone(), ..Default::default() });
            x.ms += r.2; if st { x.plays += 1 }
        }
        if let Some(t) = chrono::Local.timestamp_millis_opt(r.1).single() {
            w.hours[t.hour() as usize] += r.2;
            w.weekdays[t.weekday().num_days_from_monday() as usize] += r.2;
            *days.entry(t.date_naive().num_days_from_ce() as i64).or_default() += r.2;
        }
    }
    w.first = rows.iter().map(|r| r.1).min();
    w.tracks = songs.len();
    w.artists_n = artists.len();
    let mut s: Vec<_> = songs.into_values().filter(|s| s.1 > 0).collect();
    s.sort_by(|a, b| b.1.cmp(&a.1).then(b.2.cmp(&a.2)));
    w.songs = s;
    let mut a: Vec<_> = artists.into_values().collect();
    a.sort_by(|x, y| y.ms.cmp(&x.ms).then(y.plays.cmp(&x.plays)));
    w.artists = a;
    // Days in a row with music, up to today (or yesterday, if nothing played yet today).
    if let Some(today) = day_of(crate::db::now_ms()).map(|d| d.num_days_from_ce() as i64) {
        let mut d = if days.contains_key(&today) { today } else { today - 1 };
        while days.contains_key(&d) { w.streak += 1; d -= 1 }
    }
    w.best_day = days.iter().max_by_key(|x| *x.1).map(|(d, ms)| {
        let date = chrono::NaiveDate::from_num_days_from_ce_opt(*d as i32).and_then(|n| n.and_hms_opt(12, 0, 0)).and_then(|n| chrono::Local.from_local_datetime(&n).single()).map(|t| t.timestamp_millis()).unwrap_or(0);
        (date, *ms)
    });
    // Artists heard for the first time in this period.
    let mut first: HashMap<String, i64> = HashMap::new();
    for p in plays { for a in &p.0.artists { let k = a.id.clone().unwrap_or_else(|| a.name.clone()); let e = first.entry(k).or_insert(p.1); if p.1 < *e { *e = p.1 } } }
    w.new_artists = if from > 0 { first.values().filter(|t| **t >= from).count() } else { w.artists_n };
    w
}

pub fn pretty(ms: i64) -> String {
    let m = ms / 60_000;
    if ms > 0 && ms < 60_000 { tr!("< 1 хв") } else if m >= 120 && m % 60 == 0 { tr!("{0} год", m / 60) } else if m >= 120 { tr!("{0} год {1} хв", m / 60, m % 60) } else { tr!("{0} хв", m) }
}
pub fn spaced(n: i64) -> String {
    let s = n.to_string(); let mut out = String::new();
    for (i, c) in s.chars().enumerate() { if i > 0 && (s.len() - i) % 3 == 0 { out.push('\u{202f}') } out.push(c) }
    out
}
pub fn persona(w: &Wrap) -> (String, String, &'static str) {
    let peak = (0..24).max_by_key(|h| w.hours[*h]).unwrap_or(20);
    match peak {
        5..=11 => (tr!("Ранкова пташка"), tr!("Музика у вас звучить переважно зранку — найчастіше о {0}:00.", peak), "wb_sunny"),
        12..=17 => (tr!("Денний слухач"), tr!("Ваш саундтрек — посеред дня, найчастіше о {0}:00.", peak), "bolt"),
        18..=22 => (tr!("Вечірній мрійник"), tr!("Найбільше музики у вас увечері — найчастіше о {0}:00.", peak), "auto_awesome"),
        _ => (tr!("Нічна сова"), tr!("Коли всі сплять, ви слухаєте — найчастіше о {0}:00.", peak), "bedtime"),
    }
}
fn weekday(i: usize) -> String { [tr!("понеділок"), tr!("вівторок"), tr!("середа"), tr!("четвер"), tr!("п'ятниця"), tr!("субота"), tr!("неділя")][i.min(6)].clone() }

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Card { Minutes, TopSong, TopSongs, TopArtist, TopArtists, Persona, Discovery, Summary }
pub fn cards(w: &Wrap) -> Vec<Card> {
    let mut v = vec![Card::Minutes];
    if !w.songs.is_empty() { v.push(Card::TopSong) }
    if w.songs.len() >= 3 { v.push(Card::TopSongs) }
    if !w.artists.is_empty() { v.push(Card::TopArtist) }
    if w.artists.len() >= 3 { v.push(Card::TopArtists) }
    v.extend([Card::Persona, Card::Discovery, Card::Summary]);
    v
}

/// Real artist photos for the top artists (one header request per artist, remembered while the app runs).
static PHOTOS: once_cell::sync::Lazy<parking_lot::Mutex<HashMap<String, Option<String>>>> = once_cell::sync::Lazy::new(Default::default);
pub fn with_photos(mut w: Wrap) -> Wrap {
    let p = PHOTOS.lock();
    for a in w.artists.iter_mut().take(10) { if let Some(Some(u)) = a.id.as_ref().and_then(|i| p.get(i)) { a.thumb = Some(u.clone()) } }
    w
}
pub async fn fetch_photos(ids: Vec<String>) -> bool {
    let mut got = false;
    for id in ids {
        if PHOTOS.lock().contains_key(&id) { continue }
        let i2 = id.clone();
        let url = bg(async move { crate::yt::artist_image(&i2).await }).await.ok().flatten();
        PHOTOS.lock().insert(id, url); got = true;
    }
    got
}

#[component]
pub fn WrapCard(card: Card, w: Wrap, period: String) -> Element {
    let st = |i: usize| format!("--i:{i}");
    let body = match card {
        Card::Minutes => {
            let min = w.total_ms / 60_000;
            let days = w.total_ms as f64 / 86_400_000.0;
            rsx! {
                h2 { class: "wr-t", style: st(1), {tr!("Ви слухали")} }
                div { class: "wr-fill" }
                div { class: "wr-huge", style: st(2), {spaced(min)} }
                div { class: "wr-sub", style: st(3), {tr!("хвилин музики")} }
                div { class: "wr-fill" }
                p { class: "wr-p", style: st(4), if days >= 1.0 { {tr!("Це {0} діб без перерви.", format!("{days:.1}"))} } else { {tr!("Це {0} годин без перерви.", w.total_ms / 3_600_000)} } }
                p { class: "wr-p dim", style: st(5), {tr!("{0} прослуховувань • {1} пісень • {2} виконавців", w.streams, w.tracks, w.artists_n)} }
            }
        }
        Card::TopSong => {
            let (s, plays, ms) = w.songs[0].clone();
            rsx! {
                h2 { class: "wr-t", style: st(1), {tr!("Ваша пісня №1")} }
                div { class: "wr-art", style: st(2), Thumb { url: s.thumbnail.as_deref().map(|u| crate::yt::resize(u, 544)), class: "wr-cover".to_string(), round: false } }
                div { class: "wr-name", style: st(3), "{s.title}" }
                div { class: "wr-p dim", style: st(4), {s.artists.iter().map(|a| a.name.as_str()).collect::<Vec<_>>().join(", ")} }
                p { class: "wr-p", style: st(5), {tr!("Ви слухали її {0} разів — {1}", plays, pretty(ms))} }
            }
        }
        Card::TopSongs => {
            let top: Vec<Song> = w.songs.iter().map(|x| x.0.clone()).collect();
            rsx! {
                h2 { class: "wr-t", style: st(1), {tr!("Ваш топ пісень")} }
                for (i, (s, plays, _)) in w.songs.iter().take(5).enumerate() {
                    div { key: "{s.id}", class: "wr-row", style: st(i + 2),
                        span { class: "wr-n", "{i + 1}" }
                        Thumb { url: s.thumbnail.clone(), class: "t48".to_string(), round: false }
                        div { class: "wr-rt", b { "{s.title}" } span { {s.artists.iter().map(|a| a.name.as_str()).collect::<Vec<_>>().join(", ")} " • " {tr!("{0} разів", plays)} } }
                    }
                }
                div { class: "wr-fill" }
                button { class: "wr-btn", style: st(8), onclick: move |e| { e.stop_propagation(); playback::play_queue(top.clone(), 0, Some(tr!("Ваш топ")), false) }, Icon { name: "play_arrow" } {tr!("Слухати ваш топ")} }
            }
        }
        Card::TopArtist => {
            let a = w.artists[0].clone();
            let share = if w.total_ms > 0 { a.ms * 100 / w.total_ms } else { 0 };
            rsx! {
                h2 { class: "wr-t", style: st(1), {tr!("Ваш виконавець №1")} }
                div { class: "wr-art round", style: st(2), Thumb { url: a.thumb.clone(), class: "wr-cover".to_string(), round: true, fallback: "person".to_string() } }
                div { class: "wr-name big", style: st(3), "{a.name}" }
                p { class: "wr-p", style: st(4), {tr!("{0} разом", pretty(a.ms))} }
                p { class: "wr-p dim", style: st(5), {tr!("Це {0}% усього, що ви слухали.", share)} }
            }
        }
        Card::TopArtists => rsx! {
            h2 { class: "wr-t", style: st(1), {tr!("Ваші улюблені виконавці")} }
            for (i, a) in w.artists.iter().take(5).enumerate() {
                div { key: "{a.name}", class: "wr-row", style: st(i + 2),
                    onclick: { let id = a.id.clone(); move |e: MouseEvent| if let Some(i) = id.clone() { e.stop_propagation(); go(Route::Artist(i)) } },
                    span { class: "wr-n", "{i + 1}" }
                    Thumb { url: a.thumb.clone(), class: "t48".to_string(), round: true, fallback: "person".to_string() }
                    div { class: "wr-rt", b { "{a.name}" } span { {pretty(a.ms)} } }
                }
            }
        },
        Card::Persona => {
            let (name, text, icon) = persona(&w);
            let max = w.hours.iter().copied().max().unwrap_or(0).max(1);
            let wd = (0..7).max_by_key(|i| w.weekdays[*i]).filter(|i| w.weekdays[*i] > 0);
            rsx! {
                h2 { class: "wr-t", style: st(1), {tr!("Який ви слухач")} }
                div { class: "wr-fill" }
                div { class: "wr-icon", style: st(2), Icon { name: icon, size: 84 } }
                div { class: "wr-name big", style: st(3), "{name}" }
                p { class: "wr-p", style: st(4), "{text}" }
                div { class: "wr-fill" }
                div { class: "wr-bars", style: st(5),
                    for (h, v) in w.hours.iter().enumerate() { div { key: "{h}", class: if *v == max { "on" } else { "" }, style: "height:{(*v as f64 / max as f64 * 100.0).max(4.0)}%", title: "{h}:00" } }
                }
                if let Some(d) = wd { p { class: "wr-p", style: st(6), {tr!("Ваш наймузичніший день тижня — {0}.", weekday(d))} } }
            }
        }
        Card::Discovery => rsx! {
            h2 { class: "wr-t", style: st(1), {tr!("Ваші відкриття")} }
            div { class: "wr-fill" }
            div { class: "wr-big", style: st(2), b { {spaced(w.new_artists as i64)} } span { {tr!("нових для вас виконавців")} } }
            div { class: "wr-big", style: st(3), b { {spaced(w.tracks as i64)} } span { {tr!("різних пісень")} } }
            div { class: "wr-big", style: st(4), b { "{w.streak}" } span { if w.streak == 1 { {tr!("день поспіль з музикою")} } else { {tr!("днів поспіль з музикою")} } } }
            div { class: "wr-fill" }
            if let Some((d, ms)) = w.best_day {
                p { class: "wr-p", style: st(5), {tr!("Рекордний день: {0} — {1}", { use chrono::TimeZone; chrono::Local.timestamp_millis_opt(d).single().map(|t| t.format("%d.%m.%Y").to_string()).unwrap_or_default() }, pretty(ms))} }
            }
        },
        Card::Summary => {
            let (pname, _, _) = persona(&w);
            rsx! {
                h2 { class: "wr-t", style: st(1), {tr!("Ваш підсумок")} }
                div { class: "wr-cols", style: st(2),
                    div { span { class: "wr-cap", {tr!("Виконавці")} } for (i, a) in w.artists.iter().take(5).enumerate() { div { key: "{a.name}", class: "wr-li", "{i + 1}  {a.name}" } } }
                    div { span { class: "wr-cap", {tr!("Пісні")} } for (i, s) in w.songs.iter().take(5).enumerate() { div { key: "{s.0.id}", class: "wr-li", "{i + 1}  {s.0.title}" } } }
                }
                div { class: "wr-fill" }
                div { class: "wr-cols", style: st(3),
                    div { span { class: "wr-cap", {tr!("Хвилин")} } b { class: "wr-num", {spaced(w.total_ms / 60_000)} } }
                    div { span { class: "wr-cap", {tr!("Ваш типаж")} } b { class: "wr-num sm", "{pname}" } }
                }
                div { class: "wr-brand", style: st(4), "Privacy Music" }
            }
        }
    };
    // The light of a cover the card is about; no two neighbours share one.
    let song = |i: usize| w.songs.get(i.min(w.songs.len().saturating_sub(1))).and_then(|s| s.0.thumbnail.clone());
    let artist = |i: usize| w.artists.get(i.min(w.artists.len().saturating_sub(1))).and_then(|a| a.thumb.clone());
    let light = match card { Card::Minutes => song(1), Card::TopSong => song(0), Card::TopSongs => song(2), Card::TopArtist => artist(0), Card::TopArtists => artist(1), Card::Persona => song(3), Card::Discovery => artist(2), Card::Summary => song(0) };
    rsx! {
        div { class: "wr-card",
            div { class: "wr-light", style: "{light_of(light.as_deref())}" }
            div { class: "wr-in",
                div { class: "wr-period", style: "--i:0", "{period}" }
                {body}
            }
        }
    }
}

/// The summary as text, for "Copy summary".
pub fn as_text(w: &Wrap, period: &str) -> String {
    let mut s = format!("{} — {}\n{}\n", tr!("Мій підсумок у Privacy Music"), period, tr!("{0} хвилин музики", w.total_ms / 60_000));
    if !w.artists.is_empty() { s += &format!("\n{}\n", tr!("Виконавці")); for (i, a) in w.artists.iter().take(5).enumerate() { s += &format!("{}. {}\n", i + 1, a.name) } }
    if !w.songs.is_empty() { s += &format!("\n{}\n", tr!("Пісні")); for (i, x) in w.songs.iter().take(5).enumerate() { s += &format!("{}. {} — {}\n", i + 1, x.0.artists.iter().map(|a| a.name.as_str()).collect::<Vec<_>>().join(", "), x.0.title) } }
    s + &format!("\n{}: {}", tr!("Ваш типаж"), persona(w).0)
}

/// The story that is open (its numbers and the name of their period). Drawn over the whole window (mod.rs).
pub static STORY: GlobalSignal<Option<(Wrap, String)>> = Signal::global(|| None);

/// Full-window story: segments on top, click right / left, Space pauses, Esc closes; 7 s per card.
#[component]
pub fn Story(w: Wrap, period: String) -> Element {
    let list = cards(&w);
    let count = list.len();
    let mut page = use_signal(|| 0usize);
    let mut paused = use_signal(|| false);
    let mut elapsed = use_signal(|| 0u32);
    use_future(move || async move {
        loop {
            sleep_ms(100).await;
            if *paused.peek() { continue }
            let e = *elapsed.peek() + 100;
            if e >= 7000 { if *page.peek() + 1 < count { page += 1; elapsed.set(0) } else { elapsed.set(7000) } } else { elapsed.set(e) }
        }
    });
    let cur = (*page.read()).min(count - 1);
    let card = list[cur];
    let prog = *elapsed.read() as f64 / 7000.0 * 100.0;
    let text = as_text(&w, &period);
    rsx! {
        div { class: "wr-story", tabindex: "0", autofocus: true,
            onmounted: move |e| async move { let _ = e.set_focus(true).await; },
            onkeydown: move |e: KeyboardEvent| match e.key() {
                Key::Escape => { e.stop_propagation(); *STORY.write() = None }
                Key::ArrowRight => { if *page.peek() + 1 < count { page += 1 } elapsed.set(0) }
                Key::ArrowLeft => { if *page.peek() > 0 { page -= 1 } elapsed.set(0) }
                Key::Character(c) if c == " " => { let p = *paused.peek(); paused.set(!p) }
                _ => {}
            },
            div { class: "wr-segs",
                for i in 0..count { div { key: "{i}", class: "wr-seg", div { style: format!("width:{}%", if i < cur { 100.0 } else if i == cur { prog } else { 0.0 }) } } }
            }
            div { class: "wr-stage",
                onclick: move |e: MouseEvent| {
                    let x = e.element_coordinates().x;
                    if x < 160.0 { if *page.peek() > 0 { page -= 1 } } else if *page.peek() + 1 < count { page += 1 }
                    elapsed.set(0);
                },
                WrapCard { key: "{cur}", card, w: w.clone(), period: period.clone() }
            }
            div { class: "wr-story-bar",
                button { class: "icon-btn", title: tr!("Закрити"), onclick: move |_| *STORY.write() = None, Icon { name: "close", size: 26 } }
                if cur + 1 == count { button { class: "wr-btn", onclick: move |_| { copy(&text); toast(tr!("Підсумок скопійовано")) }, Icon { name: "content_copy" } {tr!("Скопіювати підсумок")} } }
                button { class: "icon-btn", title: tr!("Пауза"), onclick: move |_| { let p = *paused.peek(); paused.set(!p) }, Icon { name: if *paused.read() { "play_arrow" } else { "pause" }, size: 26 } }
            }
        }
    }
}
